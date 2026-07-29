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
    const float gain = session->gain.load(std::memory_order_relaxed);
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
        for (UInt32 sample = 0; sample < sampleCount; ++sample) {
            destinationSamples[sample] = sourceSamples[sample] * gain;
        }
    }

    return noErr;
}

static void CleanUp(VMixerSession *session) {
    if (!session) {
        return;
    }
    if (session->ioProcID && session->aggregateID != kAudioObjectUnknown) {
        AudioDeviceStop(session->aggregateID, session->ioProcID);
        AudioDeviceDestroyIOProcID(session->aggregateID, session->ioProcID);
        session->ioProcID = nullptr;
    }
    if (session->aggregateID != kAudioObjectUnknown) {
        AudioHardwareDestroyAggregateDevice(session->aggregateID);
        session->aggregateID = kAudioObjectUnknown;
    }
    if (session->tapID != kAudioObjectUnknown) {
        AudioHardwareDestroyProcessTap(session->tapID);
        session->tapID = kAudioObjectUnknown;
    }
}

VMixerSession *VMixerSessionCreate(
    AudioObjectID processID,
    float gain,
    OSStatus *outStatus
) {
    OSStatus status = noErr;
    CFStringRef rawDeviceUID = nullptr;
    auto *session = new VMixerSession;
    session->gain.store(
        std::min(std::max(gain, 0.0f), 1.0f),
        std::memory_order_relaxed
    );

    const AudioObjectID outputDevice = VMixerDefaultOutputDevice(&status);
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

        CATapDescription *tapDescription = [[CATapDescription alloc]
            initWithProcesses:@[@(processID)]
            andDeviceUID:deviceUID
            withStream:0
        ];
        tapDescription.name = [NSString stringWithFormat:@"Volume Mixer %u", processID];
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
        if (
            status != noErr ||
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
                [NSString stringWithFormat:@"Volume Mixer %u", processID],
            @kAudioAggregateDeviceUIDKey: NSUUID.UUID.UUIDString,
            @kAudioAggregateDeviceIsPrivateKey: @YES,
            @kAudioAggregateDeviceTapAutoStartKey: @YES,
            @kAudioAggregateDeviceMainSubDeviceKey: deviceUID,
            @kAudioAggregateDeviceSubDeviceListKey: @[
                @{ @kAudioSubDeviceUIDKey: deviceUID }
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
    CleanUp(session);
    delete session;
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

void VMixerSessionDestroy(VMixerSession *session) {
    CleanUp(session);
    delete session;
}
