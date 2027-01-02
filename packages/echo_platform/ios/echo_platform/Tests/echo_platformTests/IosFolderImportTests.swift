import Foundation
import XCTest
@testable import echo_platform

final class IosFolderImportTests: XCTestCase {
    func testOrderHiddenFilesLinksAndLimit() throws {
        let storage = FileManager.default
        let base = storage.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let folder = base.appendingPathComponent("Music")
        let album = folder.appendingPathComponent("Record")
        try storage.createDirectory(at: album, withIntermediateDirectories: true)
        defer { try? storage.removeItem(at: base) }
        for name in ["10.mp3", "2.mp3", "2.lrc", ".cache.mp3", "note.pdf"] {
            try Data().write(to: album.appendingPathComponent(name))
        }
        let outside = base.appendingPathComponent("other.mp3")
        try Data().write(to: outside)
        try storage.createSymbolicLink(at: album.appendingPathComponent("link.mp3"), withDestinationURL: outside)
        let accepted: (URL) -> Bool = { ["mp3", "lrc"].contains($0.pathExtension) }
        let files = try IosFolderImport.collect(folder, accept: accepted)
        XCTAssertEqual(files.map(\.lastPathComponent), ["2.lrc", "2.mp3", "10.mp3"])
        XCTAssertThrowsError(try IosFolderImport.collect(folder, limit: 2, accept: accepted)) {
            XCTAssertEqual($0 as? IosFolderImport.Failure, .limit)
        }
        XCTAssertThrowsError(try IosFolderImport.collect(outside, accept: accepted))
        try Data([1, 2]).write(to: album.appendingPathComponent("2.mp3"))
        XCTAssertThrowsError(try IosFolderImport.collect(folder, byteLimit: 1, accept: accepted))
    }

    func testIdenticalCopiesOnly() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let a = folder.appendingPathComponent("a")
        let b = folder.appendingPathComponent("b")
        let c = folder.appendingPathComponent("c")
        try Data([1, 2]).write(to: a)
        try Data([1, 2]).write(to: b)
        try Data([1, 3]).write(to: c)
        var copies = IosFolderImport.CopyIndex()
        copies.remember(a, key: ["same.flac"])
        XCTAssertFalse(copies.insertIfNew(b, key: ["same.flac"]))
        XCTAssertTrue(copies.insertIfNew(c, key: ["same.flac"]))
        XCTAssertTrue(copies.insertIfNew(b, key: ["different.flac"]))
        try FileManager.default.removeItem(at: a)
        XCTAssertTrue(copies.insertIfNew(b, key: ["same.flac"]))
    }
}
