import Foundation

struct IosBroadcastAudio {
    let id: String
    let title: String
    let artist: String
    let album: String
    let url: URL
    let artwork: String?
    let durationMs: Int
    let positionMs: Int
    var live: Bool { id.hasPrefix("radio:") }

    init(_ station: IosStation) {
        id = "radio:" + station.id
        title = station.name
        artist = station.genre
        album = ""
        url = station.url
        artwork = station.artwork
        durationMs = 0
        positionMs = 0
    }

    init(_ row: IosEpisode, show: IosPodcast, position: Int) {
        id = row.id
        title = row.title
        artist = show.author.isEmpty ? show.title : show.author
        album = show.title
        url = row.media
        artwork = row.artwork ?? show.artwork
        durationMs = row.durationMs
        positionMs = position
    }
}

/// One writer for subscriptions and resume points. Episode lists live in
/// separate files; a checkpoint rewrites only that show's small progress map.
actor IosBroadcastStore {
    private struct Progress: Codable {
        var position: Int
        var played: Bool
        var date: Date
    }

    private let root: URL
    private let directory: IosBroadcastDirectory
    private var pending: [URL: UUID] = [:]

    init(root: URL, directory: IosBroadcastDirectory) {
        self.root = root
        self.directory = directory
    }

    private func load<T: Decodable>(_ name: String, or fallback: T) throws -> T {
        let path = root.appendingPathComponent(name)
        guard FileManager.default.fileExists(atPath: path.path) else { return fallback }
        return try JSONDecoder().decode(T.self, from: Data(contentsOf: path))
    }

    private func save<T: Encodable>(_ value: T, _ name: String) throws {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try JSONEncoder().encode(value).write(to: root.appendingPathComponent(name), options: .atomic)
    }

    private func shows() throws -> [IosPodcast] {
        try load("subscriptions.json", or: [IosPodcast]()).filter { UUID(uuidString: $0.id) != nil }
    }

    private func episodes(_ show: IosPodcast) throws -> [IosEpisode] {
        try load(show.id + ".json", or: [])
    }

    private func history(_ show: IosPodcast) throws -> [String: Progress] {
        try load(show.id + "-progress.json", or: [:])
    }

    private func stationList(_ method: String, _ args: [String: Any]) throws -> [[String: Any]] {
        var saved = try load("stations.json", or: [IosStation]())
        if method == "deleteStation" { saved.removeAll { $0.id == args["id"] as? String } }
        if method == "addStation" || method == "favoriteStation" {
            var row = try IosStation(args, new: method == "addStation")
            if let index = saved.firstIndex(where: { $0.id == row.id || $0.url == row.url }) {
                if method == "favoriteStation" { saved[index].favorite.toggle() }
            } else {
                guard saved.count < 1000 else { throw IosBroadcastError.limit }
                row.favorite = method == "favoriteStation"
                saved.append(row)
            }
        }
        if method != "stations" { try save(saved, "stations.json") }
        return saved.map(\.wire)
    }

    private func update(url: URL, refreshing id: String?) async throws -> IosPodcast {
        let original = try shows().first { $0.url == url }
        if let id, id != original?.id { throw IosBroadcastError.changed }
        if id == nil, let original { return original }
        let token = UUID()
        pending[url] = token
        defer { if pending[url] == token { pending[url] = nil } }
        let (show, incoming) = try await directory.load(url, id: original?.id ?? UUID().uuidString)
        // An unfollow or a newer refresh that occurred during I/O wins.
        var list = try shows()
        guard pending[url] == token, list.first(where: { $0.url == url })?.id == original?.id else {
            throw IosBroadcastError.changed
        }
        if original == nil && list.count >= 100 { throw IosBroadcastError.limit }
        let old = try episodes(show)
        let previous = Dictionary(old.map { ($0.guid, $0.id) }, uniquingKeysWith: { a, _ in a })
        var rows = incoming
        for i in rows.indices {
            if let known = previous[rows[i].guid] { rows[i].id = known }
        }
        let current = Set(rows.map(\.guid))
        rows += old.lazy.filter { !current.contains($0.guid) }.prefix(max(0, 500 - rows.count))
        try save(rows, show.id + ".json")
        if let i = list.firstIndex(where: { $0.id == show.id }) { list[i] = show }
        else { list.append(show) }
        try save(list, "subscriptions.json")
        let active = Set(rows.map(\.id))
        let progress = try history(show)
        if !progress.isEmpty { try save(progress.filter { active.contains($0.key) }, show.id + "-progress.json") }
        return show
    }

    private func episode(_ id: String) throws -> (IosPodcast, IosEpisode) {
        let parts = id.split(separator: ":")
        guard parts.count == 3, parts[0] == "podcast",
              let show = try shows().first(where: { $0.id == parts[1] }),
              let item = try episodes(show).first(where: { $0.id == id }) else {
            throw IosBroadcastError.changed
        }
        return (show, item)
    }

    func audio(_ id: String, restart: Bool) throws -> IosBroadcastAudio {
        let (show, item) = try episode(id)
        let state = try history(show)[id]
        let start = restart || state?.played == true ? 0 : state?.position ?? 0
        return IosBroadcastAudio(item, show: show, position: start)
    }

    func checkpoint(_ id: String, position: Int, played: Bool) throws {
        let (show, _) = try episode(id)
        var progress = try history(show)
        progress[id] = Progress(position: played ? 0 : max(0, position), played: played, date: Date())
        try save(progress, show.id + "-progress.json")
    }

    private func page(_ show: IosPodcast, args: [String: Any], resume: Bool) throws -> Any? {
        let progress = try history(show)
        let items = try episodes(show)
        func wire(_ row: IosEpisode) -> [String: Any] {
            let state = progress[row.id]
            var map: [String: Any] = ["id": row.id, "title": row.title, "description": row.summary,
                "durationMs": row.durationMs, "publishedMs": row.publishedMs,
                "positionMs": state?.position ?? 0, "played": state?.played ?? false]
            map["artwork"] = row.artwork
            map["website"] = row.website
            return map
        }
        if resume {
            let last = items.filter { (progress[$0.id]?.position ?? 0) > 0 }.max {
                (progress[$0.id]?.date ?? .distantPast) < (progress[$1.id]?.date ?? .distantPast)
            }
            return last.map(wire)
        }
        let query = String((args["query"] as? String ?? "").prefix(200))
        let rows = query.isEmpty ? items : items.filter {
            $0.title.localizedCaseInsensitiveContains(query) || $0.summary.localizedCaseInsensitiveContains(query)
        }
        let offset = min(13, max(0, args["page"] as? Int ?? 0)) * 40
        return ["episodes": rows.dropFirst(offset).prefix(40).map(wire), "hasNext": rows.count > offset + 40]
    }

    func dispatch(_ method: String, args: [String: Any]) async throws -> Any? {
        let id = args["id"] as? String ?? ""
        switch method {
        case "stations", "addStation", "deleteStation", "favoriteStation":
            return try stationList(method, args)
        case "browseRadio", "searchRadio":
            return try await directory.radio(args, browse: method == "browseRadio")
        case "topPodcasts", "searchPodcasts":
            return try await directory.podcasts(args, top: method == "topPodcasts")
        case "feeds":
            return try shows().sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }.map(\.wire)
        case "subscribe":
            let url = try await directory.resolve(args["url"] as? String ?? "")
            return try await update(url: url, refreshing: nil).wire
        case "markPlayed":
            try checkpoint(id, position: 0, played: args["played"] as? Bool == true)
            return nil
        default:
            let list = try shows()
            guard let show = list.first(where: { $0.id == id }) else { throw IosBroadcastError.changed }
            switch method {
            case "refreshFeed": return try await update(url: show.url, refreshing: id).wire
            case "episodes", "continueEpisode":
                return try page(show, args: args, resume: method == "continueEpisode")
            case "unfollow":
                pending[show.url] = nil
                try save(list.filter { $0.id != id }, "subscriptions.json")
                for suffix in [".json", "-progress.json"] {
                    try? FileManager.default.removeItem(at: root.appendingPathComponent(show.id + suffix))
                }
                return nil
            default: throw IosBroadcastError.invalid
            }
        }
    }
}
