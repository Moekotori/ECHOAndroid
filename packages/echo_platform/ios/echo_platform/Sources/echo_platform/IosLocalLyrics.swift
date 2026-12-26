import CoreFoundation
import Foundation

enum IosLocalLyrics {
    static let suffixes = [
        "echo-lyrics.json", "lyricsfile.yaml", "lyricsfile.yml", "lyrics.json", "lyrics.xml", "lrcutf8", "webvtt", "lyrics", "awlrc",
        "eslrc", "lrcv2", "ttml2", "json3", "lyric", "elrc", "lrcx", "ttml", "dfxp",
        "sami", "json", "lrc8", "lrc1", "lrc2", "lrcn", "mpl2", "srv1", "srv2",
        "srv3", "tlrc", "rlrc", "lrc", "spl", "trc", "snc", "yrc", "qrc",
        "krc", "xml", "srt", "vtt", "ass", "ssa", "sbv", "smi", "itt",
        "lys", "lyl", "lqe", "ksc", "bcc", "ytt", "lyr", "txt",
    ]
    static let extensions = Set(suffixes.compactMap { $0.split(separator: ".").last.map(String.init) })
    private static let maxBundle = 6 * 1024 * 1024
    private static let maxBytes = 2 * 1024 * 1024

    static func file(for trackID: String, in directory: URL, selected: Bool = false) -> URL {
        directory.appendingPathComponent(trackID + (selected ? ".selected-lyrics.lrc" : ".lyrics.lrc"))
    }

    /// Only read the security-scoped URLs handed to us by the picker.
    static func sourceText(_ source: URL) -> String? {
        let scoped = source.startAccessingSecurityScopedResource()
        defer { if scoped { source.stopAccessingSecurityScopedResource() } }
        var coordinationError: NSError?
        var result: String?
        NSFileCoordinator().coordinate(readingItemAt: source, options: [], error: &coordinationError) { readable in
            if let bytes = read(readable), let text = decode(bytes),
               !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, text.utf8.count <= maxBytes {
                result = text
            }
        }
        return result
    }

    // Keep the legacy path so selection, clearing and restore work on old installations.
    // A single binary plist avoids separating filenames and payloads on interrupted writes.
    @discardableResult
    static func store(_ rows: [[String: String]], for trackID: String, in directory: URL,
                      selected: Bool = false) -> Bool {
        guard !rows.isEmpty else { return false }
        do {
            let data = try PropertyListEncoder().encode(rows)
            guard data.count <= maxBundle else { return false }
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try data.write(to: file(for: trackID, in: directory, selected: selected), options: .atomic)
            return true
        } catch { return false }
    }

    static func save(_ source: URL, for trackID: String, in directory: URL,
                     selected: Bool = false, whole: Bool = false) -> Bool {
        guard accepts(source), let text = sourceText(source) else { return false }
        return store([["name": source.lastPathComponent, "text": text, "role": "primary",
                       "whole": whole ? "1" : "0"]], for: trackID, in: directory, selected: selected)
    }

    static func documents(for trackID: String, in directory: URL, selected: Bool = false) -> [[String: String]] {
        guard let bytes = read(file(for: trackID, in: directory, selected: selected), limit: maxBundle) else { return [] }
        if bytes.starts(with: Data("bplist00".utf8)) {
            return (try? PropertyListDecoder().decode([[String: String]].self, from: bytes)) ?? []
        }
        guard let text = String(data: bytes, encoding: .utf8) else { return [] }
        return [["name": "lyrics.lrc", "role": "primary", "text": text]]
    }

    static func text(for trackID: String, in directory: URL, selected: Bool = false) -> String? {
        documents(for: trackID, in: directory, selected: selected).first?["text"]
    }

    static func accepts(_ source: URL) -> Bool {
        let name = source.lastPathComponent.lowercased()
        return suffixes.contains { name.hasSuffix("." + $0) }
    }

    struct Sidecars {
        struct Item {
            let url: URL
            let stem: String
            let suffix: String
        }
        private let byFolder: [String: [Item]]
        private static func key(_ text: String) -> String {
            text.precomposedStringWithCanonicalMapping.lowercased()
        }
        init(_ urls: [URL]) {
            let items: [Item] = urls.compactMap { url in
                let name = Self.key(url.lastPathComponent)
                guard let suffix = IosLocalLyrics.suffixes.first(where: { name.hasSuffix("." + $0) }) else { return nil }
                return Item(url: url, stem: String(name.dropLast(suffix.count + 1)), suffix: suffix)
            }
            byFolder = Dictionary(grouping: items) { Self.key($0.url.deletingLastPathComponent().standardizedFileURL.path) }
        }
        private func role(_ item: Item, stem: String) -> (String, String)? {
            if item.stem == stem {
                return (item.suffix == "tlrc" ? "translation" : item.suffix == "rlrc" ? "romanization" : "primary", "")
            }
            guard item.stem.hasPrefix(stem + ".") else { return nil }
            let flag = String(item.stem.dropFirst(stem.count + 1)).replacingOccurrences(of: "_", with: "-")
            if ["t","trans","translate","translation","译文","翻译"].contains(flag) { return ("translation", "") }
            if ["r","roma","romaji","romanization","rom","拼音","注音"].contains(flag) { return ("romanization", "") }
            if flag.range(of: #"^[a-z]{2,3}(-[a-z0-9]{2,8})*$"#, options: .regularExpression) != nil {
                return ("translation", flag)
            }
            return nil
        }

        func attach(to track: IosMusicTrack, source: URL, in directory: URL, embedded: String?) {
            let folder = source.deletingLastPathComponent()
            let album = Self.key(source.deletingPathExtension().lastPathComponent)
            let title = Self.key(track.title)
            var names = [(album, track.cueStartUs != nil)]
            if track.cueStartUs != nil, title != album {
                names.insert((title, false), at: 0)
                if let no = track.cueNumber { names.insert((String(format: "%02d - ", no) + title, false), at: 0) }
            }
            var result = [[String: String]]()
            var used = Set<URL>()
            var size = 0
            for (stem, whole) in names {
                for url in [folder, folder.appendingPathComponent("lyrics", isDirectory: true)] {
                    for item in byFolder[Self.key(url.standardizedFileURL.path)] ?? [] {
                        guard result.count < 16, let (role, lang) = role(item, stem: stem),
                              used.insert(item.url).inserted, let text = IosLocalLyrics.sourceText(item.url),
                              size + text.utf8.count < IosLocalLyrics.maxBundle - 16384 else { continue }
                        size += text.utf8.count
                        result.append(["name": item.url.lastPathComponent, "text": text, "role": role,
                                       "language": lang, "whole": whole ? "1" : "0"])
                    }
                }
            }
            if let text = embedded, !text.isEmpty, text.utf8.count <= IosLocalLyrics.maxBytes, size + text.utf8.count < IosLocalLyrics.maxBundle - 16384 {
                result.append(["name": "embedded.lrc", "text": text, "role": "embedded", "whole": "1"])
            }
            IosLocalLyrics.store(result, for: track.id, in: directory)
        }
    }

    private static func read(_ url: URL, limit: Int = maxBytes) -> Data? {
        guard let stream = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? stream.close() }
        var data = Data()
        do {
            while let chunk = try stream.read(upToCount: min(8192, limit + 1 - data.count)), !chunk.isEmpty {
                data.append(chunk)
                if data.count > limit { return nil }
            }
            return data
        } catch {
            return nil
        }
    }

    private static func decode(_ data: Data) -> String? {
        if data.starts(with: [0xff, 0xfe, 0, 0]) || data.starts(with: [0, 0, 0xfe, 0xff]) {
            return String(data: data, encoding: .utf32)
        }
        if data.starts(with: [0xff, 0xfe]) || data.starts(with: [0xfe, 0xff]) {
            return String(data: data, encoding: .utf16)
        }
        if let utf8 = String(data: data, encoding: .utf8), !utf8.contains("\0") {
            return utf8
        }
        if data.contains(0) { return nil }
        let encoding = CFStringConvertIANACharSetNameToEncoding("GB18030" as CFString)
        if encoding != kCFStringEncodingInvalidId,
           let chinese = String(data: data, encoding: .init(rawValue: CFStringConvertEncodingToNSStringEncoding(encoding))) {
            return chinese
        }
        return String(data: data, encoding: .shiftJIS)
    }
}
