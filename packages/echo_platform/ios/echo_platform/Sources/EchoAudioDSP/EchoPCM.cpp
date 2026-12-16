#include "EchoPCM.h"

#include <algorithm>
#include <array>
#include <atomic>
#include <cmath>
#include <new>

namespace {
constexpr double pi = 3.14159265358979323846;
constexpr int delayCapacity = 4096;
constexpr int crossfeedCapacity = 128;

float level(float db) { return std::pow(10.f, db / 20.f); }
float finite(float value) { return std::isfinite(value) ? value : 0.f; }

struct Filter {
    EchoPCMBand band{};
    double b0 = 1, b1 = 0, b2 = 0, a1 = 0, a2 = 0;
    std::array<double, EchoPCMMaxChannels> z1{}, z2{};

    void update(EchoPCMBand next, int rate) {
        if (next.type != band.type || next.channel != band.channel ||
            std::abs(next.frequencyHz - band.frequencyHz) > band.frequencyHz * .25f) {
            reset();
        }
        band = next;
        const double w = 2 * pi * std::clamp(double(band.frequencyHz), 1., rate * .475) / rate;
        const double c = std::cos(w), s = std::sin(w);
        const double alpha = s / (2 * band.q);
        const double a = std::pow(10., band.gainDb / 40.);
        double den = 1 + alpha;
        a1 = -2 * c;
        a2 = 1 - alpha;
        switch (band.type) {
        case 0:
            b0 = 1 + alpha * a; b1 = -2 * c; b2 = 1 - alpha * a;
            den = 1 + alpha / a; a2 = 1 - alpha / a;
            break;
        case 1: case 2: {
            const double sum = a + 1, diff = a - 1;
            const double beta = 2 * std::sqrt(a) * alpha;
            const double direction = band.type == 1 ? 1 : -1;
            b0 = a * (sum - direction * diff * c + beta);
            b1 = direction * 2 * a * (diff - direction * sum * c);
            b2 = a * (sum - direction * diff * c - beta);
            den = sum + direction * diff * c + beta;
            a1 = -direction * 2 * (diff + direction * sum * c);
            a2 = sum + direction * diff * c - beta;
            break;
        }
        case 3:
            b0 = (1 - c) / 2; b1 = 1 - c; b2 = b0;
            break;
        case 4:
            b0 = (1 + c) / 2; b1 = -(1 + c); b2 = b0;
            break;
        case 5:
            b0 = 1; b1 = -2 * c; b2 = 1;
            break;
        case 6:
            b0 = alpha; b1 = 0; b2 = -alpha;
            break;
        default: {
            const double k = std::tan(w / 2);
            den = 1 + k; a1 = k - 1; a2 = 0; b2 = 0;
            b0 = band.type == 7 ? k : 1;
            b1 = band.type == 7 ? k : -1;
            break;
        }
        }
        b0 /= den; b1 /= den; b2 /= den; a1 /= den; a2 /= den;
    }

    float process(float value, int channel) {
        const double output = b0 * value + z1[channel];
        const double nextZ1 = b1 * value - a1 * output + z2[channel];
        const double nextZ2 = b2 * value - a2 * output;
        z1[channel] = std::abs(nextZ1) > 1e-30 ? nextZ1 : 0.;
        z2[channel] = std::abs(nextZ2) > 1e-30 ? nextZ2 : 0.;
        return float(output);
    }

    void reset() { z1.fill(0.); z2.fill(0.); }
};
}

struct EchoPCMSettings {
    std::atomic<unsigned> references{1};
    std::atomic_flag updating = ATOMIC_FLAG_INIT;
    std::atomic<int> rate{0}, channels{0}, processing{0};
    std::atomic<unsigned> rendered{0}, appliedRevision{0};
    EchoPCMConfig pending{};
    unsigned revision = 1;
};

struct EchoPCMProcessor {
    explicit EchoPCMProcessor(EchoPCMSettings *value) : settings(value) {}
    EchoPCMSettings *settings;
    int rate = 0, channels = 0;
    unsigned revision = 0;
    EchoPCMConfig config{};
    std::array<Filter, EchoPCMMaxBands> filters{};
    std::array<std::array<float, delayCapacity>, 2> delay{};
    std::array<std::array<float, crossfeedCapacity>, 2> crossDelay{};
    std::array<float, 2> gain{1, 1}, targetGain{1, 1}, low{}, delayFrames{};
    int cursor = 0, crossCursor = 0, crossLength = 1;
    float makeup = 1, targetMakeup = 1, mix = 0, smooth = 0, lowAlpha = 0;
    float ceiling = 1, reduction = 1, envelope = 0, release = 0, attack = 0;
    float dynamicsThreshold = 0, dynamicsSlope = 0, dynamicsMakeup = 1;
    bool active = false, initialized = false;

    void update() {
        const int previous = appliedBands;
        appliedBands = config.bandCount;
        for (int i = 0; i < appliedBands; ++i) {
            if (i >= previous) filters[i].reset();
            filters[i].update(config.bands[i], rate);
        }
        const double pan = (config.balance + 1.) * pi / 4;
        const float left = config.constantPower
            ? std::min(1.f, float(std::cos(pan) * std::sqrt(2.)))
            : 1 - std::max(0.f, config.balance);
        const float right = config.constantPower
            ? std::min(1.f, float(std::sin(pan) * std::sqrt(2.)))
            : 1 + std::min(0.f, config.balance);
        targetGain = {
            level(config.leftGainDb) * (channels == 1 ? 1.f : left)
                * (config.invertLeft ? -1.f : 1.f),
            level(config.rightGainDb) * right
                * (config.invertRight ? -1.f : 1.f),
        };
        delayFrames = {config.leftDelayMs * rate / 1000.f, config.rightDelayMs * rate / 1000.f};
        targetMakeup = level(config.gainDb);
        ceiling = level(config.compressor ? std::min(-1.f, config.ceilingDb) : config.ceilingDb);
        const bool night = config.compressor == 2;
        dynamicsThreshold = night ? -27.f : -18.f;
        dynamicsSlope = night ? .75f : .5f;
        dynamicsMakeup = level(night ? 4.f : 2.f);
        active = appliedBands || config.gainDb || config.ceilingDb || config.compressor ||
            (channels == 2 && (config.crossfeed || config.swap || config.route || targetGain[1] != 1 ||
             delayFrames[1])) || (channels <= 2 && (targetGain[0] != 1 || delayFrames[0]));
        if (!initialized || !active) {
            gain = targetGain;
            makeup = targetMakeup;
            mix = config.crossfeed;
        }
        initialized = true;
    }

    int appliedBands = 0;
};

EchoPCMSettings *echo_pcm_settings_create() { return new (std::nothrow) EchoPCMSettings; }

void echo_pcm_settings_release(EchoPCMSettings *settings) {
    if (settings && settings->references.fetch_sub(1) == 1) delete settings;
}

void echo_pcm_config_add(EchoPCMConfig *config, int type, int channel, float hz, float gain, float q) {
    if (!config || config->bandCount >= EchoPCMMaxBands || type < 0 || type > 8 ||
        channel < -1 || channel >= EchoPCMMaxChannels || !std::isfinite(hz) || hz <= 0 ||
        !std::isfinite(gain) || !std::isfinite(q) || q <= 0 || (type < 3 && gain == 0)) return;
    config->bands[config->bandCount++] = {
        type, channel, std::clamp(hz, 1.f, 40000.f),
        std::clamp(gain, -60.f, 30.f), std::clamp(q, .1f, 24.f)
    };
}

unsigned echo_pcm_publish(EchoPCMSettings *settings, const EchoPCMConfig *config) {
    if (!settings || !config) return 0;
    // The writer runs on the control thread; rendering attempts a single read per block.
    while (settings->updating.test_and_set(std::memory_order_acquire)) {}
    settings->pending = *config;
    const unsigned revision = ++settings->revision;
    settings->updating.clear(std::memory_order_release);
    return revision;
}

int echo_pcm_observed_rate(const EchoPCMSettings *s) { return s ? s->rate.load() : 0; }
int echo_pcm_observed_channels(const EchoPCMSettings *s) { return s ? s->channels.load() : 0; }
int echo_pcm_observed_processing(const EchoPCMSettings *s) { return s ? s->processing.load() : 0; }
unsigned echo_pcm_render_serial(const EchoPCMSettings *s) { return s ? s->rendered.load() : 0; }
unsigned echo_pcm_applied_revision(const EchoPCMSettings *s) { return s ? s->appliedRevision.load() : 0; }

EchoPCMProcessor *echo_pcm_processor_create(EchoPCMSettings *settings) {
    if (!settings) return nullptr;
    auto *engine = new (std::nothrow) EchoPCMProcessor(settings);
    if (engine) settings->references.fetch_add(1);
    return engine;
}

void echo_pcm_processor_destroy(EchoPCMProcessor *p) {
    if (!p) return;
    echo_pcm_settings_release(p->settings);
    delete p;
}

int echo_pcm_prepare(EchoPCMProcessor *p, int rate, int channels) {
    if (!p || rate < 8000 || rate > 384000 || channels < 1 || channels > EchoPCMMaxChannels) {
        echo_pcm_unsupported(p);
        return 0;
    }
    p->rate = rate;
    p->channels = channels;
    p->revision = 0;
    p->initialized = false;
    p->active = false;
    p->lowAlpha = float(1 - std::exp(-2 * pi * 700 / rate));
    p->smooth = float(1 - std::exp(-1. / (.020 * rate)));
    p->attack = float(1 - std::exp(-1. / (.008 * rate)));
    p->release = float(1 - std::exp(-1. / (.080 * rate)));
    p->crossLength = std::clamp(int(std::lround(rate * .00025)), 1, crossfeedCapacity);
    echo_pcm_reset(p);
    return 1;
}

void echo_pcm_reset(EchoPCMProcessor *p) {
    if (!p) return;
    for (auto &filter : p->filters) filter.reset();
    for (auto &line : p->delay) line.fill(0);
    for (auto &line : p->crossDelay) line.fill(0);
    p->cursor = 0;
    p->crossCursor = 0;
    p->low.fill(0);
    p->makeup = p->targetMakeup;
    p->gain = p->targetGain;
    p->mix = p->config.crossfeed;
    p->envelope = 0;
    p->reduction = 1;
}

void echo_pcm_unsupported(EchoPCMProcessor *p) {
    if (!p) return;
    p->rate = 0;
    p->settings->rate.store(-1);
    p->settings->processing.store(0);
}

int echo_pcm_begin(EchoPCMProcessor *p) {
    if (!p || p->rate == 0) return 0;
    auto *settings = p->settings;
    bool changed = false;
    if (!settings->updating.test_and_set(std::memory_order_acquire)) {
        if (p->revision != settings->revision) {
            p->config = settings->pending;
            p->revision = settings->revision;
            changed = true;
        }
        settings->updating.clear(std::memory_order_release);
    }
    if (changed) p->update();
    settings->channels.store(p->channels);
    settings->rate.store(p->rate);
    settings->processing.store(p->active);
    settings->appliedRevision.store(p->revision);
    settings->rendered.fetch_add(1, std::memory_order_relaxed);
    return p->active;
}

void echo_pcm_process(EchoPCMProcessor *p, float *const *data, int frames, int stride) {
    if (!p || !p->active || frames <= 0 || stride <= 0) return;
    const int channels = p->channels;
    const bool stereo = channels == 2;
    std::array<float, EchoPCMMaxChannels> x{};
    for (int n = 0; n < frames; ++n) {
        for (int c = 0; c < channels; ++c) x[c] = finite(data[c][n * stride]);
        if (stereo) {
            if (p->config.swap) std::swap(x[0], x[1]);
            switch (p->config.route) {
            case 1: x[0] = x[1] = (x[0] + x[1]) * .5f; break;
            case 2: x[1] = x[0]; break;
            case 3: x[0] = x[1]; break;
            default: break;
            }
        }
        for (int i = 0; i < p->appliedBands; ++i) {
            auto &filter = p->filters[i];
            if (filter.band.channel < 0) {
                for (int c = 0; c < channels; ++c) x[c] = filter.process(x[c], c);
            } else if (channels <= 2 && filter.band.channel < channels) {
                const int c = filter.band.channel;
                x[c] = filter.process(x[c], c);
            }
        }
        if (channels <= 2) {
            for (int c = 0; c < channels; ++c) {
                p->gain[c] += p->smooth * (p->targetGain[c] - p->gain[c]);
                auto &line = p->delay[c];
                line[p->cursor] = x[c] * p->gain[c];
                const float delay = std::clamp(p->delayFrames[c], 0.f, float(delayCapacity - 2));
                const int whole = int(delay);
                const int first = (p->cursor - whole + delayCapacity) % delayCapacity;
                const int second = (first - 1 + delayCapacity) % delayCapacity;
                x[c] = line[first] + (delay - whole) * (line[second] - line[first]);
            }
            p->cursor = (p->cursor + 1) % delayCapacity;
        }
        if (stereo) {
            p->mix += p->smooth * (p->config.crossfeed - p->mix);
            const auto at = p->crossCursor;
            const float left = p->crossDelay[0][at], right = p->crossDelay[1][at];
            for (int c = 0; c < 2; ++c) {
                p->low[c] += p->lowAlpha * (x[c] - p->low[c]);
                p->crossDelay[c][at] = p->low[c];
            }
            p->crossCursor = (at + 1) % p->crossLength;
            x[0] = (x[0] + p->mix * right) / (1 + p->mix);
            x[1] = (x[1] + p->mix * left) / (1 + p->mix);
        }
        float peak = 0;
        for (int c = 0; c < channels; ++c) peak = std::max(peak, std::abs(x[c]));
        p->makeup += p->smooth * (p->targetMakeup - p->makeup);
        float amplitude = p->makeup;
        if (p->config.compressor) {
            p->envelope += (peak > p->envelope ? p->attack : p->release) * (peak - p->envelope);
            const float db = 20.f * std::log10(std::max(1e-8f, p->envelope));
            amplitude *= p->dynamicsMakeup *
                level(-std::max(0.f, db - p->dynamicsThreshold) * p->dynamicsSlope);
        }
        peak *= amplitude;
        const float wanted = peak > p->ceiling ? p->ceiling / peak : 1.f;
        p->reduction = wanted < p->reduction ? wanted : p->reduction + p->release * (wanted - p->reduction);
        for (int c = 0; c < channels; ++c) {
            data[c][n * stride] = std::clamp(finite(x[c] * amplitude * p->reduction), -1.f, 1.f);
        }
    }
}
