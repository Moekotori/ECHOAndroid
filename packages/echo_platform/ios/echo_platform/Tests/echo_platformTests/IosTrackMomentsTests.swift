import Foundation
import XCTest
@testable import echo_platform

final class IosTrackMomentsTests: XCTestCase {
    func testLoopBoundsAndSeekOut() {
        XCTAssertNil(IosLoopRange(start: -1, end: 500, duration: 1000))
        XCTAssertNil(IosLoopRange(start: 1, end: Int.min, duration: 1000))
        XCTAssertNil(IosLoopRange(start: 0, end: 499, duration: 1000))
        XCTAssertNil(IosLoopRange(start: 0, end: 1001, duration: 1000))
        XCTAssertNil(IosLoopRange(start: 0, end: 1000, duration: 0))
        let loop = IosLoopRange(start: 500, end: 1000, duration: 1000)
        XCTAssertEqual(loop?.contains(500), true)
        XCTAssertEqual(loop?.contains(999), true)
        XCTAssertEqual(loop?.contains(1000), false)
    }

    func testEditingAndReopeningMoments() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".json")
        defer { try? FileManager.default.removeItem(at: file) }
        let store = IosTrackMoments(file: file)
        let start: [String: Any] = ["id": "a", "positionMs": 250, "label": "Point"]
        _ = try store.handle("editTrackBookmark", args: start, duration: 1000)
        XCTAssertThrowsError(try store.handle("editTrackBookmark", args: start, duration: 1000))
        _ = try store.handle("saveTrackClip", args: ["id": "a", "label": "Verse", "startMs": 250, "endMs": 750], duration: 1000)
        let reopened = IosTrackMoments(file: file)
        let items = try reopened.handle("trackBookmarks", args: ["id": "a"], duration: 1000) as? [[String: Any]]
        let id = try XCTUnwrap(items?.first?["id"] as? String)
        XCTAssertEqual(try reopened.moment(id).position, 250)
        var edit: [String: Any] = ["id": "a", "bookmarkId": id, "expectedLabel": "Point",
                                    "positionMs": 250, "label": "Renamed"]
        _ = try reopened.handle("editTrackBookmark", args: edit, duration: 1000)
        edit["label"] = nil
        XCTAssertThrowsError(try reopened.handle("editTrackBookmark", args: edit, duration: 1000))
        edit["expectedLabel"] = "Renamed"
        _ = try reopened.handle("editTrackBookmark", args: edit, duration: 1000)
        XCTAssertThrowsError(try reopened.moment(id))
        let clips = try reopened.handle("trackClips", args: ["id": "a"], duration: 1000) as? [[String: Any]]
        let key = try XCTUnwrap(clips?.first?["id"] as? String)
        XCTAssertEqual(try reopened.moment(key).end, 750)
        _ = try reopened.handle("deleteTrackClip", args: ["id": key], duration: nil)
        XCTAssertThrowsError(try reopened.moment(key))
    }
}
