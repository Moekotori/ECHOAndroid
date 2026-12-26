import Foundation
import XCTest
@testable import echo_platform

final class IosCueImportTests: XCTestCase {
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

    func testLegacySelectionAndNamedDocuments() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let old = IosLocalLyrics.file(for: "old", in: directory, selected: true)
        try Data("[00:01]A".utf8).write(to: old)
        XCTAssertEqual(IosLocalLyrics.text(for: "old", in: directory, selected: true), "[00:01]A")
        let named = [["name": "Disc.lyrics.json", "text": "{}", "role": "primary", "whole": "1"]]
        XCTAssertTrue(IosLocalLyrics.store(named, for: "new", in: directory))
        XCTAssertEqual(IosLocalLyrics.documents(for: "new", in: directory), named)
    }
}
