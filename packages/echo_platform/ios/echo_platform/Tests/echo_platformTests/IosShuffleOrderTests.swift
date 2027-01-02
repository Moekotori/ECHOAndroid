import Foundation
import XCTest
@testable import echo_platform

final class IosShuffleOrderTests: XCTestCase {
    func testReshuffleKeepsCurrentOccurrenceAndChangesOrder() {
        let ids = (0..<4).map { _ in UUID() }
        var order = IosShuffleOrder()
        order.refresh(ids, at: 2)
        let before = order.indices
        let revision = order.revision
        order.reshuffle(ids, at: 2)
        XCTAssertEqual(order.indices.first, 2)
        XCTAssertEqual(Set(order.indices), Set(ids.indices))
        XCTAssertNotEqual(order.indices, before)
        XCTAssertGreaterThan(order.revision, revision)
        let after = order.indices
        order.refresh(ids, at: 2)
        XCTAssertEqual(order.indices, after)
    }

    func testNextAndPreviousFollowOnePermutation() throws {
        let ids = (0..<5).map { _ in UUID() }
        var order = IosShuffleOrder()
        order.refresh(ids, at: 2)
        let permutation = order.indices
        XCTAssertEqual(Set(permutation), Set(ids.indices))
        XCTAssertEqual(permutation.first, 2)
        XCTAssertNil(order.neighbor(-1, wrap: false))
        let revision = order.revision
        for current in permutation.dropFirst() {
            let previous = order.indices[order.position]
            XCTAssertEqual(order.neighbor(1, wrap: false), current)
            order.refresh(ids, at: current)
            XCTAssertEqual(order.neighbor(-1, wrap: false), previous)
        }
        XCTAssertEqual(order.revision, revision)
        XCTAssertNil(order.neighbor(1, wrap: false))
        XCTAssertEqual(order.neighbor(1, wrap: true), 2)
    }

    func testInsertNextAndRemovalRespectOccurrences() throws {
        var ids = (0..<5).map { _ in UUID() }
        var order = IosShuffleOrder()
        order.refresh(ids, at: 1)
        let current = ids[try XCTUnwrap(order.neighbor(1, wrap: false))]
        let previous = ids[1]
        let extra = UUID()
        ids.insert(extra, at: 0)
        order.refresh(ids, at: try XCTUnwrap(ids.firstIndex(of: current)), next: extra)
        XCTAssertEqual(order.neighbor(1, wrap: false), 0)
        XCTAssertEqual(ids[try XCTUnwrap(order.neighbor(-1, wrap: false))], previous)
        ids.removeFirst()
        order.refresh(ids, at: try XCTUnwrap(ids.firstIndex(of: current)))
        XCTAssertEqual(ids[try XCTUnwrap(order.neighbor(-1, wrap: false))], previous)
        XCTAssertEqual(order.indices.count, ids.count)
        order.refresh([], at: 0)
        XCTAssertNil(order.neighbor(1, wrap: true))
    }
}
