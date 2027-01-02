#include "lyricalign/neri_lyricalign_session.h"

#include <algorithm>
#include <cmath>
#include <cstddef>

namespace neri::lyricalign {
namespace {

/** 开头常常很轻，至少听到这么多秒，到目前为止的响度才有参考价值 */
constexpr int kEarliestSeconds = 45;
/** 先用的响度和整首歌的相差超过这么多分贝，那个窗口就要重听 */
constexpr double kLoudnessTolerance = 3.0;
constexpr double kSilence = 1e-6;
/** 不知道歌有多长时，一次为这么多个窗口的结果留出位置，约两分钟 */
constexpr int kWindowsAhead = 8;

double decibelsBetween(double first, double second) {
    return std::fabs(20.0 * std::log10((first + kSilence) / (second + kSilence)));
}

/** 至少能放下 size 个数，要换地方时一次留够 expected 个；让 vector 自己扩大的话，会多占将近一倍 */
template <typename T>
void makeRoom(std::vector<T>& values, std::size_t size, std::size_t expected) {
    if (values.size() >= size) {
        return;
    }
    if (values.capacity() < size) {
        values.reserve(expected);
    }
    values.resize(size);
}

} // namespace

SongSession::SongSession(int sourceRate) : recorder_(std::make_unique<MelRecorder>(sourceRate)) {}

bool SongSession::valid() const {
    const std::lock_guard lock(mutex_);
    return recorder_ != nullptr && recorder_->valid();
}

void SongSession::push(const float* mono, int count) {
    const std::lock_guard lock(mutex_);
    if (!finished_ && recorder_->valid()) {
        recorder_->push(mono, count);
    }
}

bool SongSession::listenEarly(int listeners) {
    const std::lock_guard lock(mutex_);
    if (finished_ || !heard_.empty() || listeners <= 0 || !recorder_->valid()) {
        return false;
    }
    heard_.resize(listeners);
    return true;
}

int SongSession::finishAudio(int listeners) {
    const std::lock_guard lock(mutex_);
    if (finished_ || !recorder_->valid() || (heard_.empty() && listeners <= 0)) {
        return windows_;
    }
    if (heard_.empty()) {
        heard_.resize(listeners);
    }
    finished_ = true;
    recorder_->finish();
    frames_ = static_cast<int>(recorder_->samples() * kScoreFramesPerSecond / kSampleRate);
    // 末尾不到一帧的零头没有结果可留，不值得为它多跑一个窗口
    windows_ = std::min(recorder_->windowCount(), std::max((frames_ + kCoreScoreFrames - 1) / kCoreScoreFrames, 1));
    judged_.resize(windows_);
    for (Heard& heard : heard_) {
        heard.done.resize(windows_);
    }
    discardMisjudgedWindows();
    recorder_->releaseBefore(releasedWindows());
    return windows_;
}

void SongSession::discardMisjudgedWindows() {
    const double loudness = recorder_->loudness();
    for (int index = 0; index < windows_; ++index) {
        Window& window = judged_[index];
        if (window.loudness == 0.0 || decibelsBetween(window.loudness, loudness) <= kLoudnessTolerance) {
            continue;
        }
        window.loudness = 0.0;
        ++window.revision;
        for (Heard& heard : heard_) {
            heard.done[index] = false;
        }
    }
}

int SongSession::availableWindows() const {
    if (finished_) {
        return windows_;
    }
    const bool enough = recorder_->samples() >= static_cast<int64_t>(kEarliestSeconds) * kSampleRate;
    return enough ? recorder_->completeWindows() : 0;
}

int SongSession::firstUnheard(const Heard& heard) {
    return static_cast<int>(std::find(heard.done.begin(), heard.done.end(), false) - heard.done.begin());
}

int SongSession::releasedWindows() const {
    // 还没送完时，听过的也可能要重听
    if (!finished_) {
        return 0;
    }
    int released = windows_;
    for (const Heard& heard : heard_) {
        released = std::min(released, firstUnheard(heard));
    }
    return released;
}

int SongSession::nextWindow(int listener) {
    const std::lock_guard lock(mutex_);
    if (listener < 0 || listener >= static_cast<int>(heard_.size())) {
        return kHeardEverything;
    }
    Heard& heard = heard_[listener];
    const int next = firstUnheard(heard);
    if (next >= availableWindows()) {
        return finished_ ? kHeardEverything : kWaitForAudio;
    }
    heard.claimed = next;
    heard.claimedRevision = next < static_cast<int>(judged_.size()) ? judged_[next].revision : 0;
    return next;
}

bool SongSession::readWindow(int index, float* out) const {
    const std::lock_guard lock(mutex_);
    if (recorder_ == nullptr || index < releasedWindows() || index >= availableWindows()) {
        return false;
    }
    if (index >= static_cast<int>(judged_.size())) {
        judged_.resize(index + 1);
    }
    Window& window = judged_[index];
    if (window.loudness == 0.0) {
        window.loudness = recorder_->loudness();
    }
    recorder_->window(index, window.loudness, out);
    return true;
}

bool SongSession::storeScores(int listener, int index, const float* values, int symbols, bool voiced) {
    const std::lock_guard lock(mutex_);
    if (listener < 0 || listener >= static_cast<int>(heard_.size()) || index < 0 || index >= availableWindows()) {
        return false;
    }
    if (symbols < 2 || (symbols_ != 0 && symbols != symbols_)) {
        return false;
    }
    Heard& heard = heard_[listener];
    const int columns = symbols + (voiced ? 1 : 0);
    if (heard.columns != 0 && heard.columns != columns) {
        return false;
    }
    if (heard.claimed == index) {
        if (index < static_cast<int>(judged_.size()) && heard.claimedRevision != judged_[index].revision) {
            // 计算途中这个窗口作废了，下一次 nextWindow 会再给出它
            return true;
        }
        // 计算途中作废的可能是更早的窗口，这一个照样有效，所以不要求它排在最前
        heard.claimed = -1;
    } else if (index != firstUnheard(heard)) {
        return false;
    }
    symbols_ = symbols;
    heard.columns = columns;
    const int count = finished_ ? std::clamp(frames_ - index * kCoreScoreFrames, 0, kCoreScoreFrames) : kCoreScoreFrames;
    const std::size_t start = static_cast<std::size_t>(index) * kCoreScoreFrames;
    const std::size_t end = start + count;
    const std::size_t expected = finished_ ? static_cast<std::size_t>(frames_) : end + kWindowsAhead * kCoreScoreFrames;
    makeRoom(heard.scores, end * symbols, expected * symbols);
    const float* core = values + static_cast<std::size_t>(kContextScoreFrames) * columns;
    packScores(core, count, symbols, columns, heard.scores.data() + start * symbols);
    if (voiced) {
        makeRoom(heard.voicing, end, expected);
        for (int frame = 0; frame < count; ++frame) {
            heard.voicing[start + frame] = core[static_cast<std::size_t>(frame) * columns + symbols];
        }
    }
    if (index >= static_cast<int>(heard.done.size())) {
        heard.done.resize(index + 1);
    }
    heard.done[index] = true;
    if (allHeard()) {
        recorder_.reset();
    } else if (finished_) {
        recorder_->releaseBefore(releasedWindows());
    }
    return true;
}

bool SongSession::allHeard() const {
    return windows_ > 0 && releasedWindows() == windows_;
}

bool SongSession::ready() const {
    const std::lock_guard lock(mutex_);
    return allHeard();
}

int SongSession::listeners() const {
    const std::lock_guard lock(mutex_);
    return static_cast<int>(heard_.size());
}

FrameScores SongSession::scores(int listener) const {
    const std::lock_guard lock(mutex_);
    if (!allHeard() || listener < 0 || listener >= static_cast<int>(heard_.size())) {
        return {};
    }
    const Heard& heard = heard_[listener];
    const bool voiced = static_cast<int>(heard.voicing.size()) == frames_;
    return {heard.scores.data(), frames_, symbols_, voiced ? heard.voicing.data() : nullptr};
}

} // namespace neri::lyricalign
