#import "AudioBridge.h"

#import <Foundation/Foundation.h>
#import <CoreAudio/AudioHardwareTapping.h>
#import <CoreAudio/CATapDescription.h>

#include <algorithm>
#include <atomic>
#include <cstring>

struct VMixerSession {
    AudioObjectID tapID = kAudioObjectUnknown;
    AudioObjectID aggregateID = kAudioObjectUnknown;
    AudioDeviceIOProcID ioProcID = nullptr;
    std::atomic<float> gain { 1.0f };
    // Owned by the IO thread: the gain the previous buffer ended on.
    float appliedGain = 1.0f;
};

static AudioObjectPropertyAddress PropertyAddress(
    AudioObjectPropertySelector selector,
    AudioObjectPropertyScope scope = kAudioObjectPropertyScopeGlobal
) {
    return { selector, scope, kAudioObjectPropertyElementMain };
}

static OSStatus ReadCFString(
    AudioObjectID objectID,
    AudioObjectPropertySelector selector,
    CFStringRef *value
) {
    auto address = PropertyAddress(selector);
    UInt32 size = sizeof(*value);
    return AudioObjectGetPropertyData(objectID, &address, 0, nullptr, &size, value);
}

AudioObjectID VMixerDefaultOutputDevice(OSStatus *outStatus) {
    auto address = PropertyAddress(kAudioHardwarePropertyDefaultOutputDevice);
    AudioObjectID deviceID = kAudioObjectUnknown;
    UInt32 size = sizeof(deviceID);
    OSStatus status = AudioObjectGetPropertyData(
        kAudioObjectSystemObject,
        &address,
        0,
        nullptr,
        &size,
        &deviceID
    );
    if (outStatus) {
        *outStatus = status;
    }
    return status == noErr ? deviceID : kAudioObjectUnknown;
}

static OSStatus MixerIOProc(
    AudioObjectID,
    const AudioTimeStamp *,
    const AudioBufferList *input,
    const AudioTimeStamp *,
    AudioBufferList *output,
    const AudioTimeStamp *,
    void *context
) {
    if (!output) {
        return noErr;
    }

    for (UInt32 index = 0; index < output->mNumberBuffers; ++index) {
        if (output->mBuffers[index].mData) {
            std::memset(
                output->mBuffers[index].mData,
                0,
                output->mBuffers[index].mDataByteSize
            );
        }
    }

    if (!input || !context) {
        return noErr;
    }

    auto *session = static_cast<VMixerSession *>(context);
    const float target = session->gain.load(std::memory_order_relaxed);
    const float start = session->appliedGain;
    const UInt32 count = std::min(input->mNumberBuffers, output->mNumberBuffers);

    for (UInt32 index = 0; index < count; ++index) {
        const AudioBuffer &source = input->mBuffers[index];
        AudioBuffer &destination = output->mBuffers[index];
        if (!source.mData || !destination.mData) {
            continue;
        }

        const UInt32 byteCount = std::min(source.mDataByteSize, destination.mDataByteSize);
        const UInt32 sampleCount = byteCount / sizeof(Float32);
        const auto *sourceSamples = static_cast<const Float32 *>(source.mData);
        auto *destinationSamples = static_cast<Float32 *>(destination.mData);
        // Stepping straight to the new gain clicks, so each buffer ramps from
        // the previous one's gain. Every channel ramps over the same span.
        const float step = sampleCount > 0
            ? (target - start) / static_cast<float>(sampleCount)
            : 0.0f;
        for (UInt32 sample = 0; sample < sampleCount; ++sample) {
            const float gain = start + step * static_cast<float>(sample);
            destinationSamples[sample] = sourceSamples[sample] * gain;
        }
    }

    if (count > 0) {
        session->appliedGain = target;
    }

    return noErr;
}

static OSStatus CleanUp(VMixerSession *session) {
    if (!session) {
        return noErr;
    }

    OSStatus firstError = noErr;
    if (session->ioProcID && session->aggregateID != kAudioObjectUnknown) {
        OSStatus status = AudioDeviceStop(session->aggregateID, session->ioProcID);
        if (status != noErr) {
            NSLog(@"Volume Mixer stop failed before detach: %d", status);
        }
        status = AudioDeviceDestroyIOProcID(session->aggregateID, session->ioProcID);
        if (status != noErr) {
            firstError = status;
        } else {
            session->ioProcID = nullptr;
        }
    }
    if (session->aggregateID != kAudioObjectUnknown) {
        OSStatus status = AudioHardwareDestroyAggregateDevice(session->aggregateID);
        if (status != noErr) {
            if (firstError == noErr) {
                firstError = status;
            }
        } else {
            session->aggregateID = kAudioObjectUnknown;
            session->ioProcID = nullptr;
        }
    }
    if (session->tapID != kAudioObjectUnknown) {
        OSStatus status = AudioHardwareDestroyProcessTap(session->tapID);
        if (status != noErr) {
            if (firstError == noErr) {
                firstError = status;
            }
        } else {
            session->tapID = kAudioObjectUnknown;
        }
    }
    if (
        !session->ioProcID &&
        session->aggregateID == kAudioObjectUnknown &&
        session->tapID == kAudioObjectUnknown
    ) {
        return noErr;
    }
    return firstError;
}

VMixerSession *VMixerSessionCreate(
    const AudioObjectID *processIDs,
    UInt32 processCount,
    float gain,
    OSStatus *outStatus
) {
    OSStatus status = noErr;
    CFStringRef rawDeviceUID = nullptr;
    AudioObjectID outputDevice = kAudioObjectUnknown;
    auto *session = new VMixerSession;
    session->gain.store(
        std::min(std::max(gain, 0.0f), 1.0f),
        std::memory_order_relaxed
    );
    if (!processIDs || processCount == 0) {
        status = kAudioHardwareIllegalOperationError;
        goto failed;
    }

    outputDevice = VMixerDefaultOutputDevice(&status);
    if (status != noErr || outputDevice == kAudioObjectUnknown) {
        goto failed;
    }

    status = ReadCFString(outputDevice, kAudioDevicePropertyDeviceUID, &rawDeviceUID);
    if (status != noErr || !rawDeviceUID) {
        goto failed;
    }

    @autoreleasepool {
        NSString *deviceUID = CFBridgingRelease(rawDeviceUID);
        rawDeviceUID = nullptr;
        NSMutableArray<NSNumber *> *processList = [
            NSMutableArray arrayWithCapacity:processCount
        ];
        for (UInt32 index = 0; index < processCount; ++index) {
            [processList addObject:@(processIDs[index])];
        }

        CATapDescription *tapDescription = [[CATapDescription alloc]
            initWithProcesses:processList
            andDeviceUID:deviceUID
            withStream:0
        ];
        tapDescription.name = [NSString stringWithFormat:@"Volume Mixer %u", processIDs[0]];
        tapDescription.privateTap = YES;
        tapDescription.muteBehavior = CATapMutedWhenTapped;

        status = AudioHardwareCreateProcessTap(tapDescription, &session->tapID);
        if (status != noErr) {
            goto failed;
        }

        AudioStreamBasicDescription tapFormat {};
        auto formatAddress = PropertyAddress(kAudioTapPropertyFormat);
        UInt32 formatSize = sizeof(tapFormat);
        status = AudioObjectGetPropertyData(
            session->tapID,
            &formatAddress,
            0,
            nullptr,
            &formatSize,
            &tapFormat
        );
        if (status != noErr) {
            goto failed;
        }
        if (
            tapFormat.mFormatID != kAudioFormatLinearPCM ||
            !(tapFormat.mFormatFlags & kAudioFormatFlagIsFloat) ||
            tapFormat.mBitsPerChannel != 32
        ) {
            status = kAudioHardwareUnsupportedOperationError;
            goto failed;
        }

        CFStringRef rawTapUID = nullptr;
        status = ReadCFString(session->tapID, kAudioTapPropertyUID, &rawTapUID);
        if (status != noErr || !rawTapUID) {
            goto failed;
        }
        NSString *tapUID = CFBridgingRelease(rawTapUID);

        NSDictionary *description = @{
            @kAudioAggregateDeviceNameKey:
                [NSString stringWithFormat:@"Volume Mixer %u", processIDs[0]],
            @kAudioAggregateDeviceUIDKey: NSUUID.UUID.UUIDString,
            @kAudioAggregateDeviceIsPrivateKey: @YES,
            @kAudioAggregateDeviceTapAutoStartKey: @YES,
            @kAudioAggregateDeviceMainSubDeviceKey: deviceUID,
            @kAudioAggregateDeviceSubDeviceListKey: @[
                @{
                    @kAudioSubDeviceUIDKey: deviceUID,
                    @kAudioSubDeviceInputChannelsKey: @0
                }
            ],
            @kAudioAggregateDeviceTapListKey: @[
                @{
                    @kAudioSubTapUIDKey: tapUID,
                    @kAudioSubTapDriftCompensationKey: @YES
                }
            ]
        };

        status = AudioHardwareCreateAggregateDevice(
            (__bridge CFDictionaryRef)description,
            &session->aggregateID
        );
        if (status != noErr) {
            goto failed;
        }
    }

    status = AudioDeviceCreateIOProcID(
        session->aggregateID,
        MixerIOProc,
        session,
        &session->ioProcID
    );
    if (status != noErr) {
        goto failed;
    }

    status = AudioDeviceStart(session->aggregateID, session->ioProcID);
    if (status != noErr) {
        goto failed;
    }

    if (outStatus) {
        *outStatus = noErr;
    }
    return session;

failed:
    if (rawDeviceUID) {
        CFRelease(rawDeviceUID);
    }
    OSStatus cleanupStatus = CleanUp(session);
    if (cleanupStatus == noErr) {
        delete session;
    } else {
        NSLog(@"Volume Mixer cleanup failed: %d", cleanupStatus);
    }
    if (outStatus) {
        *outStatus = status;
    }
    return nullptr;
}

void VMixerSessionSetGain(VMixerSession *session, float gain) {
    if (session) {
        session->gain.store(
            std::min(std::max(gain, 0.0f), 1.0f),
            std::memory_order_relaxed
        );
    }
}

OSStatus VMixerSessionDestroy(VMixerSession *session) {
    OSStatus status = CleanUp(session);
    if (status == noErr) {
        delete session;
    }
    return status;
}
