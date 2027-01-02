import Foundation

struct IosStation: Codable {
    let id: String
    let name: String
    let url: URL
    let genre: String
    let codec: String?
    let artwork: String?
    var favorite: Bool

    init(_ map: [String: Any], new: Bool = false) throws {
        let identity = new ? UUID().uuidString : (map["id"] as? String ?? "")
        let title = (map["name"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard let stream = IosBroadcastDirectory.web(map["url"] as? String),
              !title.isEmpty, !identity.isEmpty, identity.utf8.count <= 256 else { throw IosBroadcastError.invalid }
        id = identity
        url = stream
        name = String(title.prefix(256))
        genre = String((map["genre"] as? String ?? "").prefix(80))
        codec = (map["codec"] as? String).map { String($0.prefix(32)) }
        artwork = IosBroadcastDirectory.web(map["artwork"] as? String)?.absoluteString
        favorite = false
    }

    var wire: [String: Any] {
        var row: [String: Any] = ["id": id, "name": name, "url": url.absoluteString,
                                  "genre": genre, "favorite": favorite]
        row["codec"] = codec
        row["artwork"] = artwork
        return row
    }
}

/// Use the same public catalog operations as Android. A feed URL is resolved
/// before downloading any XML; catalog lookups never start audio playback.
struct IosBroadcastDirectory {
    typealias Reader = (URL, Int) async throws -> Data
    private let read: Reader
    init(read: @escaping Reader) { self.read = read }

    static func web(_ raw: String?) -> URL? {
        guard let raw, raw.utf8.count <= 4096, !raw.contains(where: \.isWhitespace),
              let url = URL(string: raw), ["https", "http"].contains(url.scheme?.lowercased() ?? ""),
              url.host?.isEmpty == false, url.user == nil, url.password == nil,
              url.fragment == nil else { return nil }
        return url
    }

    static func normalize(_ raw: String) throws -> URL {
        var text = String(raw.trimmingCharacters(in: .whitespacesAndNewlines).prefix { $0 != "#" })
        for prefix in ["feed:", "itpc:", "pcast:", "podcast:"] where text.lowercased().hasPrefix(prefix) {
            text.removeFirst(prefix.count)
            if text.hasPrefix("//") { text = "https:" + text }
            break
        }
        if !text.contains("://") { text = "https://" + text }
        guard let url = web(text), let host = url.host?.lowercased(), host.contains(".") else {
            throw IosBroadcastError.invalid
        }
        guard host != "xiaoyuzhoufm.com", !host.hasSuffix(".xiaoyuzhoufm.com") else { throw IosBroadcastError.noFeed }
        return url
    }

    private func request(_ path: String, _ query: [String: String] = [:],
                         host: String = "itunes.apple.com", limit: Int = 1024 * 1024) async throws -> Any {
        var components = URLComponents()
        components.scheme = "https"
        components.host = host
        components.path = path
        if !query.isEmpty {
            components.queryItems = query.map { URLQueryItem(name: $0.key, value: $0.value) }
            components.percentEncodedQuery = components.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        }
        guard let url = components.url else { throw IosBroadcastError.invalid }
        return try JSONSerialization.jsonObject(with: try await read(url, limit))
    }

    func radio(_ args: [String: Any], browse: Bool) async throws -> Any {
        let page = min(1000, max(0, args["page"] as? Int ?? 0))
        let cc = (args["countryCode"] as? String ?? "").uppercased()
        let term = String((args["query"] as? String ?? "").prefix(80))
        let query = ["name": term, "countrycode": cc.count == 2 ? cc : "",
                     "tag": String((args["tag"] as? String ?? "").prefix(80)),
                     "offset": String(page * 20), "limit": browse ? "21" : "25",
                     "hidebroken": "true", "order": "clickcount", "reverse": "true"]
        for host in ["de1.api.radio-browser.info", "fi1.api.radio-browser.info"] {
            guard let data = try? await request("/json/stations/search", query,
                host: host, limit: 256 * 1024) as? [[String: Any]] else { continue }
            var seen = Set<URL>()
            let visible = data.prefix(browse ? 20 : 25).compactMap { row -> [String: Any]? in
                guard let uuid = row["stationuuid"] as? String, !uuid.isEmpty,
                      let url = Self.web(row["url_resolved"] as? String) ?? Self.web(row["url"] as? String),
                      let name = row["name"] as? String, seen.insert(url).inserted else { return nil }
                let station = try? IosStation([
                    "id": "directory-" + uuid, "name": name, "url": url.absoluteString,
                    "genre": row["tags"] as? String ?? "", "codec": row["codec"] as? String ?? "",
                    "artwork": row["favicon"] as? String ?? ""
                ])
                return station?.wire
            }
            if browse { return ["stations": visible, "hasNext": data.count > 20] as [String: Any] }
            return visible
        }
        throw IosBroadcastError.network
    }

    private func shows(_ path: String, _ query: [String: String]) async throws -> [[String: String]] {
        let json = try await request(path, query) as? [String: Any]
        let rows = json?["results"] as? [[String: Any]] ?? []
        return rows.prefix(50).compactMap { row in
            guard let feed = Self.web(row["feedUrl"] as? String),
                  let id = row["collectionId"] as? NSNumber,
                  let title = row["collectionName"] as? String, !title.isEmpty else { return nil }
            let image = Self.web(row["artworkUrl600"] as? String) ?? Self.web(row["artworkUrl100"] as? String)
            return ["id": id.stringValue, "title": title, "author": row["artistName"] as? String ?? "",
                    "feedUrl": feed.absoluteString, "artwork": image?.absoluteString ?? "",
                    "genre": row["primaryGenreName"] as? String ?? ""]
        }
    }

    func podcasts(_ args: [String: Any], top: Bool) async throws -> [[String: String]] {
        let country = (args["country"] as? String ?? "").lowercased()
        let cc = country.range(of: "^[a-z]{2}$", options: .regularExpression) == nil ? "us" : country
        if !top {
            let term = (args["term"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard term.count >= 2 else { return [] }
            return try await shows("/search", ["media": "podcast", "entity": "podcast", "limit": "30",
                                                "country": cc, "term": String(term.prefix(80))])
        }
        let genre = args["genre"] as? String ?? ""
        let category = genre.range(of: "^[0-9]{4,5}$", options: .regularExpression) == nil ? "" : "genre=\(genre)/"
        let result = try await request("/\(cc)/rss/toppodcasts/limit=30/\(category)json") as? [String: Any]
        let feed = result?["feed"] as? [String: Any]
        let entries = feed?["entry"] as? [[String: Any]] ?? []
        let ids = entries.prefix(30).compactMap { row -> String? in
            let id = row["id"] as? [String: Any]
            return (id?["attributes"] as? [String: Any])?["im:id"] as? String
        }
        guard !ids.isEmpty else { return [] }
        let lookup = try await shows("/lookup", ["country": cc, "id": ids.joined(separator: ",")])
        return ids.compactMap { key in lookup.first { $0["id"] == key } }
    }

    func resolve(_ input: String) async throws -> URL {
        let url = try Self.normalize(input)
        guard ["podcasts.apple.com", "itunes.apple.com"].contains(url.host?.lowercased() ?? "") else { return url }
        let pathID = url.pathComponents.last(where: { $0.hasPrefix("id") }).map { String($0.dropFirst(2)) }
        let queryID = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "id" }?.value
        guard let id = pathID ?? queryID, id.range(of: "^[0-9]{3,20}$", options: .regularExpression) != nil else {
            throw IosBroadcastError.invalid
        }
        let rows = try await shows("/lookup", ["id": id])
        guard let rss = Self.web(rows.first?["feedUrl"]) else { throw IosBroadcastError.noFeed }
        return rss
    }

    func load(_ url: URL, id: String) async throws -> IosPodcastFeed.Parsed {
        let data = try await read(url, IosPodcastFeed.byteLimit)
        return try IosPodcastFeed.parse(data, source: url, id: id)
    }
}
