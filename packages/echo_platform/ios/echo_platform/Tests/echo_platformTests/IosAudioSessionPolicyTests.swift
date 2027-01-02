import XCTest
@testable import echo_platform

final class IosAudioSessionPolicyTests: XCTestCase {
    func testInterruptionsRequirePermissionAndSameSong() {
        var policy = IosAudioSessionPolicy()
        policy.beginInterruption(generation: 1, playing: false)
        XCTAssertFalse(policy.endInterruption(generation: 1, allowed: true))
        policy.beginInterruption(generation: 1, playing: true)
        XCTAssertFalse(policy.endInterruption(generation: 2, allowed: true))
        policy.beginInterruption(generation: 2, playing: true)
        XCTAssertFalse(policy.endInterruption(generation: 2, allowed: false))
        XCTAssertFalse(policy.endInterruption(generation: 2, allowed: true))
        policy.beginInterruption(generation: 2, playing: true)
        XCTAssertTrue(policy.endInterruption(generation: 2, allowed: true))
        XCTAssertFalse(policy.endInterruption(generation: 2, allowed: true))
    }

    func testManualPauseAndUnplugDuringCallCancelResume() {
        var policy = IosAudioSessionPolicy()
        policy.configure(pause: true, resume: true)
        policy.beginInterruption(generation: 2, playing: true)
        policy.cancel()
        XCTAssertFalse(policy.endInterruption(generation: 2, allowed: true))
        policy.beginInterruption(generation: 2, playing: true)
        XCTAssertFalse(policy.lostOutput(generation: 2, playing: false))
        XCTAssertFalse(policy.endInterruption(generation: 2, allowed: true))
        XCTAssertFalse(policy.gainedOutput(generation: 2))
    }

    func testOnlyReconnectAfterDisconnectPauseWhenEnabled() {
        var policy = IosAudioSessionPolicy()
        XCTAssertTrue(policy.lostOutput(generation: 0, playing: true))
        XCTAssertFalse(policy.gainedOutput(generation: 0))
        policy.configure(pause: false, resume: true)
        XCTAssertFalse(policy.lostOutput(generation: 1, playing: true))
        XCTAssertFalse(policy.gainedOutput(generation: 1))
        policy.configure(pause: true, resume: true)
        XCTAssertTrue(policy.lostOutput(generation: 1, playing: true))
        XCTAssertFalse(policy.gainedOutput(generation: 2))
        XCTAssertTrue(policy.lostOutput(generation: 2, playing: true))
        XCTAssertTrue(policy.gainedOutput(generation: 2))
        XCTAssertFalse(policy.gainedOutput(generation: 2))
        XCTAssertTrue(policy.lostOutput(generation: 2, playing: true))
        policy.configure(pause: true, resume: false)
        XCTAssertFalse(policy.gainedOutput(generation: 2))
    }
}
