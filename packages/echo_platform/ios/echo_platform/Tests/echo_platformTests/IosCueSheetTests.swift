import Foundation
import XCTest
@testable import echo_platform

final class IosCueSheetTests: XCTestCase {
    func testTrackTimesScopeAndUnambiguousReplacement() throws {
        let sheet = try XCTUnwrap(IosCueSheet("""
        TITLE "Set"
        REM GENRE Default
        FILE "Disc.flac" WAVE
          TRACK 01 AUDIO
            TITLE "A"
            REM GENRE Rock
            INDEX 01 00:00:00
          TRACK 02 AUDIO
            TITLE "B"
            FLAGS PRE
            PREGAP 00:01:00
            INDEX 01 00:04:01
        """))
        let cue = URL(fileURLWithPath: "/music/Disc.cue")
        let tak = URL(fileURLWithPath: "/music/Disc.tak")
        let tracks = try XCTUnwrap(sheet.match(cue, files: [tak])[tak])
        XCTAssertEqual(tracks.map(\.genre), ["Rock", "Default"])
        XCTAssertEqual(tracks[0].endUs, 4013333)
        XCTAssertEqual(tracks[1].startUs, tracks[0].endUs)
        XCTAssertEqual(tracks[1].before, 75)
        XCTAssertTrue(tracks[1].pre)
        XCTAssertTrue(sheet.match(cue, files: [tak, URL(fileURLWithPath: "/music/Disc.ape")]).isEmpty)
        XCTAssertNil(IosCueSheet("TRACK 01 AUDIO\nINDEX 01 01:99:00"))
    }
}
