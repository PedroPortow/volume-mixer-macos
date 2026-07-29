#ifndef AUDIO_BRIDGE_H
#define AUDIO_BRIDGE_H

#include <CoreAudio/CoreAudio.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef struct VMixerSession VMixerSession;

VMixerSession *VMixerSessionCreate(
    const AudioObjectID *processIDs,
    UInt32 processCount,
    float gain,
    OSStatus *outStatus
);

void VMixerSessionSetGain(VMixerSession *session, float gain);
OSStatus VMixerSessionDestroy(VMixerSession *session);
AudioObjectID VMixerDefaultOutputDevice(OSStatus *outStatus);

#ifdef __cplusplus
}
#endif

#endif
