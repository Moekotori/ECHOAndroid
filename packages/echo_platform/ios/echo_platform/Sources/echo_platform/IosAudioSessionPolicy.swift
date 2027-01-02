/// Only the occurrence that actually lost audio may resume. Manual pauses,
/// picking a different song, route loss during a call and errors cancel it.
struct IosAudioSessionPolicy {
    private(set) var pauseOnDisconnect = true
    private(set) var resumeOnReconnect = false
    private var interrupted: Int?
    private var disconnected: Int?

    mutating func configure(pause: Bool, resume: Bool) {
        pauseOnDisconnect = pause
        resumeOnReconnect = pause && resume
        if !resumeOnReconnect { disconnected = nil }
    }

    mutating func cancel() {
        interrupted = nil
        disconnected = nil
    }

    mutating func beginInterruption(generation: Int, playing: Bool) {
        disconnected = nil
        if playing { interrupted = generation }
    }

    mutating func endInterruption(generation: Int, allowed: Bool) -> Bool {
        defer { interrupted = nil }
        return allowed && interrupted == generation
    }

    mutating func lostOutput(generation: Int, playing: Bool) -> Bool {
        interrupted = nil
        guard pauseOnDisconnect && playing else { return false }
        disconnected = resumeOnReconnect ? generation : nil
        return true
    }

    mutating func gainedOutput(generation: Int) -> Bool {
        defer { disconnected = nil }
        return resumeOnReconnect && disconnected == generation
    }
}
