import AVFoundation
import Foundation
import UniformTypeIdentifiers

struct IosMusicTrack: Codable {
    let id: String
    let title: String
    let file: String
    var artist: String? = nil
    var album: String? = nil
    var albumArtist: String? = nil
    var durationMs: Int? = nil
    var hasArtwork: Bool? = nil
    /// nil：旧索引尚未读取流派；空字符串：文件没有流派。
    var genre: String? = nil
    var cueStartUs: Int64? = nil
    var cueEndUs: Int64? = nil
    var cueBeforeMs: Int? = nil
    var cueNumber: Int? = nil
    var originalName: String?
    var sizeBytes: Int?
    var codec: String?
    var sampleRateHz: Int?
    var bitsPerChannel: Int?
    var channelCount: Int?
    var trackNumber: Int?
    var discNumber: Int?
    var year: Int?
    var composer: String?

    var sourceMimeType: String? {
        switch codec {
        case "ALAC": return "audio/alac"
        case "AAC": return "audio/aac"
        case "FLAC": return "audio/flac"
        case "MP3": return "audio/mpeg"
        case "PCM": return "audio/raw"
        default: return nil
        }
    }

    var wire: [String: Any] {
        var row: [String: Any] = ["id": id, "title": title, "artist": artist ?? "", "album": album ?? "",
         "albumArtist": albumArtist ?? "", "genre": genre ?? "", "durationMs": durationMs ?? 0,
         "hasArtwork": hasArtwork ?? false, "isCue": cueStartUs != nil]
        row["sizeBytes"] = sizeBytes
        row["codec"] = codec
        row["sampleRateHz"] = sampleRateHz
        row["bitsPerChannel"] = bitsPerChannel
        row["channelCount"] = channelCount
        row["trackNumber"] = trackNumber ?? cueNumber
        row["discNumber"] = discNumber
        row["year"] = year
        row["composer"] = composer
        return row
    }
}

final class IosMusicCatalog {
    struct Playlist: Codable {
        let id: String
        var name: String
        var trackIds: [String]
        var syncKey: String? = nil
    }

    private let defaults = UserDefaults.standard
    private(set) var tracks: [IosMusicTrack]
    private var trackOffsets: [String: Int] = [:]
    private var favorites: Set<String>
    private var playlists: [Playlist]
    private var recent: [String]

    init() {
        func read<T: Decodable>(_ type: T.Type, _ key: String, _ fallback: T) -> T {
            guard let data = UserDefaults.standard.data(forKey: key) else { return fallback }
            return (try? JSONDecoder().decode(type, from: data)) ?? fallback
        }
        let storedTracks = read([IosMusicTrack].self, "echo.audioFiles.index", [])
        tracks = storedTracks
        favorites = read(Set<String>.self, "echo.audioFiles.favorites", [])
        playlists = read([Playlist].self, "echo.audioFiles.playlists", [])
        recent = read([String].self, "echo.audioFiles.recent", [])
        for (index, track) in storedTracks.enumerated() where trackOffsets[track.id] == nil {
            trackOffsets[track.id] = index
        }
    }

    let directory = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("EchoAudio", isDirectory: true)

    func track(_ id: String) -> IosMusicTrack? { trackOffsets[id].map { tracks[$0] } }

    func append(_ items: [IosMusicTrack]) {
        guard !items.isEmpty else { return }
        let start = tracks.count
        for (offset, track) in items.enumerated() where trackOffsets[track.id] == nil {
            trackOffsets[track.id] = start + offset
        }
        tracks.append(contentsOf: items)
        write(tracks, "echo.audioFiles.index")
    }

    func isAvailable(_ track: IosMusicTrack) -> Bool {
        FileManager.default.fileExists(atPath: directory.appendingPathComponent(track.file).path)
    }

    func availableFiles() -> Set<String> {
        Set((try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? [])
    }

    func relink(_ track: IosMusicTrack) -> Bool {
        guard let index = trackOffsets[track.id],
              !isAvailable(tracks[index]) else { return false }
        tracks[index] = track
        write(tracks, "echo.audioFiles.index")
        return true
    }

    func updateTags(_ updates: [IosMusicTrack]) -> Bool {
        var changed = false
        for row in updates {
            // A missing file can have been relinked under the same track ID
            // while the background reader was running.
            guard let index = trackOffsets[row.id], tracks[index].file == row.file else { continue }
            tracks[index] = row
            changed = true
        }
        if changed { write(tracks, "echo.audioFiles.index") }
        return changed
    }

    func isFavorite(_ id: String) -> Bool { favorites.contains(id) }
    var favoriteIds: [String] { Array(favorites) }
    var playlistRows: [[String: Any]] {
        playlists.map { ["id": $0.id, "name": $0.name, "trackIds": $0.trackIds,
                         "syncKey": $0.syncKey ?? "ios:\($0.id)"] }
    }

    func favorite(_ id: String, value: Bool) {
        guard track(id) != nil else { return }
        if value { favorites.insert(id) } else { favorites.remove(id) }
        write(favorites, "echo.audioFiles.favorites")
    }

    func replaceFavorites(_ ids: [String], expected: [String]) -> Bool {
        guard ids.count <= 10_000, Set(expected) == favorites,
              ids.allSatisfy({ trackOffsets[$0] != nil || favorites.contains($0) }) else { return false }
        favorites = Set(ids)
        write(favorites, "echo.audioFiles.favorites")
        return true
    }

    func addPlaylist(_ input: String) -> String? {
        let name = String(input.trimmingCharacters(in: .whitespacesAndNewlines).prefix(100))
        guard !name.isEmpty else { return nil }
        let id = UUID().uuidString
        playlists.append(Playlist(id: id, name: name, trackIds: []))
        write(playlists, "echo.audioFiles.playlists")
        return id
    }

    func editPlaylist(_ id: String, trackId: String, add: Bool, position: Int? = nil) -> Bool {
        guard let index = playlists.firstIndex(where: { $0.id == id }), track(trackId) != nil else { return false }
        if add {
            if playlists[index].trackIds.contains(trackId) { return true }
            guard playlists[index].trackIds.count < 10_000 else { return false }
            playlists[index].trackIds.append(trackId)
        } else if let position {
            guard playlists[index].trackIds.indices.contains(position),
                  playlists[index].trackIds[position] == trackId else { return false }
            playlists[index].trackIds.remove(at: position)
        } else {
            playlists[index].trackIds.removeAll { $0 == trackId }
        }
        write(playlists, "echo.audioFiles.playlists")
        return true
    }

    func replacePlaylist(_ id: String?, name: String?, trackIds: [String], expectedIds: [String]?,
                         expectedName: String? = nil, syncKey: String? = nil) -> String? {
        guard trackIds.count <= 10_000 else { return nil }
        let trimmed = name.map { String($0.trimmingCharacters(in: .whitespacesAndNewlines).prefix(100)) }
        guard trimmed != "", trackIds.allSatisfy({ trackOffsets[$0] != nil }) else { return nil }
        let result: String
        if let id {
            guard let index = playlists.firstIndex(where: { $0.id == id }),
                  expectedIds == nil || playlists[index].trackIds == expectedIds,
                  expectedName == nil || playlists[index].name == expectedName else { return nil }
            if let trimmed { playlists[index].name = trimmed }
            playlists[index].trackIds = trackIds
            if let syncKey { playlists[index].syncKey = syncKey }
            result = id
        } else {
            guard let trimmed, syncKey == nil || playlists.allSatisfy({ $0.syncKey != syncKey && "ios:\($0.id)" != syncKey }) else { return nil }
            result = UUID().uuidString
            playlists.append(Playlist(id: result, name: trimmed, trackIds: trackIds, syncKey: syncKey))
        }
        write(playlists, "echo.audioFiles.playlists")
        return result
    }

    func deletePlaylist(_ id: String, expectedIds: [String]? = nil, expectedName: String? = nil) -> Bool {
        guard let index = playlists.firstIndex(where: { $0.id == id }),
              expectedIds == nil || playlists[index].trackIds == expectedIds,
              expectedName == nil || playlists[index].name == expectedName else { return false }
        playlists.remove(at: index)
        write(playlists, "echo.audioFiles.playlists")
        return true
    }

    func exportPlaylist(_ id: String) -> (String, String)? {
        guard let playlist = playlists.first(where: { $0.id == id }) else { return nil }
        func singleLine(_ value: String) -> String { value.components(separatedBy: .newlines).joined(separator: " ") }
        let counts = tracks.reduce(into: [String: Int]()) { counts, track in
            if let name = track.originalName { counts[name.lowercased(), default: 0] += 1 }
        }
        let lines = playlist.trackIds.compactMap { id -> String? in
            guard let row = track(id) else { return nil }
            let artist = row.artist.flatMap { $0.isEmpty ? nil : singleLine($0) + " - " } ?? ""
            // Portable names first. For ambiguous names retain the exact
            // private filename so a round trip cannot select another copy.
            var file = row.file
            if let name = row.originalName, counts[name.lowercased()] == 1,
               name == (name as NSString).lastPathComponent, !name.contains("\\") {
                file = name
            }
            return "#EXTINF:\((row.durationMs ?? 0) / 1000),\(artist)\(singleLine(row.title))\n./\(singleLine(file))"
        }
        return (playlist.name, (["#EXTM3U"] + lines).joined(separator: "\n") + "\n")
    }

    func played(_ id: String) -> [String]? {
        guard recent.first != id, trackOffsets[id] != nil else { return nil }
        recent.removeAll { $0 == id }
        recent.insert(id, at: 0)
        recent = Array(recent.prefix(100))
        write(recent, "echo.audioFiles.recent")
        return recent
    }

    func state(forPublication: Bool = false) -> [String: Any] {
        let directory = self.directory
        let files: Set<String> = forPublication ? [] : availableFiles()
        return [
            "tracks": tracks.map { track -> [String: Any] in
                var row = track.wire
                if forPublication {
                    row["filePath"] = directory.appendingPathComponent(track.file).path
                    return row
                }
                row["fileName"] = track.file
                row["originalName"] = track.originalName
                row["available"] = files.contains(track.file)
                row["hasSelectedLyrics"] = files.contains(
                    IosLocalLyrics.file(for: track.id, in: directory, selected: true).lastPathComponent
                )
                return row
            },
            "favorites": favoriteIds,
            "recent": recent,
            "playlists": playlistRows,
        ]
    }

    private func write<T: Encodable>(_ value: T, _ key: String) {
        if let data = try? JSONEncoder().encode(value) { defaults.set(data, forKey: key) }
    }

    static func importAudio(_ urls: [URL], into directory: URL) -> [IosMusicTrack] {
        IosCueFiles.importAudio(urls, into: directory)
    }

    static func copyAudio(_ url: URL, into directory: URL, id: String, title: String? = nil) -> IosMusicTrack? {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let storage = FileManager.default
        let name = UUID().uuidString
        let file = url.pathExtension.isEmpty ? name : name + "." + url.pathExtension
        let target = directory.appendingPathComponent(file)
        var coordinationError: NSError?
        var copied = false
        NSFileCoordinator().coordinate(readingItemAt: url, options: [], error: &coordinationError) { readable in
            do {
                let values = try readable.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
                guard values.isRegularFile == true, values.isSymbolicLink != true else { return }
                try storage.createDirectory(at: directory, withIntermediateDirectories: true)
                try storage.copyItem(at: readable, to: target)
                copied = true
            } catch { try? storage.removeItem(at: target) }
        }
        guard copied else { return nil }
        let asset = AVURLAsset(url: target)
        guard asset.isPlayable, !asset.hasProtectedContent, !asset.tracks(withMediaType: .audio).isEmpty else {
            try? storage.removeItem(at: target)
            return nil
        }
        var row = imported(id: id, file: file, title: title ?? url.deletingPathExtension().lastPathComponent, at: target)
        row.originalName = url.lastPathComponent
        return row
    }

    private static func tag(_ metadata: [AVMetadataItem], _ identifier: AVMetadataIdentifier) -> String? {
        guard let raw = AVMetadataItem.metadataItems(from: metadata, filteredByIdentifier: identifier)
            .first?.stringValue else { return nil }
        let value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        return value.isEmpty ? nil : String(value.prefix(512))
    }

    private static func albumArtist(_ asset: AVURLAsset) -> String {
        let metadata = asset.metadata
        let custom = metadata.first { ($0.key as? String)?.uppercased() == "ALBUMARTIST" }?.stringValue
        return tag(metadata, .iTunesMetadataAlbumArtist) ?? tag(metadata, .id3MetadataBand) ??
            custom.map { String($0.trimmingCharacters(in: .whitespacesAndNewlines).prefix(512)) } ?? ""
    }

    /// ID3 TCON、iTunes ©gen、QuickTime 流派或 Vorbis GENRE；ID3 的「(17)」式编号原样保留。
    private static func genre(_ asset: AVURLAsset) -> String {
        let metadata = asset.metadata
        let custom = metadata.first { ($0.key as? String)?.uppercased() == "GENRE" }?.stringValue
        return tag(metadata, .id3MetadataContentType) ?? tag(metadata, .iTunesMetadataUserGenre) ??
            tag(metadata, .quickTimeMetadataGenre) ??
            custom.map { String($0.trimmingCharacters(in: .whitespacesAndNewlines).prefix(80)) } ?? ""
    }

    static func readMissingTags(_ tracks: [IosMusicTrack], in directory: URL) -> [IosMusicTrack] {
        tracks.compactMap { track in
            let url = directory.appendingPathComponent(track.file)
            guard FileManager.default.fileExists(atPath: url.path) else { return nil }
            return autoreleasepool {
                var row = track
                let asset = AVURLAsset(url: url)
                if row.albumArtist == nil { row.albumArtist = albumArtist(asset) }
                if row.genre == nil { row.genre = genre(asset) }
                if row.codec == nil { IosTrackMetadata.fill(&row, from: url, asset: asset) }
                return row
            }
        }
    }

    static func imported(id: String, file: String, title: String, at target: URL) -> IosMusicTrack {
        let asset = AVURLAsset(url: target)
        let metadata = asset.commonMetadata
        let duration = asset.duration.seconds
        var row = IosMusicTrack(id: id, title: tag(metadata, .commonIdentifierTitle) ?? title,
            file: file, artist: tag(metadata, .commonIdentifierArtist), album: tag(metadata, .commonIdentifierAlbumName),
            albumArtist: albumArtist(asset),
            durationMs: duration.isFinite && duration > 0 && duration < 1_000_000_000 ? Int(duration * 1_000) : nil,
            hasArtwork: AVMetadataItem.metadataItems(from: metadata, filteredByIdentifier: .commonIdentifierArtwork).first != nil,
            genre: genre(asset))
        IosTrackMetadata.fill(&row, from: target, asset: asset)
        return row
    }
}
