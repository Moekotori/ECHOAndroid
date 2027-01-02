#pragma once

#include "lyricalign/neri_lyricalign_mel.h"
#include "lyricalign/neri_lyricalign_song.h"

#include <memory>
#include <mutex>
#include <vector>

namespace neri::lyricalign {

/** 模型每 20 毫秒输出一帧，一个窗口是 20 秒 */
constexpr int kWindowScoreFrames = 20 * kScoreFramesPerSecond;
constexpr int kContextScoreFrames = 2 * kScoreFramesPerSecond;
constexpr int kCoreScoreFrames = kWindowScoreFrames - 2 * kContextScoreFrames;

/** 声音还没送完时，nextWindow 用这两个数表示没有窗口可听 */
constexpr int kWaitForAudio = -1;
constexpr int kHeardEverything = -2;

/**
 * 一首歌从音频到逐帧读音概率的全过程，可以一条线程送音频、每个模型各用一条线程听
 *
 * 音频按顺序送。模型不必等它送完：调用 listenEarly 之后，声音攒够了就能开始，nextWindow 告诉每个模型下一个该听哪里。
 * 响度要按整首歌归一化，先听的窗口只能用到那时为止的响度；送完以后发现差得太多，就由 nextWindow 再要一遍。
 * 差得不多时结果几乎一样：20 首有人工逐词时间的歌，响度错 4 dB，开头移动超过 0.05 秒的词不到 0.6%，准确度不变。
 * 最后只留下概率；同一首歌换了歌词，可以直接再对齐一次
 */
class SongSession {
public:
    explicit SongSession(int sourceRate);

    bool valid() const;

    void push(const float* mono, int count);

    /** 不等音频送完就开始听；listeners 是一共有几个模型来听，至少一个。只能在送完之前调用一次，采样率不支持时返回 false */
    bool listenEarly(int listeners);

    /** 音频送完，返回每个模型要听几个窗口，一点声音都没有时是 0；已经用 listenEarly 说过有几个模型时，以那次为准 */
    int finishAudio(int listeners);

    /** 这个模型下一个该听的窗口；没有时返回 kWaitForAudio 或 kHeardEverything */
    int nextWindow(int listener);

    /** 写出 kMelBands * kWindowMelFrames 个数；每个模型都听过的窗口不能再取 */
    bool readWindow(int index, float* out) const;

    /**
     * 收下第 listener 个模型对一个窗口的输出，每个模型都要按 nextWindow 给的顺序交
     * values 是 kWindowScoreFrames 帧，每帧 symbols 个符号的得分；voiced 时后面还有一个数，是有没有人唱。
     * 同一个模型每次给的格式都要一样
     */
    bool storeScores(int listener, int index, const float* values, int symbols, bool voiced);

    /** 每个模型都听完了所有窗口 */
    bool ready() const;

    int listeners() const;

    /** 每个模型都听完之前是空的 */
    FrameScores scores(int listener) const;

private:
    struct Heard {
        std::vector<uint16_t> scores;
        std::vector<float> voicing;
        /** 模型每帧给出几个数，0 是还没有听过 */
        int columns = 0;
        /** 听过的窗口 */
        std::vector<bool> done;
        /** 上一次由 nextWindow 给出的窗口，和它那时的 Window::revision */
        int claimed = -1;
        int claimedRevision = 0;
    };

    struct Window {
        /** 第一次取用时的响度，每个模型听到的因此一样；0 是还没有取过 */
        double loudness = 0.0;
        /** 作废一次加一，作废之前取走的那次计算不算数 */
        int revision = 0;
    };

    bool allHeard() const;

    /** 现在能听的窗口有几个 */
    int availableWindows() const;

    static int firstUnheard(const Heard& heard);

    /** 每个模型都已经听过的窗口有几个，从头数 */
    int releasedWindows() const;

    /** 送完音频以后，让响度差得太多的窗口重听 */
    void discardMisjudgedWindows();

    mutable std::mutex mutex_;
    std::unique_ptr<MelRecorder> recorder_;
    std::vector<Heard> heard_;
    // 取用窗口时才记下用了多大的响度
    mutable std::vector<Window> judged_;
    bool finished_ = false;
    int symbols_ = 0;
    int windows_ = 0;
    int frames_ = 0;
};

} // namespace neri::lyricalign
