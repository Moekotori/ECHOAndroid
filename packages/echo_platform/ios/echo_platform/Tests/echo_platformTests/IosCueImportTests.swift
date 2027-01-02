import Foundation
import XCTest
@testable import echo_platform

final class IosCueImportTests: XCTestCase {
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
