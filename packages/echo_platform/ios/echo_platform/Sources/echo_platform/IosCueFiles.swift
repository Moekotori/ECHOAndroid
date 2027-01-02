import AVFoundation
import Foundation
import UniformTypeIdentifiers
#if canImport(EchoCueFFmpeg)
import EchoCueFFmpeg
#endif

/// Import on LocalAudioFiles.imports. Each CUE movement gets its own playable
/// file so the system player, file sharing and transfer agree on its boundaries.
enum IosCueFiles {
    static let extraAudio = ["tak", "ape", "wv", "tta", "bin"]

    static func accepts(_ url: URL) -> Bool {
        let ext = url.pathExtension.lowercased()
        return ext == "cue" || IosLocalLyrics.extensions.contains(ext) ||
            extraAudio.contains(ext) || UTType(filenameExtension: ext)?.conforms(to: .audio) == true
    }

    static func importFolder(_ folder: URL, into directory: URL, existing: [IosMusicTrack]) throws -> [IosMusicTrack] {
        let scoped = folder.startAccessingSecurityScopedResource()
        defer { if scoped { folder.stopAccessingSecurityScopedResource() } }
        let urls = try IosFolderImport.collect(folder, accept: accepts)
        func key(_ track: IosMusicTrack) -> [String] {
            [track.originalName ?? "", track.title, track.artist ?? "", track.album ?? "",
             String(track.cueNumber ?? 0), String(track.sizeBytes ?? 0)]
        }
        var copies = IosFolderImport.CopyIndex()
        for track in existing {
            copies.remember(directory.appendingPathComponent(track.file), key: key(track))
        }
        var duplicates = 0
        let rows = importAudio(urls, into: directory) { track in
            // This is always an uncommitted UUID file inside EchoAudio.
            let staged = directory.appendingPathComponent(track.file)
            guard !copies.insertIfNew(staged, key: key(track)) else { return true }
            duplicates += 1
            try? FileManager.default.removeItem(at: staged)
            return false
        }
        if rows.isEmpty && duplicates == 0 { throw IosFolderImport.Failure.unreadable }
        return rows
    }

    static func embedded(_ asset: AVURLAsset) -> String? {
        let metadata = asset.metadata
        for id in [AVMetadataIdentifier.id3MetadataUnsynchronizedLyric, .iTunesMetadataLyrics] {
            if let text = AVMetadataItem.metadataItems(from: metadata, filteredByIdentifier: id).first?.stringValue,
               !text.isEmpty, text.utf8.count <= 2 * 1024 * 1024 { return text }
        }
        return nil
    }

    static func importAudio(_ urls: [URL], into directory: URL,
                            keep: (IosMusicTrack) -> Bool = { _ in true }) -> [IosMusicTrack] {
        let audio = urls.filter {
            let suffix = $0.pathExtension.lowercased()
            return extraAudio.contains(suffix) ||
                   UTType(filenameExtension: suffix)?.conforms(to: .audio) == true ||
                   (try? $0.resourceValues(forKeys: [.contentTypeKey]))?.contentType?.conforms(to: .audio) == true
        }
        let sidecars = IosLocalLyrics.Sidecars(urls)
        var external = [URL: [[IosCueSheet.Track]]]()
        for url in urls where url.pathExtension.lowercased() == "cue" {
            guard let text = IosLocalLyrics.sourceText(url), let sheet = IosCueSheet(text) else { continue }
            for (file, tracks) in sheet.match(url, files: audio) {
                external[file, default: []].append(tracks)
            }
        }
        var rows = [IosMusicTrack]()
        for source in audio {
            let ext = source.pathExtension.lowercased()
            let special = extraAudio.contains(ext)
            if external[source] == nil && !special {
                if let track = autoreleasepool(invoking: {
                    IosMusicCatalog.copyAudio(source, into: directory, id: UUID().uuidString)
                }), keep(track) {
                    sidecars.attach(to: track, source: source, in: directory, embedded: nil)
                    rows.append(track)
                }
                continue
            }
            let scoped = source.startAccessingSecurityScopedResource()
            defer { if scoped { source.stopAccessingSecurityScopedResource() } }
            var error: NSError?
            var imported: [IosMusicTrack] = []
            var lyrics: String?
            NSFileCoordinator().coordinate(readingItemAt: source, options: [], error: &error) { readable in
                let tags = IosCueSheet.apeTags(readable)
                lyrics = tags["LYRICS"] ?? tags["UNSYNCEDLYRICS"] ?? embedded(AVURLAsset(url: readable))
                let sheets = external[source] ?? []
                var tracks = sheets.count == 1 ? sheets[0] : []
                if tracks.isEmpty, let text = tags["CUESHEET"], let cue = IosCueSheet(text),
                   Set(cue.tracks.map { $0.file }).count == 1 { tracks = cue.tracks }
                if ext == "bin", tracks.isEmpty || tracks.contains(where: { $0.raw == 0 }) { return }
                let fallback = source.deletingPathExtension().lastPathComponent
                let album = IosMusicCatalog.imported(id: "", file: "", title: tags["TITLE"] ?? fallback, at: readable)
                let single = IosCueSheet.Track(file: "", number: 1, title: album.title, start: 0)
                imported = render(readable, tracks: tracks.isEmpty ? [single] : tracks, isCue: !tracks.isEmpty,
                                  album: album, tags: tags, directory: directory)
                if imported.isEmpty, special, ext != "bin", !tracks.isEmpty {
                    imported = render(readable, tracks: [single], isCue: false, album: album, tags: tags, directory: directory)
                }
            }
            if imported.isEmpty, !special,
               let whole = IosMusicCatalog.copyAudio(source, into: directory, id: UUID().uuidString) {
                imported = [whole]
                lyrics = nil
            }
            for track in imported where keep(track) {
                sidecars.attach(to: track, source: source, in: directory, embedded: lyrics)
                rows.append(track)
            }
        }
        return rows
    }

    private static func render(_ url: URL, tracks: [IosCueSheet.Track], isCue: Bool,
                               album: IosMusicTrack, tags: [String: String], directory: URL) -> [IosMusicTrack] {
        let storage = FileManager.default
        var targets = [URL]()
        var result = [IosMusicTrack]()
        defer { if result.count != tracks.count { for target in targets { try? storage.removeItem(at: target) } } }
        do {
            try storage.createDirectory(at: directory, withIntermediateDirectories: true)
            for part in tracks {
                let id = UUID().uuidString
                let target = directory.appendingPathComponent(id + ".wav")
                targets.append(target)
                var rendered = false
                #if canImport(EchoCueFFmpeg)
                rendered = EchoCueRender(url.path, target.path, part.startUs, part.endUs,
                                         part.before, part.after, part.pre, part.raw)
                #endif
                if !rendered {
                    guard part.raw == 0 else { return [] }
                    try pcm(url, to: target, part: part)
                }
                let title = !part.title.isEmpty ? part.title : String(format: "%02d - ", part.number) + album.title
                var track = IosMusicCatalog.imported(id: id, file: target.lastPathComponent, title: title, at: target)
                guard (track.durationMs ?? 0) > 0 else { return [] }
                track.artist = part.artist.isEmpty ? (tags["ARTIST"] ?? album.artist) : part.artist
                track.album = part.album.isEmpty ? (tags["ALBUM"] ?? album.album) : part.album
                track.albumArtist = part.albumArtist.isEmpty ? album.albumArtist : part.albumArtist
                track.genre = part.genre.isEmpty ? (tags["GENRE"] ?? album.genre) : part.genre
                if isCue {
                    track.trackNumber = part.number
                    track.year = Int(part.year) ?? album.year
                    track.discNumber = album.discNumber
                    track.cueStartUs = part.startUs
                    track.cueEndUs = part.endUs
                    track.cueBeforeMs = Int(part.before) * 1000 / 75
                    track.cueNumber = part.number
                }
                result.append(track)
            }
        } catch { return [] }
        return result
    }

    /// AVFoundation path for standard audio on builds without the optional TAK decoder.
    private static func pcm(_ url: URL, to target: URL, part: IosCueSheet.Track) throws {
        let source = try AVAudioFile(forReading: url, commonFormat: .pcmFormatFloat32, interleaved: false)
        let format = source.processingFormat
        let channels = Int(format.channelCount)
        let hz = format.sampleRate
        guard (1...8).contains(channels), (8000...768000).contains(hz),
              let block = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 8192),
              let data = block.floatChannelData else { throw CocoaError(.fileReadCorruptFile) }
        let start = Int64(ceil(Double(part.start) * hz / 75))
        let limit = part.end == 0 ? source.length : Int64(ceil(Double(part.end) * hz / 75))
        let before = Int64((Double(part.before) * hz / 75).rounded())
        let after = Int64((Double(part.after) * hz / 75).rounded())
        guard start < limit, limit <= source.length, limit - start + before + after <= 768 * 1024 * 1024 / (4 * Int64(channels))
        else { throw CocoaError(.fileReadCorruptFile) }
        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: hz, AVNumberOfChannelsKey: channels,
            AVLinearPCMBitDepthKey: 32, AVLinearPCMIsFloatKey: true, AVLinearPCMIsBigEndianKey: false,
            AVLinearPCMIsNonInterleaved: false
        ]
        let sink = try AVAudioFile(forWriting: target, settings: settings, commonFormat: .pcmFormatFloat32, interleaved: false)
        func silence(_ frames: Int64) throws {
            guard frames > 0 else { return }
            for c in 0..<channels { data[c].update(repeating: 0, count: Int(block.frameCapacity)) }
            var left = frames
            while left > 0 {
                block.frameLength = AVAudioFrameCount(min(left, Int64(block.frameCapacity)))
                try sink.write(from: block)
                left -= Int64(block.frameLength)
            }
        }
        try silence(before)
        let p = 2 * hz * 50e-6, z = 2 * hz * 15e-6
        let b0 = (1 + z) / (1 + p), b1 = (1 - z) / (1 + p), a1 = (1 - p) / (1 + p)
        var state = [Double](repeating: 0, count: channels)
        var left = limit - start
        source.framePosition = start
        while left > 0 {
            try source.read(into: block, frameCount: AVAudioFrameCount(min(left, Int64(block.frameCapacity))))
            guard block.frameLength > 0 else { throw CocoaError(.fileReadCorruptFile) }
            if part.pre {
                for c in 0..<channels {
                    for j in 0..<Int(block.frameLength) {
                        let x = Double(data[c][j])
                        let y = b0 * x + state[c]
                        state[c] = b1 * x - a1 * y
                        data[c][j] = Float(y)
                    }
                }
            }
            try sink.write(from: block)
            left -= Int64(block.frameLength)
        }
        try silence(after)
    }
}
