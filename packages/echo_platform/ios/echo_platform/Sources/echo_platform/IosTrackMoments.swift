import Foundation

struct IosLoopRange: Equatable {
    let startMs: Int
    let endMs: Int

    init?(start: Int, end: Int, duration: Int) {
        guard start >= 0, end <= duration, end > start, end - start >= 500 else { return nil }
        startMs = start
        endMs = end
    }

    func contains(_ ms: Int) -> Bool { ms >= startMs && ms < endMs }
    var wire: [String: Int] { ["startMs": startMs, "endMs": endMs] }
}

/// Bookmarks and clips use the stable catalog ID, including after relinking.
/// Load lazily, and commit edits atomically before exposing them to the UI.
final class IosTrackMoments {
    struct Moment: Codable {
        let id: String
        let trackID: String
        var label: String
        let position: Int
        let end: Int?

        var wire: [String: Any] {
            var row: [String: Any] = ["id": id, "trackId": trackID, "label": label,
                                     "positionMs": position, "startMs": position]
            row["endMs"] = end
            return row
        }
    }

    enum Failure: Error { case changed, invalid }
    private let file: URL
    private var cached: [Moment]?

    init(file: URL) { self.file = file }

    private func read() throws -> [Moment] {
        if let cached { return cached }
        guard FileManager.default.fileExists(atPath: file.path) else { return [] }
        let rows = try JSONDecoder().decode([Moment].self, from: Data(contentsOf: file))
        cached = rows
        return rows
    }

    private func write(_ rows: [Moment]) throws {
        guard rows.count <= 10000 else { throw Failure.invalid }
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(rows).write(to: file, options: .atomic)
        cached = rows
    }

    func moment(_ id: String) throws -> Moment {
        guard let row = try read().first(where: { $0.id == id }) else { throw Failure.changed }
        return row
    }

    func handle(_ method: String, args: [String: Any], duration: Int?) throws -> Any? {
        let id = args["id"] as? String ?? ""
        var rows = try read()
        if method == "deleteTrackClip" {
            guard let index = rows.firstIndex(where: { $0.id == id && $0.end != nil }) else { throw Failure.changed }
            rows.remove(at: index)
            try write(rows)
            return nil
        }
        guard !id.isEmpty, let duration else { throw Failure.invalid }
        let label = (args["label"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        guard label != "", (label?.count ?? 0) <= 100 else { throw Failure.invalid }
        switch method {
        case "trackBookmarks", "trackClips":
            let clips = method == "trackClips"
            let list = rows.filter { $0.trackID == id && ($0.end != nil) == clips }.sorted { $0.position < $1.position }
            if clips { return list.map(\.wire) }
            return list.dropFirst(max(0, args["offset"] as? Int ?? 0)).prefix(41).map(\.wire)
        case "saveTrackClip":
            guard let start = args["startMs"] as? Int, let end = args["endMs"] as? Int, let label,
                  IosLoopRange(start: start, end: end, duration: duration) != nil else { throw Failure.invalid }
            if let index = rows.firstIndex(where: { $0.trackID == id && $0.position == start && $0.end == end }) {
                rows[index].label = label
            } else {
                rows.append(Moment(id: UUID().uuidString, trackID: id, label: label, position: start, end: end))
            }
        case "editTrackBookmark":
            guard let position = args["positionMs"] as? Int, position >= 0 else { throw Failure.invalid }
            let index = rows.firstIndex { $0.trackID == id && $0.position == position && $0.end == nil }
            if let expected = args["bookmarkId"] as? String {
                guard let index, rows[index].id == expected, rows[index].label == args["expectedLabel"] as? String
                else { throw Failure.changed }
                if let label { rows[index].label = label }
                else { rows.remove(at: index) }
            } else {
                guard index == nil else { throw Failure.changed }
                guard let label, position < duration else { throw Failure.invalid }
                rows.append(Moment(id: UUID().uuidString, trackID: id, label: label, position: position, end: nil))
            }
        default: throw Failure.invalid
        }
        try write(rows)
        return nil
    }
}
