import Flutter
import Foundation

/// Publishes complete Echo Link downloads into the same catalog as the iOS document picker.
final class IosSongStorage {
    private struct OpenFile {
        let file: FileHandle
        let url: URL
        let name: String
        let size: Int64
        let incoming: Bool
        var written: Int64 = 0
    }

    private let directory: URL
    private let track: (String) -> IosMusicTrack?
    private let publish: (IosMusicTrack) -> Void
    private let io = DispatchQueue(label: "app.echo.platform.ios.song-files")
    private var files: [String: OpenFile] = [:]
    private let chunkSize = 128 * 1024

    init(directory: URL, track: @escaping (String) -> IosMusicTrack?, publish: @escaping (IosMusicTrack) -> Void) {
        self.directory = directory
        self.track = track
        self.publish = publish
        io.async {
            let storage = FileManager.default
            let items = (try? storage.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
            for item in items where item.lastPathComponent.hasPrefix("transfer-") && item.pathExtension == "part" {
                try? storage.removeItem(at: item)
            }
        }
    }

    func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
        let args = call.arguments as? [String: Any] ?? [:]
        let song = (args["trackId"] as? String).flatMap(track)
        io.async {
            do {
                let value = try self.run(call.method, args: args, track: song)
                DispatchQueue.main.async {
                    if let arrival = value as? Arrival {
                        self.publish(arrival.track)
                        result(arrival.wire)
                    } else { result(value) }
                }
            } catch {
                DispatchQueue.main.async {
                    result(FlutterError(code: "iosSongFile", message: "The song file operation failed", details: nil))
                }
            }
        }
    }

    private struct Arrival {
        let track: IosMusicTrack
        let wire: [String: Any]
    }

    private func run(_ method: String, args: [String: Any], track: IosMusicTrack?) throws -> Any? {
        let storage = FileManager.default
        let key = args["id"] as? String ?? ""
        switch method {
        case "openTrack":
            guard let track, files.count < 8 else { throw FileError.invalid }
            let url = directory.appendingPathComponent(track.file)
            let attributes = try storage.attributesOfItem(atPath: url.path)
            let size = (attributes[.size] as? NSNumber)?.int64Value ?? 0
            guard size > 0 else { throw FileError.invalid }
            let id = UUID().uuidString
            let name = nameFor(track.title, suffix: url.pathExtension)
            files[id] = OpenFile(file: try FileHandle(forReadingFrom: url), url: url,
                                 name: name, size: size, incoming: false)
            return ["id": id, "name": name, "size": size]
        case "begin":
            let name = args["name"] as? String ?? ""
            let size = (args["size"] as? NSNumber)?.int64Value ?? 0
            guard files.count < 8, (1...240).contains(name.count), !name.contains("/"), !name.contains("\\"),
                  let suffix = name.split(separator: ".").last, name.contains("."), validExtension(String(suffix)),
                  size > 0, size <= 64 * 1024 * 1024 * 1024 else { throw FileError.invalid }
            try storage.createDirectory(at: directory, withIntermediateDirectories: true)
            let id = UUID().uuidString
            let url = directory.appendingPathComponent("transfer-" + id + ".part")
            guard storage.createFile(atPath: url.path, contents: nil) else { throw FileError.invalid }
            do {
                files[id] = OpenFile(file: try FileHandle(forWritingTo: url), url: url,
                                     name: name, size: size, incoming: true)
            } catch {
                try? storage.removeItem(at: url)
                throw error
            }
            return id
        case "read":
            guard let row = files[key], !row.incoming else { throw FileError.invalid }
            return FlutterStandardTypedData(bytes: try row.file.read(upToCount: chunkSize) ?? Data())
        case "write":
            guard var row = files[key], row.incoming,
                  let chunk = (args["bytes"] as? FlutterStandardTypedData)?.data,
                  chunk.count > 0, chunk.count <= chunkSize,
                  row.written + Int64(chunk.count) <= row.size else { throw FileError.invalid }
            try row.file.write(contentsOf: chunk)
            row.written += Int64(chunk.count)
            files[key] = row
            return nil
        case "commit":
            guard let row = files[key], row.incoming, row.written == row.size else { throw FileError.invalid }
            try row.file.synchronize()
            try row.file.close()
            let extensionName = (row.name as NSString).pathExtension.lowercased()
            let file = key + "." + extensionName
            let url = directory.appendingPathComponent(file)
            try storage.moveItem(at: row.url, to: url)
            files.removeValue(forKey: key)
            let title = (row.name as NSString).deletingPathExtension
            var received = IosMusicCatalog.imported(id: key, file: file, title: title, at: url)
            received.originalName = row.name
            return Arrival(track: received,
                           wire: ["name": row.name, "size": row.size, "handle": key])
        case "close":
            if let row = files.removeValue(forKey: key) {
                try? row.file.close()
                if row.incoming { try? storage.removeItem(at: row.url) }
            }
            return nil
        default: return FlutterMethodNotImplemented
        }
    }

    private func validExtension(_ text: String) -> Bool {
        text.range(of: #"^[A-Za-z0-9]{1,12}$"#, options: .regularExpression) != nil
    }

    private func nameFor(_ title: String, suffix: String) -> String {
        let excluded = CharacterSet.controlCharacters.union(CharacterSet(charactersIn: "/\\:*?\"<>|"))
        let safe = title.components(separatedBy: excluded).joined(separator: "_").trimmingCharacters(in: .whitespacesAndNewlines)
        return String((safe.isEmpty ? "Audio" : safe).prefix(110)) + "." + (validExtension(suffix) ? suffix : "audio")
    }

    private enum FileError: Error { case invalid }
}
