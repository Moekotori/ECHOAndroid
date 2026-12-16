import AVFoundation
import Foundation

struct IosReplayGain {
    private(set) var track: Float?
    private(set) var album: Float?

    func gain(mode: String) -> Float? {
        switch mode {
        case "track": return track
        case "album": return album ?? track
        case "auto": return track ?? album
        default: return nil
        }
    }

    mutating func set(_ key: String, _ raw: String) {
        let key = key.uppercased()
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let number = text.lowercased().hasSuffix("db") ? String(text.dropLast(2)) : text
        guard let gain = Float(number.trimmingCharacters(in: .whitespacesAndNewlines)),
              gain.isFinite, (-60...30).contains(gain) else { return }
        if track == nil && key.hasSuffix("REPLAYGAIN_TRACK_GAIN") { track = gain }
        if album == nil && key.hasSuffix("REPLAYGAIN_ALBUM_GAIN") { album = gain }
    }

    static func read(asset: AVAsset, url: URL) async -> IosReplayGain {
        var result = IosReplayGain()
        if url.isFileURL {
            result = await Task.detached(priority: .utility) { IosReplayGainFile.read(url) }.value
        }
        if result.track != nil && result.album != nil { return result }
        let metadata = (try? await asset.load(.metadata)) ?? []
        for item in metadata {
            let name = (item.identifier?.rawValue ?? (item.key as? String) ?? "").removingPercentEncoding ?? ""
            if name.uppercased().contains("REPLAYGAIN_"),
               let value = try? await item.load(.stringValue) {
                result.set(name, value)
            }
        }
        return result
    }
}

private enum IosReplayGainFile {
    private static let maxTag = 64 * 1024 * 1024
    private static let maxMetadata = 1 * 1024 * 1024

    static func read(_ url: URL) -> IosReplayGain {
        guard let file = try? FileHandle(forReadingFrom: url) else { return IosReplayGain() }
        defer { try? file.close() }
        guard let length = try? file.seekToEnd(), let head = bytes(file, 0, 10) else { return IosReplayGain() }
        var result = IosReplayGain()
        var offset: UInt64 = 0
        if head.starts(with: [73, 68, 51]), let size = synchsafe(head, 6), size <= maxTag {
            offset = 10 + UInt64(size)
            if head[3] == 4 && head[5] & 0x10 != 0 { offset += 10 }
            if offset <= length { id3(file, head, size, &result) }
        }
        if bytes(file, offset, 4) == Data("fLaC".utf8) {
            flac(file, offset + 4, length, &result)
        } else if head[4..<8] == Data("ftyp".utf8) {
            var budget = 4096
            mp4(file, 0, length, 0, &budget, &result)
        }
        return result
    }

    private static func bytes(_ file: FileHandle, _ offset: UInt64, _ count: Int) -> Data? {
        do {
            try file.seek(toOffset: offset)
            let data = try file.read(upToCount: count)
            return data?.count == count ? data : nil
        } catch { return nil }
    }

    private static func synchsafe(_ data: Data, _ start: Int) -> Int? {
        let digits = data[start..<start+4]
        guard digits.allSatisfy({ $0 < 128 }) else { return nil }
        return digits.reduce(0) { ($0 << 7) | Int($1) }
    }

    private static func big(_ data: Data, _ start: Int, _ count: Int) -> UInt64 {
        data[start..<start+count].reduce(0) { ($0 << 8) | UInt64($1) }
    }

    private static func little(_ data: Data, _ start: Int) -> Int {
        data[start..<start+4].reversed().reduce(0) { ($0 << 8) | Int($1) }
    }

    private static func id3(_ file: FileHandle, _ head: Data, _ size: Int, _ result: inout IosReplayGain) {
        let version = head[3]
        guard version == 3 || version == 4 else { return }
        var cursor = 10
        let end = cursor + size
        if head[5] & 0x40 != 0, let extended = bytes(file, 10, 4) {
            let skip = version == 4 ? synchsafe(extended, 0) : Int(big(extended, 0, 4)) + 4
            guard let skip, skip >= 4, skip <= size else { return }
            cursor += skip
        }
        for _ in 0..<4096 {
            guard cursor + 10 <= end, let header = bytes(file, UInt64(cursor), 10),
                  header[0] != 0 else { return }
            let frameSize = version == 4 ? synchsafe(header, 4) : Int(big(header, 4, 4))
            cursor += 10
            guard let count = frameSize, count > 0, count <= end - cursor else { return }
            let plain = version == 4 ? header[9] & 0x4D == 0 : header[9] & 0xE0 == 0
            if plain, header.prefix(4) == Data("TXXX".utf8), count <= 4096,
               let raw = bytes(file, UInt64(cursor), count) {
                let unsync = (head[5] & 0x80 != 0) || (version == 4 && header[9] & 2 != 0)
                let frame = unsync ? removeUnsync(raw) : raw
                parseUserText(frame, &result)
            }
            cursor += count
        }
    }

    private static func removeUnsync(_ data: Data) -> Data {
        var output = Data()
        var index = 0
        while index < data.count {
            let byte = data[index]
            output.append(byte)
            index += 1
            if byte == 0xFF && index < data.count && data[index] == 0 { index += 1 }
        }
        return output
    }

    private static func parseUserText(_ frame: Data, _ result: inout IosReplayGain) {
        guard let kind = frame.first else { return }
        if kind == 0 || kind == 3 {
            let encoding: String.Encoding = kind == 0 ? .isoLatin1 : .utf8
            let fields = frame.dropFirst().split(separator: 0, maxSplits: 1)
            if fields.count == 2, let key = String(data: fields[0], encoding: encoding),
               let value = String(data: fields[1].prefix(while: { $0 != 0 }), encoding: encoding) {
                result.set(key, value)
            }
        } else if kind == 1 || kind == 2 {
            let body = Array(frame.dropFirst())
            let littleEndian = kind == 1 && body.starts(with: [0xFF, 0xFE])
            let encoding: String.Encoding = littleEndian ? .utf16LittleEndian : .utf16BigEndian
            func decode(_ part: ArraySlice<UInt8>) -> String? {
                let bom = part.starts(with: [0xFF, 0xFE]) || part.starts(with: [0xFE, 0xFF])
                return String(data: Data(bom ? part.dropFirst(2) : part), encoding: encoding)?
                    .trimmingCharacters(in: CharacterSet(charactersIn: "\0"))
            }
            if let split = stride(from: 0, to: body.count - 1, by: 2)
                .first(where: { body[$0] == 0 && body[$0 + 1] == 0 }),
               let key = decode(body[..<split]), let value = decode(body[(split + 2)...]) {
                result.set(key, value)
            }
        }
    }

    private static func flac(_ file: FileHandle, _ start: UInt64, _ end: UInt64, _ result: inout IosReplayGain) {
        var offset = start
        for _ in 0..<128 {
            guard offset + 4 <= end, offset - start <= UInt64(maxTag),
                  let header = bytes(file, offset, 4) else { return }
            let size = Int(big(header, 1, 3))
            offset += 4
            guard UInt64(size) <= end - offset else { return }
            if header[0] & 0x7F == 4, size >= 8, size <= maxMetadata, let body = bytes(file, offset, size) {
                var cursor = 4 + little(body, 0)
                guard cursor <= body.count - 4 else { return }
                let count = little(body, cursor)
                cursor += 4
                for _ in 0..<min(4096, count) {
                    guard cursor <= body.count - 4 else { return }
                    let size = little(body, cursor)
                    cursor += 4
                    guard size <= body.count - cursor else { return }
                    if size < 256, let text = String(data: body[cursor..<cursor+size], encoding: .utf8) {
                        let fields = text.split(separator: "=", maxSplits: 1)
                        if fields.count == 2 { result.set(String(fields[0]), String(fields[1])) }
                    }
                    cursor += size
                }
            }
            if header[0] & 0x80 != 0 { return }
            offset += UInt64(size)
        }
    }

    private struct Atom {
        let type: String
        let body: UInt64
        let end: UInt64
    }

    private static func atom(_ file: FileHandle, _ start: UInt64, _ end: UInt64) -> Atom? {
        guard start <= end, end - start >= 8, let header = bytes(file, start, 8),
              let type = String(data: header.suffix(4), encoding: .isoLatin1) else { return nil }
        var size = big(header, 0, 4)
        var headerSize: UInt64 = 8
        if size == 1 {
            guard end - start >= 16, let extended = bytes(file, start + 8, 8) else { return nil }
            size = big(extended, 0, 8); headerSize = 16
        } else if size == 0 {
            size = end - start
        }
        guard size >= headerSize, size <= end - start else { return nil }
        return Atom(type: type, body: start + headerSize, end: start + size)
    }

    private static func mp4(_ file: FileHandle, _ start: UInt64, _ end: UInt64, _ depth: Int,
                            _ budget: inout Int, _ result: inout IosReplayGain) {
        guard depth <= 6 else { return }
        var position = start
        while budget > 0, let row = atom(file, position, end) {
            budget -= 1
            switch row.type {
            case "moov", "udta", "ilst":
                mp4(file, row.body, row.end, depth + 1, &budget, &result)
            case "meta" where row.end - row.body >= 4:
                mp4(file, row.body + 4, row.end, depth + 1, &budget, &result)
            case "----":
                var child = row.body
                var fields: [String: String] = [:]
                while budget > 0, let p = atom(file, child, row.end) {
                    budget -= 1
                    let skip: UInt64 = p.type == "data" ? 8 : 4
                    if ["mean", "name", "data"].contains(p.type), p.end - p.body > skip,
                       p.end - p.body <= 512, let text = bytes(file, p.body + skip, Int(p.end - p.body - skip)) {
                        fields[p.type] = String(data: text, encoding: .utf8)
                    }
                    child = p.end
                }
                if fields["mean"] == "com.apple.iTunes", let key = fields["name"], let value = fields["data"] {
                    result.set(key, value)
                }
            default: break
            }
            position = row.end
        }
    }
}
