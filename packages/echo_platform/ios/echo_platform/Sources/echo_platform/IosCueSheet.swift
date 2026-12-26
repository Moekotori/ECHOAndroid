import Foundation

// Parsing never opens FILE paths. A reference can only match an explicitly
// selected audio URL (or the file containing an embedded CUESHEET).
struct IosCueSheet {
    struct Track {
        var file: String
        let number: Int
        var title = ""
        var artist = ""
        var album = ""
        var albumArtist = ""
        var genre = ""
        var year = ""
        var start: Int64 = -1
        var end: Int64 = 0
        var before: Int32 = 0
        var after: Int32 = 0
        var raw: Int32 = 0
        var pre = false
        var startUs: Int64 { start * 1_000_000 / 75 }
        var endUs: Int64 { end * 1_000_000 / 75 }
    }
    var tracks = [Track]()

    private static func frames(_ stamp: String) -> Int64? {
        let parts = stamp.split(separator: ":", omittingEmptySubsequences: false)
        guard let lead = parts.first.flatMap({ Int64($0) }), lead >= 0 else { return nil }
        if parts.count == 1 { return lead <= 604800 * 75 ? lead : nil }
        guard parts.count == 3, lead < 10080, let seconds = Int64(parts[1]), (0..<60).contains(seconds),
              let frame = Int64(parts[2]), (0..<75).contains(frame) else { return nil }
        return (lead * 60 + seconds) * 75 + frame
    }

    init?(_ text: String) {
        var file = "", album = "", artist = "", year = "", genre = ""
        var raw: Int32 = 0
        var current: Int?
        var data = false
        var numbers = Set<Int>()
        var previous = [String: Int]()
        func clean(_ value: String) -> String {
            if let quote = value.first, value.count >= 2, value.last == quote, quote == "\"" || quote == "'" {
                return String(value.dropFirst().dropLast()).replacingOccurrences(of: "\\\"", with: "\"")
            }
            return value
        }
        for line in text.split(whereSeparator: { $0.isNewline }) {
            let field = line.trimmingCharacters(in: .whitespaces.union(CharacterSet(charactersIn: "\u{feff}")))
            let pair = field.split(maxSplits: 1, whereSeparator: { $0.isWhitespace })
            guard pair.count == 2 else { continue }
            var key = pair[0].uppercased()
            var value = pair[1].trimmingCharacters(in: .whitespaces)
            if key == "REM" {
                let fields = value.split(maxSplits: 1, whereSeparator: { $0.isWhitespace })
                guard fields.count == 2 else { continue }
                key = "REM " + fields[0].uppercased()
                value = fields[1].trimmingCharacters(in: .whitespaces)
            }
            switch key {
            case "FILE":
                guard let cut = value.lastIndex(where: { $0.isWhitespace }) else { return nil }
                file = clean(value[..<cut].trimmingCharacters(in: .whitespaces)).replacingOccurrences(of: "\\", with: "/")
                guard !file.isEmpty else { return nil }
                let kind = value[cut...].trimmingCharacters(in: .whitespaces).uppercased()
                raw = kind == "BINARY" ? 1 : kind == "MOTOROLA" ? 2 : 0
                if let i = current, tracks[i].start < 0 {
                    tracks[i].file = file
                    tracks[i].raw = raw
                } else { current = nil }
            case "TRACK":
                let fields = value.split(whereSeparator: { $0.isWhitespace })
                guard fields.count == 2, let number = Int(fields[0]), (1...99).contains(number),
                      numbers.insert(number).inserted else { return nil }
                data = fields[1].uppercased() != "AUDIO"
                current = nil
                if !data {
                    current = tracks.count
                    tracks.append(Track(file: file, number: number, artist: artist, album: album, albumArtist: artist,
                                        genre: genre, year: year, raw: raw))
                }
            case "INDEX":
                let fields = value.split(whereSeparator: { $0.isWhitespace })
                guard fields.count == 2, let index = Int(fields[0]), let time = Self.frames(String(fields[1])) else { return nil }
                if data {
                    if let p = previous.removeValue(forKey: file), time > tracks[p].start { tracks[p].end = time }
                } else if index == 1 {
                    guard let i = current, tracks[i].start < 0 else { return nil }
                    if let p = previous[file] {
                        guard time > tracks[p].start else { return nil }
                        tracks[p].end = time
                    }
                    tracks[i].start = time
                    previous[file] = i
                }
            case "PREGAP", "POSTGAP":
                guard let i = current, let time = Self.frames(value), time <= 270000 else { return nil }
                if key == "PREGAP" { tracks[i].before = Int32(time) } else { tracks[i].after = Int32(time) }
            case "FLAGS":
                if let i = current { tracks[i].pre = value.uppercased().split(whereSeparator: { $0.isWhitespace }).contains("PRE") }
            case "TITLE":
                if let i = current { tracks[i].title = clean(value) } else if !data { album = clean(value) }
            case "PERFORMER":
                if let i = current { tracks[i].artist = clean(value) } else if !data { artist = clean(value) }
            case "REM DATE":
                if let i = current { tracks[i].year = clean(value) } else if !data { year = clean(value) }
            case "REM GENRE":
                if let i = current { tracks[i].genre = clean(value) } else if !data { genre = clean(value) }
            default: continue
            }
        }
        guard !tracks.isEmpty, tracks.allSatisfy({ $0.start >= 0 }) else { return nil }
    }

    func match(_ sheet: URL, files: [URL]) -> [URL: [Track]] {
        func key(_ url: URL) -> String { url.standardizedFileURL.path.precomposedStringWithCanonicalMapping.lowercased() }
        var result = [URL: [Track]]()
        let folder = sheet.deletingLastPathComponent()
        for (reference, list) in Dictionary(grouping: tracks, by: { $0.file }) {
            let target = reference.isEmpty ? sheet.deletingPathExtension() : folder.appendingPathComponent(reference)
            let exact = files.filter { key($0) == key(target) }
            let siblings = files.filter { key($0.deletingPathExtension()) == key(target.deletingPathExtension()) }
            let choices = exact.isEmpty ? siblings : exact
            if choices.count == 1 { result[choices[0]] = list }
        }
        return result
    }

    /// Skip binary artwork in place, even when the tag is larger than the lyric budget.
    static func apeTags(_ url: URL) -> [String: String] {
        guard let file = try? FileHandle(forReadingFrom: url) else { return [:] }
        defer { try? file.close() }
        func read(_ pos: UInt64, _ count: Int) throws -> Data {
            try file.seek(toOffset: pos)
            return try file.read(upToCount: count) ?? Data()
        }
        func uint(_ bytes: Data, _ offset: Int) -> UInt64 {
            bytes[offset..<(offset + 4)].reversed().reduce(UInt64(0)) { ($0 << 8) | UInt64($1) }
        }
        var result = [String: String]()
        do {
            var end = try file.seekToEnd()
            if end >= 160, try read(end - 128, 3) == Data("TAG".utf8) { end -= 128 }
            guard end >= 32 else { return [:] }
            let footer = try read(end - 32, 32)
            guard footer.count == 32, footer.starts(with: Data("APETAGEX".utf8)) else { return [:] }
            let size = uint(footer, 12), count = uint(footer, 16)
            guard (32...end).contains(size), count <= 4096 else { return [:] }
            var position = end - size
            for _ in 0..<count {
                guard position + 9 <= end - 32 else { return [:] }
                let item = try read(position, Int(min(264, end - 32 - position)))
                guard item.count >= 9, let split = item.dropFirst(8).firstIndex(of: 0),
                      let key = String(data: item[8..<split], encoding: .ascii)?.uppercased() else { return [:] }
                let length = uint(item, 0)
                position += UInt64(split + 1)
                guard position + length <= end - 32 else { return [:] }
                if uint(item, 4) & 6 == 0, length <= 2 * 1024 * 1024, result[key] == nil,
                   ["CUESHEET", "LYRICS", "UNSYNCEDLYRICS", "TITLE", "ALBUM", "ARTIST", "GENRE"].contains(key) {
                    result[key] = String(data: try read(position, Int(length)), encoding: .utf8)?
                        .trimmingCharacters(in: CharacterSet(charactersIn: "\0"))
                }
                position += length
            }
        } catch { return [:] }
        return result
    }
}
