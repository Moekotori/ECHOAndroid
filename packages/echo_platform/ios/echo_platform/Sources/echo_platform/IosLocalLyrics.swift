import CoreFoundation
import Foundation

enum IosLocalLyrics {
    static let extensions: Set<String> = ["lrc", "elrc"]
    private static let maxBytes = 2 * 1024 * 1024

    static func file(for trackID: String, in directory: URL, selected: Bool = false) -> URL {
        directory.appendingPathComponent(trackID + (selected ? ".selected-lyrics.lrc" : ".lyrics.lrc"))
    }

    /// Copy only a URL explicitly selected in Files. Store UTF-8 alongside the imported audio.
    static func save(_ source: URL, for trackID: String, in directory: URL, selected: Bool = false) -> Bool {
        guard extensions.contains(source.pathExtension.lowercased()) else { return false }
        let scoped = source.startAccessingSecurityScopedResource()
        defer { if scoped { source.stopAccessingSecurityScopedResource() } }
        var coordinationError: NSError?
        var saved = false
        NSFileCoordinator().coordinate(readingItemAt: source, options: [], error: &coordinationError) { readable in
            guard let bytes = read(readable), let text = decode(bytes),
                  !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  text.utf8.count <= maxBytes else { return }
            do {
                try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
                try Data(text.utf8).write(to: file(for: trackID, in: directory, selected: selected), options: .atomic)
                saved = true
            } catch {}
        }
        return saved
    }

    static func text(for trackID: String, in directory: URL, selected: Bool = false) -> String? {
        guard let bytes = read(file(for: trackID, in: directory, selected: selected)) else { return nil }
        return String(data: bytes, encoding: .utf8)
    }

    private static func read(_ url: URL) -> Data? {
        guard let stream = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? stream.close() }
        var data = Data()
        do {
            while let chunk = try stream.read(upToCount: min(8192, maxBytes + 1 - data.count)), !chunk.isEmpty {
                data.append(chunk)
                if data.count > maxBytes { return nil }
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
