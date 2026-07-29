#ifndef AUDIO_BRIDGE_H
#define AUDIO_BRIDGE_H

#include <CoreAudio/CoreAudio.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef struct VMixerSession VMixerSession;

VMixerSession *VMixerSessionCreate(
    AudioObjectID processID,
    float gain,
    OSStatus *outStatus
);

void VMixerSessionSetGain(VMixerSession *session, float gain);
void VMixerSessionDestroy(VMixerSession *session);
AudioObjectID VMixerDefaultOutputDevice(OSStatus *outStatus);

#ifdef __cplusplus
}
#endif

#endif
