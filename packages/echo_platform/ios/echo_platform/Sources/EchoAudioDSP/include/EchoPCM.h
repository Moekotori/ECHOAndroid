#ifndef ECHO_PCM_H
#define ECHO_PCM_H

#ifdef __cplusplus
extern "C" {
#endif

enum { EchoPCMMaxBands = 80, EchoPCMMaxChannels = 8 };

typedef struct EchoPCMSettings EchoPCMSettings;
typedef struct EchoPCMProcessor EchoPCMProcessor;

typedef struct {
    int type;     /* Peak, shelves, second-order passes, notch, band pass, first-order passes. */
    int channel;  /* -1 processes every channel. */
    float frequencyHz, gainDb, q;
} EchoPCMBand;

typedef struct {
    int bandCount;
    EchoPCMBand bands[EchoPCMMaxBands];
    float gainDb, balance, crossfeed, ceilingDb;
    float leftGainDb, rightGainDb, leftDelayMs, rightDelayMs;
    int route;  /* 0: stereo, 1: mono sum, 2: left, 3: right. */
    int swap, constantPower, invertLeft, invertRight, compressor;
} EchoPCMConfig;

EchoPCMSettings *echo_pcm_settings_create(void);
void echo_pcm_settings_release(EchoPCMSettings *settings);
void echo_pcm_config_add(EchoPCMConfig *config, int type, int channel, float hz, float gain, float q);
unsigned echo_pcm_publish(EchoPCMSettings *settings, const EchoPCMConfig *config);
int echo_pcm_observed_rate(const EchoPCMSettings *settings);
int echo_pcm_observed_channels(const EchoPCMSettings *settings);
int echo_pcm_observed_processing(const EchoPCMSettings *settings);
unsigned echo_pcm_render_serial(const EchoPCMSettings *settings);
unsigned echo_pcm_applied_revision(const EchoPCMSettings *settings);

EchoPCMProcessor *echo_pcm_processor_create(EchoPCMSettings *settings);
void echo_pcm_processor_destroy(EchoPCMProcessor *engine);
int echo_pcm_prepare(EchoPCMProcessor *engine, int sampleRate, int channels);
void echo_pcm_reset(EchoPCMProcessor *engine);
void echo_pcm_unsupported(EchoPCMProcessor *engine);
int echo_pcm_begin(EchoPCMProcessor *engine);
void echo_pcm_process(EchoPCMProcessor *engine, float *const *channelData, int frames, int stride);

#ifdef __cplusplus
}
#endif
#endif
