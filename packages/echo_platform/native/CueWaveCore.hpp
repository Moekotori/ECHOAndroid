#pragma once
// Sample-accurate PCM export shared by Android and the optional iOS FFmpeg target.
// Input/output descriptors are borrowed. No protocol, filename or network IO is delegated to FFmpeg.
#include <algorithm>
#include <array>
#include <cerrno>
#include <cmath>
#include <cstdint>
#include <cstdio>
#include <cstring>
#include <limits>
#include <unistd.h>
#include <vector>
extern "C" {
#include <libavcodec/avcodec.h>
#include <libavformat/avformat.h>
#include <libavutil/opt.h>
#include <libswresample/swresample.h>
}

namespace echo_cue {
constexpr int64_t MaxOutput = 768LL * 1024 * 1024;
struct Input {
    int fd;
    int64_t offset, length, pos = 0;
    static int read(void* self, uint8_t* dst, int n) {
        auto& s = *static_cast<Input*>(self);
        if (s.pos >= s.length) return AVERROR_EOF;
        const auto wanted = std::min<int64_t>(n, s.length - s.pos);
        ssize_t count;
        do {
#ifdef __ANDROID__
            count = pread64(s.fd, dst, wanted, s.offset + s.pos);
#else
            count = pread(s.fd, dst, wanted, s.offset + s.pos);
#endif
        } while (count < 0 && errno == EINTR);
        if (count <= 0) return AVERROR(EIO);
        s.pos += count;
        return static_cast<int>(count);
    }
    static int64_t seek(void* self, int64_t offset, int whence) {
        auto& s = *static_cast<Input*>(self);
        whence &= ~AVSEEK_FORCE;
        if (whence == AVSEEK_SIZE) return s.length;
        int64_t base = whence == SEEK_SET ? 0 : whence == SEEK_CUR ? s.pos : whence == SEEK_END ? s.length : -1;
        if (base < 0 || offset < -base || offset > s.length - base) return AVERROR(EINVAL);
        return s.pos = base + offset;
    }
};

struct Wave {
    FILE* out = nullptr;
    int channels = 0, rate = 0, bytes = 0;
    int64_t size = 0;
    double b0 = 1, b1 = 0, a1 = 0;
    double state[8] = {};
    ~Wave() { if (out) fclose(out); }
    bool open(int fd, int count, int hz, int precision, bool pre) {
        if (count < 1 || count > 8 || hz < 8000 || hz > 768000) return false;
        channels = count; rate = hz; bytes = precision > 24 ? 4 : precision > 16 ? 3 : 2;
        if (pre) {
            // Bilinear transform of the CD 50/15 microsecond playback curve.
            const double p = 2.0 * rate * 50e-6, z = 2.0 * rate * 15e-6;
            b0 = (1 + z) / (1 + p);
            b1 = (1 - z) / (1 + p);
            a1 = (1 - p) / (1 + p);
        }
        int copy = dup(fd);
        if (copy < 0) return false;
        out = fdopen(copy, "wb");
        if (!out) { close(copy); return false; }
        return fseek(out, 44, SEEK_SET) == 0;
    }
    bool silence(int frames75) {
        int64_t left = ((static_cast<int64_t>(frames75) * rate + 37) / 75) * channels * bytes;
        if (left + size > MaxOutput) return false;
        static const uint8_t zero[16384] = {};
        while (left > 0) {
            const size_t n = std::min<int64_t>(left, sizeof(zero));
            if (fwrite(zero, 1, n, out) != n) return false;
            left -= n;
            size += n;
        }
        return true;
    }
    bool append(const double* samples, int n, int skip, bool filter) {
        if (n < 0 || skip < 0 || skip > n || size + int64_t(n - skip) * channels * bytes > MaxOutput) return false;
        const int bits = bytes * 8;
        const int64_t scale = int64_t{1} << (bits - 1);
        uint8_t buffer[32768];
        size_t used = 0;
        for (int f = filter ? 0 : skip; f < n; ++f) {
            for (int c = 0; c < channels; ++c) {
                double x = samples[f * channels + c];
                if (!std::isfinite(x)) x = 0;
                if (filter) {
                    const double y = x * b0 + state[c];
                    state[c] = x * b1 - y * a1;
                    x = y;
                }
                if (f < skip) continue;
                const auto v = static_cast<uint32_t>(std::min<int64_t>(scale - 1,
                    std::llround(std::clamp(x, -1.0, 1.0) * scale)));
                if (used + bytes > sizeof(buffer)) {
                    if (fwrite(buffer, 1, used, out) != used) return false;
                    used = 0;
                }
                for (int i = 0; i < bytes; ++i) buffer[used++] = static_cast<uint8_t>(v >> (8 * i));
            }
        }
        size += int64_t(n - skip) * channels * bytes;
        return fwrite(buffer, 1, used, out) == used;
    }
    bool finish() {
        if ((size & 1) && fputc(0, out) == EOF) return false;
        uint8_t header[44] = {};
        auto set = [&](int at, uint32_t value, int n = 4) {
            for (int i = 0; i < n; ++i) header[at+i] = static_cast<uint8_t>(value >> (8*i));
        };
        memcpy(header, "RIFF", 4); set(4, size + 36 + (size & 1));
        memcpy(header+8, "WAVEfmt ", 8); set(16, 16); set(20, 1, 2); set(22, channels, 2);
        set(24, rate); set(28, rate * channels * bytes); set(32, channels * bytes, 2); set(34, bytes*8, 2);
        memcpy(header+36, "data", 4); set(40, size);
        return fseek(out, 0, SEEK_SET) == 0 && fwrite(header, 1, sizeof(header), out) == sizeof(header)
            && fflush(out) == 0 && !ferror(out);
    }
};

struct Decoder {
    AVFormatContext* fmt = nullptr;
    AVIOContext* io = nullptr;
    AVCodecContext* codec = nullptr;
    AVPacket* pkt = av_packet_alloc();
    AVFrame* frame = av_frame_alloc();
    SwrContext* swr = nullptr;
    AVDictionary* options = nullptr;
    ~Decoder() {
        av_dict_free(&options);
        swr_free(&swr);
        av_frame_free(&frame);
        av_packet_free(&pkt);
        avcodec_free_context(&codec);
        avformat_close_input(&fmt);
        if (io) { av_freep(&io->buffer); avio_context_free(&io); }
    }
};

inline bool render(int input, int64_t offset, int64_t length, int output, int64_t startUs,
                   int64_t endUs, int beforeFrames, int afterFrames, bool pre, int cd, bool cast) {
    if (input < 0 || output < 0 || offset < 0 || length <= 0 || length > INT64_MAX - offset ||
        startUs < 0 || startUs > 604800000000LL || endUs < 0 || (endUs && endUs <= startUs) ||
        endUs > 604800000000LL || beforeFrames < 0 || beforeFrames > 270000 ||
        afterFrames < 0 || afterFrames > 270000) return false;
    Input source{input, offset, length};
    Decoder d;
    Wave wave;
    d.fmt = avformat_alloc_context();
    if (!d.pkt || !d.frame || !d.fmt) return false;
    auto buffer = static_cast<uint8_t*>(av_malloc(65536));
    if (!buffer) return false;
    d.io = avio_alloc_context(buffer, 65536, 0, &source, Input::read, nullptr, Input::seek);
    if (!d.io) { av_free(buffer); return false; }
    d.fmt->pb = d.io;
    d.fmt->flags |= AVFMT_FLAG_CUSTOM_IO;
    d.fmt->probesize = 4 * 1024 * 1024;
    d.fmt->max_analyze_duration = 4000000;
    d.fmt->max_index_size = 1024 * 1024;
    d.fmt->max_streams = 32;
    av_dict_set(&d.options, "protocol_whitelist", "", 0);
    av_dict_set(&d.options, "format_whitelist",
        "tak,ape,flac,wv,wav,w64,tta,aiff,mp3,ogg,asf,mov,mp4,m4a,3gp,3g2,mj2,s16le,s16be,caf,au", 0);
    const AVInputFormat* raw = nullptr;
    if (cd) {
        raw = av_find_input_format(cd == 1 ? "s16le" : "s16be");
        if (!raw) return false;
        av_dict_set(&d.options, "sample_rate", "44100", 0);
        av_dict_set(&d.options, "ch_layout", "stereo", 0);
    }
    if (avformat_open_input(&d.fmt, nullptr, raw, &d.options) < 0 ||
        avformat_find_stream_info(d.fmt, nullptr) < 0) return false;
    const AVCodec* decoder = nullptr;
    const int index = av_find_best_stream(d.fmt, AVMEDIA_TYPE_AUDIO, -1, -1, &decoder, 0);
    if (!decoder || index < 0) return false;
    AVStream* stream = d.fmt->streams[index];
    d.codec = avcodec_alloc_context3(decoder);
    if (!d.codec || avcodec_parameters_to_context(d.codec, stream->codecpar) < 0) return false;
    d.codec->pkt_timebase = stream->time_base;
    d.codec->thread_count = 1;
    if (avcodec_open2(d.codec, decoder, nullptr) < 0) return false;
    const int rate = d.codec->sample_rate, channels = d.codec->ch_layout.nb_channels;
    const int bits = d.codec->bits_per_raw_sample ? d.codec->bits_per_raw_sample : d.codec->bits_per_coded_sample;
    if (!wave.open(output, channels, rate, cast ? 16 : std::max(bits, pre ? 24 : 16), pre)
        || !wave.silence(beforeFrames)) return false;
    const auto first = av_rescale_rnd(startUs, rate, 1000000, AV_ROUND_UP);
    const auto stop = endUs ? av_rescale_rnd(endUs, rate, 1000000, AV_ROUND_UP) : INT64_MAX;
    const auto origin = stream->start_time == AV_NOPTS_VALUE ? 0 : stream->start_time;
    // Keep preroll for PRE and codec warmup. On formats without reliable frame timestamps
    // (notably TAK), count decoded frames from zero rather than estimating a byte offset.
    const bool canSeek = stream->codecpar->codec_id == AV_CODEC_ID_FLAC ||
        (cd != 0) || strcmp(d.fmt->iformat->name, "wav") == 0;
    bool locate = false;
    if (canSeek && startUs > 5000000) {
        const auto pos = origin + av_rescale_q(startUs - 2000000, AV_TIME_BASE_Q, stream->time_base);
        if (av_seek_frame(d.fmt, index, pos, AVSEEK_FLAG_BACKWARD) >= 0) {
            avcodec_flush_buffers(d.codec);
            locate = true;
        } else {
            if (av_seek_frame(d.fmt, index, origin, AVSEEK_FLAG_BACKWARD) < 0) return false;
        }
    }
    int64_t cursor = 0, written = 0;
    std::vector<double> samples;
    bool done = false;
    while (!done && cursor < stop) {
        int rc = av_read_frame(d.fmt, d.pkt);
        if (rc == AVERROR_EOF) done = true;
        else if (rc < 0) return false;
        else if (d.pkt->stream_index != index) { av_packet_unref(d.pkt); continue; }
        if (!done && d.pkt->size > 16 * 1024 * 1024) return false;
        rc = avcodec_send_packet(d.codec, done ? nullptr : d.pkt);
        av_packet_unref(d.pkt);
        if (rc < 0) return false;
        while (cursor < stop) {
            rc = avcodec_receive_frame(d.codec, d.frame);
            if (rc == AVERROR_EOF || rc == AVERROR(EAGAIN)) break;
            if (rc < 0 || d.frame->sample_rate != rate || d.frame->ch_layout.nb_channels != channels ||
                d.frame->nb_samples < 1 || d.frame->nb_samples > 1048576) return false;
            if (locate) {
                if (d.frame->best_effort_timestamp == AV_NOPTS_VALUE) return false;
                cursor = av_rescale_q(d.frame->best_effort_timestamp - origin, stream->time_base, AVRational{1, rate});
                if (cursor < 0 || cursor > first) return false;
                locate = false;
            }
            const int n = d.frame->nb_samples;
            if (cursor + n > first - (pre ? rate : 0)) {
                if (!d.swr) {
                    if (swr_alloc_set_opts2(&d.swr, &d.frame->ch_layout, AV_SAMPLE_FMT_DBL, rate,
                        &d.frame->ch_layout, static_cast<AVSampleFormat>(d.frame->format), rate, 0, nullptr) < 0 ||
                        swr_init(d.swr) < 0) return false;
                }
                samples.resize(static_cast<size_t>(n) * channels);
                auto* dst = reinterpret_cast<uint8_t*>(samples.data());
                if (swr_convert(d.swr, &dst, n, const_cast<const uint8_t**>(d.frame->extended_data), n) != n) return false;
                int limit = static_cast<int>(std::min<int64_t>(n, stop - cursor));
                int skip = static_cast<int>(std::clamp<int64_t>(first - cursor, 0, limit));
                if (!wave.append(samples.data(), limit, skip, pre)) return false;
                written += limit - skip;
            }
            cursor += n;
            av_frame_unref(d.frame);
        }
    }
    // A truncated decoder result must not be advertised as a complete transfer.
    if (written <= 0 || (endUs && cursor + (rate + 999) / 1000 < stop)) return false;
    return wave.silence(afterFrames) && wave.finish();
}
} // namespace echo_cue
