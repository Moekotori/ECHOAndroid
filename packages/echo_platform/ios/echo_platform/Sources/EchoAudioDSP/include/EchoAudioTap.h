#ifndef ECHO_AUDIO_TAP_H
#define ECHO_AUDIO_TAP_H

#import <AVFoundation/AVFoundation.h>
#include "EchoPCM.h"

NS_ASSUME_NONNULL_BEGIN
AVAudioMix * _Nullable EchoMakeAudioMix(NSArray<AVAssetTrack *> *tracks, EchoPCMSettings *settings);
NS_ASSUME_NONNULL_END
#endif
