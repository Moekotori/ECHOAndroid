import Foundation
import XCTest
@testable import echo_platform

final class IosBroadcastTests: XCTestCase {
    private let address = URL(string: "https://example.org/shows/rss.xml")!
    private let xml = Data("""
        <?xml version="1.0"?>
        <rss version="2.0" xmlns:itunes="http://www.itunes.com/dtds/podcast-1.0.dtd">
          <channel>
            <title>Listening</title><itunes:author>Example</itunes:author>
            <itunes:image href="/art.jpg"/>
            <item><title>First</title><guid>ep-1</guid>
              <pubDate>Sun, 01 Jan 2023 11:00:00 +0000</pubDate>
              <description><![CDATA[<p>One &amp; two</p>]]></description>
              <itunes:duration>1:02:03</itunes:duration>
              <enclosure url="one.mp3" type="audio/mpeg"/>
            </item>
            <item><title>Copy</title><guid>ep-1</guid><enclosure url="other.mp3"/></item>
            <item><title>Photo</title><enclosure url="/preview.png" type="image/png"/></item>
            <item><title>Second</title><guid>ep-2</guid>
              <pubDate>Mon, 02 Jan 2023 11:00:00 +0000</pubDate>
              <enclosure url="/two.m4a" type="audio/mp4"/>
            </item>
          </channel>
        </rss>
        """.utf8)

    func testRSSMetadataOrderingAndPrivateURLs() throws {
        let parsed = try IosPodcastFeed.parse(xml, source: address)
        XCTAssertEqual(parsed.show.author, "Example")
        XCTAssertEqual(parsed.show.artwork, "https://example.org/art.jpg")
        XCTAssertEqual(parsed.episodes.map(\.title), ["Second", "First"])
        let first = try XCTUnwrap(parsed.episodes.last)
        XCTAssertEqual(first.durationMs, 3723000)
        XCTAssertEqual(first.summary, "One & two")
        XCTAssertEqual(first.media.absoluteString, "https://example.org/shows/one.mp3")
        XCTAssertEqual(IosPodcastFeed.duration("90"), 90000)
        XCTAssertEqual(IosPodcastFeed.duration("1:70:05"), 0)
        XCTAssertEqual(try IosBroadcastDirectory.normalize(" feed://example.org/rss#fragment ").absoluteString,
                       "https://example.org/rss")
        for bad in ["file:///var/data", "http://id:pw@example.org/rss", "https://", "rss url", "xiaoyuzhoufm.com/feed"] {
            XCTAssertThrowsError(try IosBroadcastDirectory.normalize(bad))
        }
        for text in ["<html/>", "<!DOCTYPE rss><rss/>", "<rss><channel><title>Empty</title></channel></rss>"] {
            XCTAssertThrowsError(try IosPodcastFeed.parse(Data(text.utf8), source: address))
        }
    }

    func testProgressSurvivesRefreshAndRelaunchButNotUnfollow() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let directory = IosBroadcastDirectory { [xml] _, _ in xml }
        let store = IosBroadcastStore(root: root, directory: directory)
        let subscribed = try await store.dispatch("subscribe", args: ["url": address.absoluteString])
        let show = try XCTUnwrap((subscribed as? [String: Any])?["id"] as? String)
        let response = try await store.dispatch("episodes", args: ["id": show, "query": "One & two"])
        let rows = try XCTUnwrap((response as? [String: Any])?["episodes"] as? [[String: Any]])
        XCTAssertEqual(rows.count, 1)
        let id = try XCTUnwrap(rows.first?["id"] as? String)
        XCTAssertTrue(id.hasPrefix("podcast:"))
        XCTAssertNil(rows.first?["media"])
        try await store.checkpoint(id, position: 4000, played: false)
        _ = try await store.dispatch("refreshFeed", args: ["id": show])
        let fresh = IosBroadcastStore(root: root, directory: directory)
        let resume = try await fresh.dispatch("continueEpisode", args: ["id": show])
        XCTAssertEqual((resume as? [String: Any])?["id"] as? String, id)
        let playback = try await fresh.audio(id, restart: false)
        XCTAssertEqual(playback.positionMs, 4000)
        XCTAssertEqual(playback.album, "Listening")
        let restarted = try await fresh.audio(id, restart: true)
        XCTAssertEqual(restarted.positionMs, 0)
        _ = try await fresh.dispatch("markPlayed", args: ["id": id, "played": true])
        let finished = try await fresh.dispatch("continueEpisode", args: ["id": show])
        XCTAssertNil(finished)
        _ = try await fresh.dispatch("unfollow", args: ["id": show])
        do {
            try await fresh.checkpoint(id, position: 12000, played: false)
            XCTFail("A stale playback event recreated an unfollowed show")
        } catch IosBroadcastError.changed {}
    }

    func testStationDeduplicationFavoriteAndRemove() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = IosBroadcastStore(root: root, directory: IosBroadcastDirectory { _, _ in
            XCTFail("Local edits should not request network data")
            throw IosBroadcastError.network
        })
        let station = ["id": "test", "name": "Example", "url": "https://example.org/live"]
        _ = try await store.dispatch("addStation", args: station)
        let result = try await store.dispatch("favoriteStation", args: station)
        let rows = try XCTUnwrap(result as? [[String: Any]])
        XCTAssertEqual(rows.count, 1)
        XCTAssertEqual(rows.first?["favorite"] as? Bool, true)
        let value = try IosStation(rows[0])
        XCTAssertTrue(IosBroadcastAudio(value).live)
        let empty = try await store.dispatch("deleteStation", args: ["id": value.id])
        XCTAssertEqual((empty as? [[String: Any]])?.count, 0)
    }

    func testDirectoryPagingAndAppleLinks() async throws {
        let directory = IosBroadcastDirectory { url, _ in
            if url.host == "itunes.apple.com" {
                if url.path.hasSuffix("/json") {
                    return Data(#"{"feed":{"entry":[{"id":{"attributes":{"im:id":"456"}}},{"id":{"attributes":{"im:id":"123"}}}]}}"#.utf8)
                }
                return Data(#"{"results":[{"collectionId":123,"collectionName":"A","feedUrl":"https://example.org/a"},{"collectionId":456,"collectionName":"B","feedUrl":"https://example.org/b"}]}"#.utf8)
            }
            XCTAssertTrue(url.query?.contains("offset=20") == true)
            return try JSONSerialization.data(withJSONObject: (0..<21).map {
                ["name": "Station \($0)", "stationuuid": String($0), "url": "https://example.org/\($0)"]
            })
        }
        let chart = try await directory.podcasts(["country": "jp"], top: true)
        XCTAssertEqual(chart.compactMap { $0["title"] }, ["B", "A"])
        let url = try await directory.resolve("https://podcasts.apple.com/jp/podcast/name/id123")
        XCTAssertEqual(url.absoluteString, "https://example.org/a")
        let page = try await directory.radio(["page": 1], browse: true) as? [String: Any]
        XCTAssertEqual((page?["stations"] as? [[String: Any]])?.count, 20)
        XCTAssertEqual(page?["hasNext"] as? Bool, true)
    }
}
