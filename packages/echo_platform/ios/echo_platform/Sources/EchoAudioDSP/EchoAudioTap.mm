#import "EchoAudioTap.h"
#import <AudioToolbox/AudioToolbox.h>
#import <MediaToolbox/MediaToolbox.h>

#include <algorithm>
#include <climits>
#include <cmath>
#include <cstdint>
#include <new>

namespace {
struct Tap {
    EchoPCMProcessor *dsp;
    int channels = 0, bytes = 0;
    bool planar = false, floats = false;
};

void initialize(MTAudioProcessingTapRef, void *client, void **storage) {
    *storage = nullptr;
    auto *dsp = echo_pcm_processor_create(static_cast<EchoPCMSettings *>(client));
    if (!dsp) return;
    auto *tap = new (std::nothrow) Tap{dsp};
    if (!tap) echo_pcm_processor_destroy(dsp);
    *storage = tap;
}

void finalize(MTAudioProcessingTapRef ref) {
    auto *tap = static_cast<Tap *>(MTAudioProcessingTapGetStorage(ref));
    if (!tap) return;
    echo_pcm_processor_destroy(tap->dsp);
    delete tap;
}

void prepare(MTAudioProcessingTapRef ref, CMItemCount, const AudioStreamBasicDescription *format) {
    auto *tap = static_cast<Tap *>(MTAudioProcessingTapGetStorage(ref));
    if (!tap) return;
    const auto flags = format->mFormatFlags;
    tap->planar = (flags & kAudioFormatFlagIsNonInterleaved) != 0;
    tap->floats = (flags & kAudioFormatFlagIsFloat) != 0;
    const auto channels = format->mChannelsPerFrame;
    const auto bits = format->mBitsPerChannel;
    const bool validNumber = tap->floats ? bits == 32 :
        ((flags & kAudioFormatFlagIsSignedInteger) && (bits == 16 || bits == 32));
    if (format->mFormatID != kAudioFormatLinearPCM || channels == 0 || channels > EchoPCMMaxChannels ||
        !validNumber || (flags & kAudioFormatFlagIsBigEndian) != kAudioFormatFlagsNativeEndian ||
        format->mBytesPerFrame != bits / 8 * (tap->planar ? 1 : channels) ||
        !std::isfinite(format->mSampleRate) || format->mSampleRate < 8000 || format->mSampleRate > 384000) {
        tap->channels = 0;
        echo_pcm_unsupported(tap->dsp);
        return;
    }
    tap->channels = echo_pcm_prepare(tap->dsp, int(format->mSampleRate), int(channels)) ? int(channels) : 0;
    tap->bytes = int(bits / 8);
}

template<typename Sample>
void processInteger(Tap &tap, AudioBufferList *buffers, int frames, int stride, double scale) {
    constexpr int capacity = 128;
    float scratch[EchoPCMMaxChannels][capacity];
    float *planes[EchoPCMMaxChannels];
    Sample *source[EchoPCMMaxChannels];
    for (int c = 0; c < tap.channels; ++c) {
        planes[c] = scratch[c];
        source[c] = static_cast<Sample *>(buffers->mBuffers[tap.planar ? c : 0].mData) +
            (tap.planar ? 0 : c);
    }
    for (int offset = 0; offset < frames;) {
        const int count = std::min(capacity, frames - offset);
        for (int c = 0; c < tap.channels; ++c) {
            for (int n = 0; n < count; ++n) {
                planes[c][n] = float(source[c][(offset + n) * stride] / scale);
            }
        }
        echo_pcm_process(tap.dsp, planes, count, 1);
        for (int c = 0; c < tap.channels; ++c) {
            for (int n = 0; n < count; ++n) {
                source[c][(offset + n) * stride] =
                    Sample(std::clamp(double(planes[c][n]) * scale, -scale, scale - 1));
            }
        }
        offset += count;
    }
}

void process(MTAudioProcessingTapRef ref, CMItemCount requested, MTAudioProcessingTapFlags,
             AudioBufferList *buffers, CMItemCount *received, MTAudioProcessingTapFlags *flags) {
    *received = 0;
    *flags = 0;
    if (MTAudioProcessingTapGetSourceAudio(ref, requested, buffers, flags, nullptr, received) != noErr) {
        *received = 0;
        return;
    }
    auto *tap = static_cast<Tap *>(MTAudioProcessingTapGetStorage(ref));
    if (!tap || tap->channels == 0 || *received <= 0 || *received > INT_MAX) return;
    const int stride = tap->planar ? 1 : tap->channels;
    const int expected = tap->planar ? tap->channels : 1;
    if (buffers->mNumberBuffers != unsigned(expected)) return;
    for (int b = 0; b < expected; ++b) {
        const auto &buffer = buffers->mBuffers[b];
        if (!buffer.mData || buffer.mNumberChannels != unsigned(stride) ||
            buffer.mDataByteSize / unsigned(tap->bytes * stride) < *received) return;
    }
    if (*flags & kMTAudioProcessingTapFlag_StartOfStream) echo_pcm_reset(tap->dsp);
    if (!echo_pcm_begin(tap->dsp)) return;
    const int frames = int(*received);
    if (tap->floats) {
        float *data[EchoPCMMaxChannels];
        for (int c = 0; c < tap->channels; ++c) {
            data[c] = static_cast<float *>(buffers->mBuffers[tap->planar ? c : 0].mData) +
                (tap->planar ? 0 : c);
        }
        echo_pcm_process(tap->dsp, data, frames, stride);
    } else if (tap->bytes == 2) {
        processInteger<int16_t>(*tap, buffers, frames, stride, 32768.);
    } else {
        processInteger<int32_t>(*tap, buffers, frames, stride, 2147483648.);
    }
}
}

AVAudioMix *EchoMakeAudioMix(NSArray<AVAssetTrack *> *tracks, EchoPCMSettings *settings) {
    NSMutableArray<AVAudioMixInputParameters *> *inputs = [NSMutableArray array];
    for (AVAssetTrack *track in tracks) {
        MTAudioProcessingTapCallbacks callbacks{};
        callbacks.version = kMTAudioProcessingTapCallbacksVersion_0;
        callbacks.clientInfo = settings;
        callbacks.init = initialize;
        callbacks.finalize = finalize;
        callbacks.prepare = prepare;
        callbacks.process = process;
        MTAudioProcessingTapRef tap = nullptr;
        if (MTAudioProcessingTapCreate(kCFAllocatorDefault, &callbacks,
                                     kMTAudioProcessingTapCreationFlag_PreEffects, &tap) != noErr || !tap) continue;
        AVMutableAudioMixInputParameters *input = [AVMutableAudioMixInputParameters audioMixInputParametersWithTrack:track];
        input.audioTapProcessor = tap;
        CFRelease(tap);
        [inputs addObject:input];
    }
    if (inputs.count == 0) return nil;
    AVMutableAudioMix *mix = [AVMutableAudioMix audioMix];
    mix.inputParameters = inputs;
    return mix;
}
