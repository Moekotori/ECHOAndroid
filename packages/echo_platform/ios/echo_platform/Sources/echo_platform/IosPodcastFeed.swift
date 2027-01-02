import Foundation
#if canImport(FoundationXML)
import FoundationXML
#endif

enum IosBroadcastError: String, Error {
    case invalid = "podcastInvalidAddress", noFeed = "podcastNoPublicFeed"
    case timeout = "podcastTimeout", network = "podcastNetwork", server = "podcastHttp"
    case malformed = "podcastNotFeed", empty = "podcastNoEpisodes"
    case tooLarge = "podcastTooLarge", limit = "podcastLimit"
    case changed = "broadcastChanged", storage = "broadcastStorage"
}

struct IosEpisode: Codable {
    var id: String
    let guid: String
    let title: String
    let media: URL
    let artwork: String?
    let website: String?
    let summary: String
    let durationMs: Int
    let publishedMs: Int
}

struct IosPodcast: Codable {
    let id: String
    let url: URL
    let title: String
    let author: String
    let artwork: String?

    var wire: [String: Any] {
        var map: [String: Any] = ["id": id, "title": title, "author": author, "url": url.absoluteString]
        map["artwork"] = artwork
        return map
    }
}

/// RSS parsing happens away from the UI and never fetches enclosures or
/// external XML resources. IDs survive feed refreshes through their GUIDs.
final class IosPodcastFeed: NSObject, XMLParserDelegate {
    typealias Parsed = (show: IosPodcast, episodes: [IosEpisode])
    static let byteLimit = 16 * 1024 * 1024
    private let source: URL
    private let id: String
    private var stack: [String] = []
    private var value = ""
    private var channel: [String: String] = [:]
    private var episode: [String: String] = [:]
    private var rows: [IosEpisode] = []
    private var seen = Set<String>()
    private var isFeed = false
    private var truncated = false

    private init(url: URL, id: String) {
        source = url
        self.id = id
    }

    static func parse(_ data: Data, source: URL, id: String = UUID().uuidString) throws -> Parsed {
        guard data.count <= byteLimit else { throw IosBroadcastError.tooLarge }
        guard !data.contains(0), data.range(of: Data("<!DOCTYPE".utf8)) == nil,
              data.range(of: Data("<!ENTITY".utf8)) == nil else { throw IosBroadcastError.malformed }
        let reader = IosPodcastFeed(url: source, id: id)
        let parser = XMLParser(data: data)
        parser.shouldResolveExternalEntities = false
        parser.delegate = reader
        let ok = parser.parse()
        if reader.truncated { throw IosBroadcastError.tooLarge }
        guard ok, reader.isFeed, let title = reader.channel["title"], !title.isEmpty else {
            throw IosBroadcastError.malformed
        }
        guard !reader.rows.isEmpty else { throw IosBroadcastError.empty }
        let show = IosPodcast(id: id, url: source, title: title,
            author: reader.channel["itunes:author"] ?? reader.channel["author"] ?? "",
            artwork: reader.channel["image"])
        let latest = reader.rows.enumerated().sorted {
            $0.element.publishedMs == $1.element.publishedMs
                ? $0.offset < $1.offset : $0.element.publishedMs > $1.element.publishedMs
        }.prefix(500).map(\.element)
        return (show, latest)
    }

    private func address(_ raw: String?) -> String? {
        guard let raw, !raw.isEmpty, raw.utf8.count <= 4096,
              let url = URL(string: raw, relativeTo: source)?.absoluteURL,
              IosBroadcastDirectory.web(url.absoluteString) != nil else { return nil }
        return url.absoluteString
    }

    func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?,
                qualifiedName qName: String?, attributes attrs: [String: String] = [:]) {
        guard stack.count < 64 else { truncated = true; parser.abortParsing(); return }
        let name = elementName.lowercased()
        stack.append(name)
        if stack.count <= 4 { value = "" }
        if stack == ["rss", "channel"] { isFeed = true }
        guard stack.starts(with: ["rss", "channel"]) else { return }
        if stack.count == 3 {
            if name == "item" { episode = [:] }
            if name == "itunes:image" { channel["image"] = address(attrs["href"]) }
        } else if stack.count == 4, stack[2] == "item" {
            if name == "itunes:image" { episode["image"] = address(attrs["href"]) }
            if name == "enclosure" || name == "media:content" {
                let type = attrs["type"]?.lowercased() ?? ""
                if episode["media"] == nil && (type.isEmpty || type.hasPrefix("audio/") || type == "application/octet-stream") {
                    episode["media"] = address(attrs["url"])
                }
            }
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        if value.utf8.count < 32_768 { value += String(string.prefix(32_768)) }
    }

    func parser(_ parser: XMLParser, foundCDATA data: Data) {
        self.parser(parser, foundCharacters: String(decoding: data.prefix(32_768), as: UTF8.self))
    }

    func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?,
                qualifiedName qName: String?) {
        guard let name = stack.last else { return }
        defer { stack.removeLast() }
        guard stack.starts(with: ["rss", "channel"]), stack.count <= 4 else { return }
        let text = value.trimmingCharacters(in: .whitespacesAndNewlines)
        if stack.count == 3 {
            if name == "item" { finishEpisode() }
            else if ["title", "author", "itunes:author"].contains(name), !text.isEmpty {
                channel[name] = Self.plain(text, limit: 512)
            }
        } else if stack.count == 4, !text.isEmpty {
            if stack[2] == "image" && name == "url", channel["image"] == nil {
                channel["image"] = address(text)
            } else if stack[2] == "item",
                      ["title", "link", "guid", "description", "content:encoded", "itunes:summary",
                       "pubdate", "itunes:duration"].contains(name) {
                episode[name] = text
            }
        }
    }

    private func finishEpisode() {
        guard let raw = episode["media"], let url = URL(string: raw) else { return }
        let guid = String((episode["guid"] ?? raw).prefix(4096))
        guard seen.insert(guid).inserted else { return }
        let title = Self.plain(episode["title"] ?? url.lastPathComponent, limit: 512)
        let summary = episode["description"] ?? episode["content:encoded"] ?? episode["itunes:summary"] ?? ""
        let date = episode["pubdate"].flatMap { rfc.date(from: $0) ?? iso.date(from: $0) }
        let stamp = max(0, Int((date?.timeIntervalSince1970 ?? 0) * 1000))
        let row = IosEpisode(id: "podcast:" + id + ":" + UUID().uuidString, guid: guid,
            title: title, media: url, artwork: episode["image"], website: address(episode["link"]),
            summary: Self.plain(summary, limit: 4096),
            durationMs: Self.duration(episode["itunes:duration"]), publishedMs: stamp)
        rows.append(row)
        if rows.count > 1000 {
            rows = Array(rows.sorted { $0.publishedMs > $1.publishedMs }.prefix(500))
        }
    }

    private lazy var rfc: DateFormatter = {
        let result = DateFormatter()
        result.locale = Locale(identifier: "en_US_POSIX")
        result.dateFormat = "EEE, d MMM yyyy HH:mm:ss Z"
        return result
    }()
    private lazy var iso = ISO8601DateFormatter()

    static func duration(_ raw: String?) -> Int {
        guard let raw else { return 0 }
        let parts = raw.split(separator: ":", omittingEmptySubsequences: false)
        guard (1...3).contains(parts.count) else { return 0 }
        var total = 0
        for (i, part) in parts.enumerated() {
            guard let n = Int(part), (0...604800).contains(n), i == 0 || n < 60 else { return 0 }
            total = total * 60 + n
        }
        return min(total, 604800) * 1000
    }

    static func plain(_ text: String, limit: Int) -> String {
        let noTags = text.replacingOccurrences(of: "<[^>]*>", with: " ", options: .regularExpression)
            .replacingOccurrences(of: "&amp;", with: "&")
            .replacingOccurrences(of: "&nbsp;", with: " ")
            .replacingOccurrences(of: "&quot;", with: "\"")
            .replacingOccurrences(of: "&#39;", with: "'")
        return String(noTags.split(whereSeparator: \.isWhitespace).joined(separator: " ").prefix(limit))
    }
}
