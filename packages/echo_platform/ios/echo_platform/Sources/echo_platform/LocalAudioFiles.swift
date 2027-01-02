import AVFoundation
import Flutter
import Foundation
import MediaPlayer
import UIKit
import UniformTypeIdentifiers

/// The iOS library and Echo Link share one player, one queue, and one set of media commands.
final class LocalAudioFiles: NSObject, UIDocumentPickerDelegate {
    private struct Entry {
        var occurrence = UUID()
        let id: String
        let title: String
        let artist: String
        let album: String
        let durationMs: Int
        let url: URL
        var linkId: String? = nil
        var sourceQueueId: String? = nil
        var source: String? = nil
        var start: Double = 0
        var end: Double? = nil
        var hasArtwork = false
        var broadcast: IosBroadcastAudio?
        var artworkBytes: Data?
    }

    private final class Events: NSObject, FlutterStreamHandler {
        var sink: FlutterEventSink?
        var changed: (() -> Void)?
        func onListen(withArguments arguments: Any?, eventSink events: @escaping FlutterEventSink) -> FlutterError? {
            sink = events
            changed?()
            return nil
        }
        func onCancel(withArguments arguments: Any?) -> FlutterError? {
            sink = nil
            return nil
        }
    }

    private let catalog = IosMusicCatalog()
    private let moments = IosTrackMoments(file:
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("EchoMoments.json"))
    private var loop: IosLoopRange?
    private let fileActions = IosFileActions()
    private let broadcasts = IosBroadcastChannel()
    private var broadcastTicket: UUID?
    private var lastEpisode: (id: String, position: Int, played: Bool)?
    private let defaults = UserDefaults.standard
    private let imports = DispatchQueue(label: "app.echo.platform.ios.import")
    private let artworkQueue = DispatchQueue(label: "app.echo.platform.ios.artwork", qos: .userInitiated)
    private var nowPlayingArtwork: MPMediaItemArtwork?
    private var audioPolicy = IosAudioSessionPolicy()
    private var mixWithOthers = false
    private var routeInfo = IosAudioRoute.snapshot()
    private var savedQueueRevision: Int?
    private var savedSelection = (-1, -1)
    private var lastCheckpoint: Double = 0
    private let player = AVPlayer()
    private let dsp = IosPlaybackDsp()
    private let files = Events()
    private let documents = Events()
    private var offered: IosDocumentOffer?
    private let transport = Events()
    private let renew: FlutterMethodChannel
    private var queue: [Entry] = [] { didSet { orderDirty = true } }
    private var orderDirty = true
    private var randomOrder = IosShuffleOrder()
    private func updateOrder(next: UUID? = nil) {
        guard shuffle, queue.indices.contains(index), orderDirty || next != nil else { return }
        randomOrder.refresh(queue.map(\.occurrence), at: index, next: next)
        orderDirty = false
    }
    private var entriesRemaining: Int {
        shuffle ? randomOrder.indices.count - randomOrder.position : queue.count - index
    }
    private var linkCursor: [String: Any]?
    private var pageRequest: UUID?
    private var advanceFrom: Int?
    private var failedPageAt: Int?
    private var index = 0 { didSet { orderDirty = true } }
    private var revision = 0
    private var generation = 0
    private var repeatMode = "off"
    private var shuffle = false
    private var speed: Float = 1
    private var playbackRate: Float { selected?.broadcast?.live == true ? 1 : speed }
    private var nightcore = false
    private var playingIntent = false
    private var ended = false
    private var issue: String?
    private var pendingPosition: Double = 0
    private var pendingSeek: UUID?
    private var waitingToStart = false
    private var waitingForDsp = false
    private var picking: FlutterResult?
    private var relinking: IosMusicTrack?
    private var attachingLyrics: IosMusicTrack?
    private var attachingWholeLyrics = false
    private var importingPlaylist = false
    private var importingFolder = false
    private var exportingPlaylist: URL?
    private var timeObserver: Any?
    private var playbackWatch: NSKeyValueObservation?
    private var itemWatch: NSKeyValueObservation?
    private var notifications: [NSObjectProtocol] = []
    private var commands: [(MPRemoteCommand, Any)] = []
    private var sleep: Timer?
    private var sleepMinutes = 0

    private var selected: Entry? { queue.indices.contains(index) ? queue[index] : nil }

    static func register(_ messenger: FlutterBinaryMessenger) -> LocalAudioFiles {
        let host = LocalAudioFiles(messenger)
        host.broadcasts.register(messenger)
        FlutterMethodChannel(name: "app.echo.platform/ios-audio-files", binaryMessenger: messenger)
            .setMethodCallHandler(host.filesCall)
        FlutterEventChannel(name: "app.echo.platform/ios-audio-files/state", binaryMessenger: messenger)
            .setStreamHandler(host.files)
        FlutterEventChannel(name: "app.echo.platform/ios-audio-files/open", binaryMessenger: messenger)
            .setStreamHandler(host.documents)
        FlutterMethodChannel(name: "app.echo.platform/playback", binaryMessenger: messenger)
            .setMethodCallHandler(host.playbackCall)
        FlutterEventChannel(name: "app.echo.platform/playback/state", binaryMessenger: messenger)
            .setStreamHandler(host.transport)
        host.registerSongStorage(messenger)
        FlutterMethodChannel(name: "app.echo.platform/library", binaryMessenger: messenger)
            .setMethodCallHandler(host.collectionsCall)
        return host
    }

    init(_ messenger: FlutterBinaryMessenger) {
        renew = FlutterMethodChannel(name: "app.echo.platform/link-playback", binaryMessenger: messenger)
        super.init()
        files.changed = { [weak self] in self?.emitCatalog() }
        documents.changed = { [weak self] in self?.emitOffer() }
        transport.changed = { [weak self] in self?.publish() }
        player.actionAtItemEnd = .pause
        playbackWatch = player.observe(\.timeControlStatus, options: [.new]) { [weak self] _, _ in
            DispatchQueue.main.async { self?.publish() }
        }
        timeObserver = player.addPeriodicTimeObserver(
            forInterval: CMTime(value: 1, timescale: 2), queue: .main
        ) { [weak self] _ in
            guard let self else { return }
            self.emitPlayback()
            if self.playingIntent, ProcessInfo.processInfo.systemUptime - self.lastCheckpoint >= 15 {
                self.persist()
            }
        }
        let center = NotificationCenter.default
        notifications.append(center.addObserver(forName: AVAudioSession.routeChangeNotification, object: nil, queue: .main) { [weak self] note in
            self?.routeChanged(note)
        })
        notifications.append(center.addObserver(forName: AVPlayerItem.didPlayToEndTimeNotification, object: nil, queue: .main) { [weak self] note in
            guard let self, let item = note.object as? AVPlayerItem, item === self.player.currentItem else { return }
            self.complete()
        })
        notifications.append(center.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: .main) { [weak self] note in
            self?.interruption(note)
        })
        notifications.append(center.addObserver(forName: AVPlayerItem.failedToPlayToEndTimeNotification, object: nil, queue: .main) { [weak self] note in
            guard let self, let item = note.object as? AVPlayerItem, item === self.player.currentItem else { return }
            self.fail("iosAudioFilesStream")
        })
        notifications.append(center.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main) { [weak self] _ in
            self?.persist(force: true)
        })
        notifications.append(center.addObserver(forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            self?.emitCatalog()
        })
        let oldTracks = catalog.tracks.filter { $0.albumArtist == nil || $0.genre == nil || $0.codec == nil }
        if !oldTracks.isEmpty {
            let directory = catalog.directory
            DispatchQueue.global(qos: .utility).async { [weak self] in
                let updates = IosMusicCatalog.readMissingTags(oldTracks, in: directory)
                DispatchQueue.main.async {
                    guard let self, self.catalog.updateTags(updates) else { return }
                    self.emitCatalog()
                    self.emitPlayback()
                }
            }
        }
        installCommands()
        shuffle = defaults.bool(forKey: "echo.audioFiles.shuffle")
        if let mode = defaults.string(forKey: "echo.audioFiles.repeat"), ["off", "one", "all"].contains(mode) {
            repeatMode = mode
        }
        let remembered = defaults.stringArray(forKey: "echo.audioFiles.queue") ?? []
        let filesOnDisk = catalog.availableFiles()
        let entries = remembered.enumerated().compactMap { offset, id in
            catalog.track(id).flatMap { filesOnDisk.contains($0.file) ? (offset, localEntry($0)) : nil }
        }
        queue = entries.map { $0.1 }
        if let id = defaults.string(forKey: "echo.audioFiles.selection"), let item = catalog.track(id),
           filesOnDisk.contains(item.file) {
            if queue.isEmpty { queue = [localEntry(item)] }
            let offset = defaults.object(forKey: "echo.audioFiles.selectionIndex") as? Int
            if let saved = entries.firstIndex(where: { $0.0 == offset && $0.1.id == id })
                ?? queue.firstIndex(where: { $0.id == id }) {
                index = saved
                select(at: defaults.double(forKey: "echo.audioFiles.position"), play: false)
                return
            }
        }
        if !queue.isEmpty { select(at: 0, play: false) }
    }

    deinit {
        if let timeObserver { player.removeTimeObserver(timeObserver) }
        notifications.forEach { NotificationCenter.default.removeObserver($0) }
        commands.forEach { $0.0.removeTarget($0.1) }
        sleep?.invalidate()
    }

    private func registerSongStorage(_ messenger: FlutterBinaryMessenger) {
        let storage = IosSongStorage(directory: catalog.directory,
            track: { [weak self] id in self?.catalog.track(id) },
            publish: { [weak self] row in self?.catalog.append([row]); self?.emitCatalog() })
        FlutterMethodChannel(name: "app.echo.platform/link/song-files", binaryMessenger: messenger)
            .setMethodCallHandler(storage.handle)
    }

    private func collectionsCall(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
        let args = call.arguments as? [String: Any] ?? [:]
        let id = args["trackId"] as? String ?? ""
        switch call.method {
        case "trackClips", "saveTrackClip", "deleteTrackClip", "trackBookmarks", "editTrackBookmark":
            let key = args["id"] as? String ?? ""
            let length = catalog.track(key).map { track -> Int in
                if let current = selected, current.id == key { return ms(duration(current)) }
                return track.durationMs ?? 0
            }
            do { result(try moments.handle(call.method, args: args, duration: length)) }
            catch IosTrackMoments.Failure.changed { result(self.error("bookmarkChanged")) }
            catch { result(self.error("iosAudioFilesMissing")) }
        case "shareOriginalAudio":
            guard let track = catalog.track(id), catalog.isAvailable(track) else {
                return result(error("iosAudioFilesMissing"))
            }
            fileActions.shareAudio(track, directory: catalog.directory, from: pickerPresenter(), result: result)
        case "shareEchoImage":
            fileActions.shareImage((args["png"] as? FlutterStandardTypedData)?.data, from: pickerPresenter(), result: result)
        case "loadLyricsFont", "resetLyricsFont":
            fileActions.loadFont(reset: call.method == "resetLyricsFont", result: result)
        case "importLyricsFont", "pickBackgroundImage":
            fileActions.pick(font: call.method == "importLyricsFont", from: pickerPresenter(), result: result)
        case "setLyricsOffset":
            guard catalog.track(id) != nil, let offset = args["offsetMs"] as? Int,
                  (-30_000...30_000).contains(offset) else { return result(error("iosAudioFilesLyrics")) }
            defaults.set(offset, forKey: "echo.audioFiles.lyricOffset." + id)
            result(nil)
        case "exportTrackLyrics":
            guard let name = args["fileName"] as? String, !name.isEmpty,
                  !name.contains("/"), !name.contains("\\"), ![".", ".."].contains(name),
                  let text = args["text"] as? String, text.utf8.count <= 16 * 1024 * 1024
            else { return result(error("iosAudioFilesLyrics")) }
            exportDocument(name: name, text: text, result: result)
        case "isFavorite":
            result(catalog.isFavorite(id))
        case "collectionChange" where args["action"] as? String == "toggleFavorite":
            guard catalog.track(id) != nil else { return result(error("iosAudioFilesMissing")) }
            let next = !catalog.isFavorite(id)
            catalog.favorite(id, value: next)
            files.sink?(["favorites": catalog.favoriteIds])
            result(next)
        case "artwork":
            guard let track = catalog.track(args["id"] as? String ?? "") else { return result(nil) }
            let url = catalog.directory.appendingPathComponent(track.file)
            let dimension = max(32, min(args["size"] as? Int ?? 128, 512))
            artworkQueue.async {
                let thumbnail = IosArtwork.embedded(at: url, dimension: dimension)?.jpegData(compressionQuality: 0.84)
                DispatchQueue.main.async {
                    result(thumbnail.map { FlutterStandardTypedData(bytes: $0) })
                }
            }
        default:
            result(FlutterMethodNotImplemented)
        }
    }

    func offerDocuments(_ urls: [URL]) -> Bool {
        guard offered == nil, picking == nil, !fileActions.busy else { return false }
        offered = IosDocumentOffer(urls)
        emitOffer()
        return true
    }

    private func emitOffer() {
        if let offered { documents.sink?(["id": offered.id, "count": offered.urls.count]) }
    }

    private func filesCall(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
        let args = call.arguments as? [String: Any] ?? [:]
        switch call.method {
        case "supported": result(true)
        case "resolveDocuments":
            guard let batch = offered, batch.id == args["id"] as? String else { return result(nil) }
            offered = nil
            guard args["accept"] as? Bool == true else { return result(nil) }
            let target = catalog.directory
            imports.async { [weak self] in
                let tracks = withExtendedLifetime(batch) {
                    IosMusicCatalog.importAudio(batch.urls, into: target)
                }
                DispatchQueue.main.async {
                    guard let self else { return }
                    guard !tracks.isEmpty else { return result(self.error("iosAudioFilesImport")) }
                    self.catalog.append(tracks)
                    self.emitCatalog()
                    result(tracks.map(\.id))
                }
            }
        case "catalog": result(catalog.state())
        case "lyrics":
            guard let id = args["id"] as? String, let track = catalog.track(id) else { return result(nil) }
            let url = catalog.directory.appendingPathComponent(track.file)
            imports.async {
                let metadata = AVURLAsset(url: url).metadata
                let lyrics = [
                    AVMetadataIdentifier.id3MetadataUnsynchronizedLyric,
                    .iTunesMetadataLyrics,
                ].lazy.compactMap { identifier in
                    AVMetadataItem.metadataItems(from: metadata, filteredByIdentifier: identifier).first?.stringValue
                }.first { !$0.isEmpty && $0.utf8.count <= 512 * 1024 }
                DispatchQueue.main.async { result(lyrics) }
            }
        case "lyricsDocuments":
            guard let id = args["id"] as? String, let track = catalog.track(id) else { return result(nil) }
            let directory = catalog.directory
            let offset = defaults.integer(forKey: "echo.audioFiles.lyricOffset." + id)
            imports.async {
                var sources = IosLocalLyrics.documents(for: id, in: directory)
                if !sources.contains(where: { $0["role"] == "embedded" }),
                   let text = IosCueFiles.embedded(AVURLAsset(url: directory.appendingPathComponent(track.file))) {
                    sources.append(["role": "embedded", "text": text, "name": "embedded.lrc", "whole": "1"])
                }
                let values: [String: Any] = [
                    "offsetMs": offset,
                    "selected": IosLocalLyrics.documents(for: id, in: directory, selected: true),
                    "sources": sources, "startMs": (track.cueStartUs ?? 0) / 1000,
                    "endMs": (track.cueEndUs ?? 0) / 1000, "beforeMs": track.cueBeforeMs ?? 0
                ]
                DispatchQueue.main.async { result(values) }
            }
        case "sidecarLyrics", "selectedLyrics":
            guard let id = args["id"] as? String, let track = catalog.track(id) else { return result(nil) }
            let directory = catalog.directory
            let selected = call.method == "selectedLyrics"
            imports.async {
                let text = IosLocalLyrics.text(for: track.id, in: directory, selected: selected)
                DispatchQueue.main.async { result(text) }
            }
        case "publication": result(catalog.state(forPublication: true))
        case "importFiles": openPicker(result)
        case "importFolder": openPicker(result, folder: true)
        case "importLyrics":
            guard let id = args["id"] as? String, let track = catalog.track(id)
            else { return result(error("iosAudioFilesMissing")) }
            guard picking == nil else { return result(error("iosAudioFilesPicker")) }
            attachingWholeLyrics = args["whole"] as? Bool == true
            openPicker(result, attachingLyricsTo: track)
        case "clearLyricsSelection":
            guard let id = args["id"] as? String, let track = catalog.track(id)
            else { return result(error("iosAudioFilesMissing")) }
            let url = IosLocalLyrics.file(for: track.id, in: catalog.directory, selected: true)
            imports.async { [weak self] in
                let storage = FileManager.default
                let removed: Bool
                do {
                    if storage.fileExists(atPath: url.path) { try storage.removeItem(at: url) }
                    removed = true
                } catch {
                    removed = false
                }
                DispatchQueue.main.async {
                    guard let self else { return }
                    if removed {
                        self.emitCatalog()
                        result(nil)
                    } else {
                        result(self.error("iosAudioFilesLyrics"))
                    }
                }
            }
        case "relinkFile":
            guard let id = args["id"] as? String, let track = catalog.track(id), !catalog.isAvailable(track)
            else { return result(error("iosAudioFilesMissing")) }
            openPicker(result, relinking: track)
        case "favorite":
            if let id = args["id"] as? String { catalog.favorite(id, value: args["value"] as? Bool ?? false) }
            files.sink?(["favorites": catalog.favoriteIds]); result(nil)
        case "createPlaylist":
            let id = catalog.addPlaylist(args["name"] as? String ?? "")
            files.sink?(["playlists": catalog.playlistRows]); result(id)
        case "editPlaylist":
            guard let id = args["id"] as? String, let track = args["trackId"] as? String,
                  catalog.editPlaylist(id, trackId: track, add: args["add"] as? Bool ?? true,
                                       position: args["position"] as? Int) else {
                return result(error("iosPlaylistChanged"))
            }
            files.sink?(["playlists": catalog.playlistRows]); result(nil)
        case "replaceFavorites":
            guard let items = args["trackIds"] as? [String], let expected = args["expectedIds"] as? [String],
                  catalog.replaceFavorites(items, expected: expected) else {
                return result(error("iosPlaylistChanged"))
            }
            files.sink?(["favorites": catalog.favoriteIds])
            result(nil)
        case "replacePlaylist":
            if let expected = args["queueRevision"] as? Int, expected != revision {
                return result(error("queueChanged"))
            }
            guard let items = args["trackIds"] as? [String],
                  let id = catalog.replacePlaylist(args["id"] as? String, name: args["name"] as? String,
                    trackIds: items, expectedIds: args["expectedIds"] as? [String],
                    expectedName: args["expectedName"] as? String, syncKey: args["syncKey"] as? String) else {
                return result(error("iosPlaylistChanged"))
            }
            files.sink?(["playlists": catalog.playlistRows]); result(id)
        case "deletePlaylist":
            guard let id = args["id"] as? String, catalog.deletePlaylist(id,
                    expectedIds: args["expectedIds"] as? [String], expectedName: args["expectedName"] as? String) else {
                return result(error("iosPlaylistChanged"))
            }
            files.sink?(["playlists": catalog.playlistRows]); result(true)
        case "pickPlaylist": openPlaylistPicker(result)
        case "exportPlaylist":
            guard let id = args["id"] as? String else { return result(error("iosPlaylistChanged")) }
            openPlaylistPicker(result, export: id)
        case "play", "toggle", "seek", "skip":
            // Retain compatibility with the earlier Files-only page.
            if call.method == "play", let id = args["id"] as? String, let track = catalog.track(id) {
                let all = catalog.tracks.filter(catalog.isAvailable).map(localEntry)
                guard let position = all.firstIndex(where: { $0.id == track.id })
                else { return result(error("iosAudioFilesMissing")) }
                replace(all, at: position, position: 0, play: true)
            } else if call.method == "toggle" { toggle() }
            else if call.method == "seek" { seek(number(args["ms"]) / 1_000) }
            else if call.method == "skip" { move(args["delta"] as? Int ?? 1) }
            result(nil)
        default: result(FlutterMethodNotImplemented)
        }
    }

    private func playbackCall(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
        let args = call.arguments as? [String: Any] ?? [:]
        switch call.method {
        case "setAbLoop":
            guard let row = selected, row.url.isFileURL, row.id == args["trackId"] as? String else {
                return result(error("queueChanged"))
            }
            if args["clear"] as? Bool == true {
                clearLoop()
                emitPlayback()
            } else {
                guard let start = args["startMs"] as? Int, let end = args["endMs"] as? Int,
                      let range = IosLoopRange(start: start, end: end, duration: ms(duration(row))),
                      player.currentItem != nil, issue == nil else { return result(error("iosInvalidLoop")) }
                loop = range
                player.currentItem?.forwardPlaybackEndTime = stamp(Double(end) / 1000)
                let play = args["play"] as? Bool == true
                if play || !range.contains(ms(position(row))) { restartLoop(range, play: play || playingIntent) }
                else { emitPlayback() }
            }
        case "playMoment":
            guard let key = args["id"] as? String, let point = try? moments.moment(key), point.end == nil,
                  let track = catalog.track(point.trackID), catalog.isAvailable(track) else {
                return result(error("iosAudioFilesMissing"))
            }
            let start = Double(point.position) / 1000
            if selected?.id == point.trackID {
                clearLoop()
                select(at: start, play: true)
            } else if let offset = queue.firstIndex(where: { $0.id == point.trackID }) {
                index = offset
                select(at: start, play: true)
            } else {
                replace([localEntry(track)], at: 0, position: start, play: true)
            }
        case "playRadio":
            guard let station = try? IosStation(args) else { return result(error("iosAudioFilesStream")) }
            let image = (args["artworkBytes"] as? FlutterStandardTypedData)?.data
            startBroadcast(IosBroadcastAudio(station), image: image)
        case "playEpisode":
            let token = UUID()
            broadcastTicket = token
            return broadcasts.episode(args, result: result) { [weak self] audio in
                guard let self, self.broadcastTicket == token else { return false }
                self.startBroadcast(audio)
                return true
            }
        case "play":
            let ids = args["trackIds"] as? [String] ?? []
            let desired = args["startIndex"] as? Int ?? ids.firstIndex(of: args["trackId"] as? String ?? "") ?? 0
            let rows = ids.compactMap(catalog.track).map(localEntry)
            guard rows.count == ids.count, rows.indices.contains(desired) else { return result(error("iosAudioFilesMissing")) }
            replace(rows, at: desired, position: number(args["positionMs"]) / 1_000, play: true)
        case "playLinkTrack", "playLinkQueue", "playLinkHandoff":
            let entries = call.method == "playLinkTrack" ? [args] : args["tracks"] as? [[String: Any]] ?? []
            let rows = entries.compactMap(linkEntry)
            guard !rows.isEmpty && entries.count == rows.count else { return result(error("iosAudioFilesStream")) }
            let cursor = call.method != "playLinkTrack" ? args["continuation"] as? [String: Any] : nil
            guard cursor == nil || cursor?["sourceKey"] as? String == rows.first?.source else {
                return result(error("iosAudioFilesStream"))
            }
            if call.method == "playLinkHandoff" {
                let order = args["order"] as? String ?? "sequential"
                shuffle = order == "shuffle" || order.hasPrefix("shuffle-")
                switch order {
                case "repeat-one", "shuffle-repeat-one": repeatMode = "one"
                case "repeat-all", "shuffle-repeat-all": repeatMode = "all"
                default: repeatMode = "off"
                }
                speed = Float(min(max(number(args["rate"], defaultValue: 1), 0.5), 2))
                nightcore = false
            }
            replace(rows, at: 0, position: number(args["positionMs"]) / 1_000,
                    play: args["playing"] as? Bool ?? true, cursor: cursor)
        case "toggle": toggle(play: args["play"] as? Bool)
        case "linkHandoffWindow":
            guard args["revision"] as? Int == revision, args["index"] as? Int == index,
                  let source = args["source"] as? String, selected?.source == source else {
                return result(error("queueChanged"))
            }
            var start = index, end = index
            while end < queue.count, end - start < 1024, queue[end].source == source, queue[end].linkId != nil {
                end += 1
            }
            while start > 0, end - start < 1024, queue[start - 1].source == source, queue[start - 1].linkId != nil {
                start -= 1
            }
            var window: [String: Any] = [
                "trackIds": queue[start..<end].compactMap { $0.linkId }, "startIndex": index - start,
                "partial": start > 0 || end < queue.count,
            ]
            window["sourceQueueId"] = selected?.sourceQueueId
            return result(window)
        case "pauseHandoff":
            guard args["revision"] as? Int == revision,
                  args["index"] as? Int == index,
                  let id = args["id"] as? String, selected?.id == id else {
                return result(error("queueChanged"))
            }
            pause()
        case "seek": seek(number(args["positionMs"]) / 1_000)
        case "next": move(1)
        case "previous": move(-1)
        case "setPlayMode":
            let value = args["repeat"] as? String ?? "off"
            repeatMode = ["off", "one", "all"].contains(value) ? value : "off"
            let requestedShuffle = args["shuffle"] as? Bool ?? false
            if shuffle != requestedShuffle {
                randomOrder.reset()
                orderDirty = true
                shuffle = requestedShuffle
            }
            defaults.set(repeatMode, forKey: "echo.audioFiles.repeat")
            defaults.set(shuffle, forKey: "echo.audioFiles.shuffle")
            publish()
        case "setMixWithOtherApps":
            let requested = args["enabled"] as? Bool == true
            if requested != mixWithOthers, playingIntent {
                do { try configureSession(mix: requested) }
                catch { return result(self.error("iosAudioFilesOutput")) }
            }
            mixWithOthers = requested
        case "setAudioRoutePolicy":
            audioPolicy.configure(pause: args["pauseOnDisconnect"] as? Bool ?? true,
                                  resume: args["resumeOnReconnect"] as? Bool ?? false)
        case "setPlaybackSpeed":
            speed = Float(min(max(number(args["speed"], defaultValue: 1), 0.5), 2))
            nightcore = args["nightcore"] as? Bool ?? false
            player.currentItem?.audioTimePitchAlgorithm = nightcore ? .varispeed : .timeDomain
            if playingIntent, !waitingToStart, !waitingForDsp, player.currentItem != nil { player.rate = playbackRate }
            publish()
        case "setPlaybackDsp":
            guard dsp.configure(args) else { result(error("iosAudioDspConfiguration")); return }
            emitPlayback()
        case "setSleepTimer":
            installSleep(args["minutes"] as? Int ?? 0)
        case "enqueue":
            guard let id = args["trackId"] as? String, let track = catalog.track(id) else { return result(error("iosAudioFilesMissing")) }
            if queue.isEmpty || selected?.broadcast != nil {
                replace([localEntry(track)], at: 0, position: 0, play: false)
            }
            else {
                let item = localEntry(track)
                let next = args["next"] as? Bool == true
                queue.insert(item, at: next ? index + 1 : queue.count)
                updateOrder(next: next ? item.occurrence : nil)
                revision += 1
                publish()
            }
        case "playQueued":
            let id = args["trackId"] as? String
            let occurrence = args["occurrence"] as? Int
            let matches = queue.indices.filter { queue[$0].id == id }
            let selectedIndex = occurrence == nil && selected?.id == id ? index :
                matches.indices.contains(occurrence ?? 0) ? matches[occurrence ?? 0] : nil
            guard let match = selectedIndex else { return result(error("iosAudioFilesMissing")) }
            index = match
            select(at: number(args["positionMs"]) / 1_000, play: true)
        case "queueSnapshot":
            let window = args["window"] as? Bool == true
            let limit = (args["limit"] as? Int).map { min(256, max(1, $0)) } ?? queue.count
            let expected = args["expectedRevision"] as? Int
            let requested = args["offset"] as? Int ?? 0
            let offset = window && expected == nil ? min(requested, max(0, queue.count - limit)) : requested
            guard (0...queue.count).contains(offset),
                  (expected == nil && (offset == 0 || window)) || expected == revision else {
                return result(error("queueChanged"))
            }
            var snapshot: [String: Any] = ["revision": revision, "total": queue.count, "offset": offset]
            if args["knownRevision"] as? Int != revision {
                snapshot["items"] = queue.dropFirst(offset).prefix(limit).map {
                    ["id": $0.id, "title": $0.title, "artist": $0.artist, "album": $0.album,
                     "durationMs": $0.durationMs, "hasArtwork": $0.hasArtwork] as [String: Any]
                }
            }
            if !window && offset == 0 && shuffle {
                updateOrder()
                snapshot["shuffleOrder"] = randomOrder.indices
                snapshot["shuffleRevision"] = randomOrder.revision
            }
            return result(snapshot)
        case "editQueue":
            return result(editQueue(args))
        default: return result(FlutterMethodNotImplemented)
        }
        result(nil)
    }

    private func error(_ code: String) -> FlutterError { FlutterError(code: code, message: nil, details: nil) }

    private func editQueue(_ args: [String: Any]) -> FlutterError? {
        guard args["revision"] as? Int == revision else { return error("queueChanged") }
        guard let current = selected else { return nil }
        let origin = args["index"] as? Int ?? -1
        switch args["action"] as? String {
        case "reshuffle":
            guard shuffle else { return error("queueChanged") }
            randomOrder.reshuffle(queue.map(\.occurrence), at: index)
            orderDirty = false
        case "play":
            guard queue.indices.contains(origin) else { return error("queueChanged") }
            index = origin
            select(at: 0, play: true)
            return nil
        case "move":
            let destination = args["destination"] as? Int ?? -1
            guard queue.indices.contains(origin), queue.indices.contains(destination) else { return error("queueChanged") }
            guard origin != destination else { return nil }
            let entry = queue.remove(at: origin)
            queue.insert(entry, at: destination)
            if index == origin { index = destination }
            else if origin < index && destination >= index { index -= 1 }
            else if origin > index && destination <= index { index += 1 }
        case "remove":
            guard queue.indices.contains(origin) else { return error("queueChanged") }
            guard origin != index else { return nil }
            queue.remove(at: origin)
            if origin < index { index -= 1 }
        case "clear":
            guard queue.count > 1 || linkCursor != nil else { return nil }
            resetPaging()
            queue = [current]
            index = 0
        default:
            return error("iosAudioFilesUnsupported")
        }
        revision += 1
        publish()
        return nil
    }

    private func localEntry(_ row: IosMusicTrack) -> Entry {
        Entry(id: row.id, title: row.title, artist: row.artist ?? "", album: row.album ?? "",
              durationMs: row.durationMs ?? 0, url: catalog.directory.appendingPathComponent(row.file),
              hasArtwork: row.hasArtwork ?? false)
    }

    private func linkEntry(_ row: [String: Any]) -> Entry? {
        guard let id = row["trackId"] as? String, !id.isEmpty, let source = row["sourceKey"] as? String,
              let text = row["url"] as? String, let url = mediaURL(text) else { return nil }
        let start = max(0, row["clipStartUs"] is NSNumber
            ? number(row["clipStartUs"]) / 1_000_000 : number(row["clipStartMs"]) / 1_000)
        let last = row["clipEndUs"] is NSNumber
            ? number(row["clipEndUs"]) / 1_000_000 : number(row["clipEndMs"]) / 1_000
        return Entry(id: "ios-link:" + source + ":" + id, title: row["title"] as? String ?? "",
                     artist: row["artist"] as? String ?? "", album: row["album"] as? String ?? "",
                     durationMs: Int(number(row["durationMs"])), url: url, linkId: id,
                     sourceQueueId: row["sourceQueueId"] as? String, source: source,
                     start: start, end: last > start ? last : nil)
    }

    private func mediaURL(_ text: String) -> URL? {
        guard let url = URL(string: text), let scheme = url.scheme, ["http", "https"].contains(scheme),
              url.host != nil, url.user == nil, url.password == nil, url.query == nil, url.fragment == nil,
              url.path.range(of: #"^/echo-link/media/[A-Za-z0-9_-]+$"#, options: .regularExpression) != nil
        else { return nil }
        return url
    }

    private func resetPaging() {
        pageRequest = nil
        linkCursor = nil
        advanceFrom = nil
        failedPageAt = nil
    }

    private func startBroadcast(_ audio: IosBroadcastAudio, image: Data? = nil) {
        let entry = Entry(id: audio.id, title: audio.title, artist: audio.artist, album: audio.album,
                          durationMs: audio.durationMs, url: audio.url, broadcast: audio, artworkBytes: image)
        replace([entry], at: 0, position: Double(audio.positionMs) / 1000, play: true)
    }

    private func replace(_ items: [Entry], at offset: Int, position: Double, play: Bool,
                         cursor: [String: Any]? = nil) {
        persist(force: true)
        resetPaging()
        linkCursor = cursor
        randomOrder.reset()
        queue = items
        index = offset
        revision += 1
        select(at: position, play: play)
    }

    private func select(at position: Double, play: Bool) {
        guard let entry = selected else { return }
        loop = nil
        broadcastTicket = nil
        lastEpisode = nil
        audioPolicy.cancel()
        generation += 1
        let version = generation
        nowPlayingArtwork = nil
        if let audio = entry.broadcast {
            Task.detached(priority: .utility) { [weak self] in
                let bytes: Data?
                if let image = entry.artworkBytes { bytes = image }
                else if let url = IosBroadcastDirectory.web(audio.artwork) {
                    bytes = try? await IosBroadcastRequest.read(url, limit: 4 * 1024 * 1024)
                } else { return }
                guard let bytes, let image = IosArtwork.thumbnail(bytes, dimension: 768) else { return }
                DispatchQueue.main.async { [weak self] in
                    guard let self, self.generation == version else { return }
                    self.nowPlayingArtwork = MPMediaItemArtwork(boundsSize: image.size) { _ in image }
                    self.updateNowPlaying()
                }
            }
        }
        if entry.hasArtwork, entry.url.isFileURL {
            artworkQueue.async { [weak self] in
                guard let image = IosArtwork.embedded(at: entry.url, dimension: 768) else { return }
                DispatchQueue.main.async {
                    guard let self, self.generation == version else { return }
                    self.nowPlayingArtwork = MPMediaItemArtwork(boundsSize: image.size) { _ in image }
                    self.updateNowPlaying()
                }
            }
        }
        advanceFrom = nil
        issue = nil
        ended = false
        pendingPosition = max(position, 0)
        pendingSeek = nil
        waitingToStart = false
        waitingForDsp = false
        playingIntent = play
        dsp.clear()
        player.pause()
        player.replaceCurrentItem(with: nil)
        loadLinkPageIfNeeded()
        if let source = entry.source, let track = entry.linkId {
            publish()
            renew.invokeMethod("resolveStream", arguments: ["sourceKey": source, "trackId": track]) { [weak self] reply in
                DispatchQueue.main.async {
                    guard let self, self.generation == version else { return }
                    if let value = reply as? String, let url = self.mediaURL(value), url.originKey == entry.url.originKey {
                        self.install(entry, url: url, version: version)
                    } else if self.index == 0, position == 0, play {
                        self.install(entry, url: entry.url, version: version)
                    } else {
                        self.fail("iosAudioFilesStream")
                    }
                }
            }
        } else {
            install(entry, url: entry.url, version: version)
        }
    }

    private func install(_ entry: Entry, url: URL, version: Int) {
        let item = AVPlayerItem(url: url)
        item.audioTimePitchAlgorithm = nightcore ? .varispeed : .timeDomain
        if let end = entry.end { item.forwardPlaybackEndTime = stamp(end) }
        itemWatch = item.observe(\.status, options: [.new]) { [weak self] item, _ in
            DispatchQueue.main.async {
                guard let self, self.generation == version, self.player.currentItem === item else { return }
                if item.status == .failed { self.fail("iosAudioFilesStream") }
                else { self.publish() }
            }
        }
        player.replaceCurrentItem(with: item)
        dsp.attach(to: item, url: url) { [weak self] in
            guard let self, self.generation == version else { return }
            if self.waitingForDsp { self.beginIfRequested() }
            self.emitPlayback()
        }
        if entry.start > 0 || pendingPosition > 0 {
            waitingToStart = true
            seekPlayer(entry)
        } else {
            beginIfRequested()
        }
        publish()
    }

    private func routeChanged(_ notification: Notification) {
        let route = AVAudioSession.sharedInstance().currentRoute
        routeInfo = IosAudioRoute.snapshot()
        let previous = notification.userInfo?[AVAudioSessionRouteChangePreviousRouteKey] as? AVAudioSessionRouteDescription
        let raw = notification.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt ?? 0
        let external = IosAudioRoute.isExternal(route)
        if raw == AVAudioSession.RouteChangeReason.oldDeviceUnavailable.rawValue,
           IosAudioRoute.isExternal(previous), !external {
            if audioPolicy.lostOutput(generation: generation, playing: playingIntent) {
                pause(automatic: true)
                return
            }
            // AVPlayer may have already paused on removal. Respect an explicit
            // choice to continue, unless a pause or interruption intervened.
            if playingIntent, !audioPolicy.pauseOnDisconnect, player.rate == 0 {
                beginIfRequested()
            }
        } else if raw == AVAudioSession.RouteChangeReason.newDeviceAvailable.rawValue,
                  external, !IosAudioRoute.isExternal(previous),
                  audioPolicy.gainedOutput(generation: generation), !playingIntent {
            toggle(play: true)
            return
        }
        emitPlayback()
    }

    private func interruption(_ notification: Notification) {
        guard let raw = notification.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
              let kind = AVAudioSession.InterruptionType(rawValue: raw) else { return }
        switch kind {
        case .began:
            audioPolicy.beginInterruption(generation: generation, playing: playingIntent)
            if playingIntent { pause(automatic: true, deactivate: false) }
        case .ended:
            let options = AVAudioSession.InterruptionOptions(
                rawValue: notification.userInfo?[AVAudioSessionInterruptionOptionKey] as? UInt ?? 0)
            if audioPolicy.endInterruption(generation: generation, allowed: options.contains(.shouldResume)),
               !playingIntent { toggle(play: true) }
        @unknown default: audioPolicy.cancel()
        }
    }

    private func configureSession(mix: Bool) throws {
        let session = AVAudioSession.sharedInstance()
        try session.setCategory(.playback, mode: .default, options: mix ? [.mixWithOthers] : [])
        try session.setActive(true)
        routeInfo = IosAudioRoute.snapshot()
    }

    private func beginIfRequested() {
        guard playingIntent, !waitingToStart, player.currentItem != nil else { return }
        waitingForDsp = dsp.waitingForLocalProcessing
        guard !waitingForDsp else { return }
        do {
            try configureSession(mix: mixWithOthers)
            player.playImmediately(atRate: playbackRate)
        } catch { fail("iosAudioFilesOutput") }
    }

    private func toggle(play: Bool? = nil) {
        broadcastTicket = nil
        audioPolicy.cancel()
        if !(play ?? !playingIntent) { pause(); return }
        if selected != nil {
            playingIntent = true
            if ended || issue != nil || player.currentItem == nil || player.currentItem?.status == .failed {
                select(at: ended ? 0 : pendingPosition, play: true)
            } else { beginIfRequested(); publish() }
        } else if !catalog.tracks.isEmpty {
            let available = catalog.availableFiles()
            let items = catalog.tracks.filter { available.contains($0.file) }.map(localEntry)
            if !items.isEmpty { replace(items, at: 0, position: 0, play: true) }
        }
    }

    private func pause(automatic: Bool = false, deactivate: Bool = true) {
        broadcastTicket = nil
        if !automatic { audioPolicy.cancel() }
        advanceFrom = nil
        playingIntent = false
        waitingForDsp = false
        player.pause()
        publish()
        if deactivate {
            try? AVAudioSession.sharedInstance().setActive(false, options: [.notifyOthersOnDeactivation])
        }
    }

    private func clearLoop() {
        loop = nil
        player.currentItem?.forwardPlaybackEndTime = .invalid
    }

    private func restartLoop(_ range: IosLoopRange, play: Bool) {
        guard let entry = selected else { return }
        audioPolicy.cancel()
        ended = false
        playingIntent = play
        pendingPosition = Double(range.startMs) / 1000
        waitingToStart = true
        seekPlayer(entry)
        publish()
    }

    private func seek(_ seconds: Double) {
        broadcastTicket = nil
        advanceFrom = nil
        guard let entry = selected, entry.broadcast?.live != true else { return }
        if let loop, !loop.contains(ms(seconds)) { clearLoop() }
        ended = false
        let limit = duration(entry)
        pendingPosition = max(0, limit > 0 ? min(seconds, limit) : seconds)
        seekPlayer(entry)
        publish()
    }

    private func seekPlayer(_ entry: Entry) {
        guard player.currentItem != nil else { return }
        let request = UUID()
        pendingSeek = request
        player.seek(to: stamp(entry.start + pendingPosition), toleranceBefore: .zero, toleranceAfter: .zero) { [weak self] finished in
            DispatchQueue.main.async {
                guard let self, self.pendingSeek == request else { return }
                self.pendingSeek = nil
                if self.waitingToStart {
                    self.waitingToStart = false
                    if finished { self.beginIfRequested() }
                    else if self.playingIntent { self.fail("iosAudioFilesStream"); return }
                }
                self.publish()
            }
        }
    }

    // The queue outlives the catalog route. Discard replies after a replacement
    // or clear, and fulfill a delayed skip only for its original occurrence.
    private func loadLinkPageIfNeeded() {
        updateOrder()
        guard let cursor = linkCursor, pageRequest == nil, entriesRemaining <= 5,
              failedPageAt != generation || advanceFrom != nil else { return }
        let token = UUID()
        pageRequest = token
        renew.invokeMethod("loadQueuePage", arguments: cursor) { [weak self] reply in
            DispatchQueue.main.async {
                guard let self, self.pageRequest == token else { return }
                self.pageRequest = nil
                self.updateOrder()
                let advance = self.advanceFrom == self.generation && self.entriesRemaining == 1
                self.advanceFrom = nil
                guard let result = reply as? [String: Any], let rows = result["tracks"] as? [[String: Any]],
                      rows.count <= 16, let source = cursor["sourceKey"] as? String,
                      rows.allSatisfy({ $0["sourceKey"] as? String == source }) else {
                    self.failedPageAt = self.generation
                    if advance { self.fail("iosAudioFilesStream") }
                    return
                }
                let items = rows.compactMap(self.linkEntry)
                guard items.count == rows.count else {
                    self.failedPageAt = self.generation
                    if advance { self.fail("iosAudioFilesStream") }
                    return
                }
                self.failedPageAt = nil
                self.linkCursor = items.isEmpty ? nil : result["continuation"] as? [String: Any]
                if !items.isEmpty {
                    self.queue.append(contentsOf: items)
                    let excess = max(0, self.queue.count - 1000)
                    if excess > 0 {
                        let played = self.shuffle ? Array(self.randomOrder.indices.prefix(self.randomOrder.position))
                            : Array(self.queue.indices.prefix(self.index))
                        let past = played.filter { self.queue[$0].source == source }.sorted()
                        for i in past.prefix(excess).reversed() {
                            self.queue.remove(at: i)
                            if i < self.index { self.index -= 1 }
                        }
                    }
                    self.revision += 1
                }
                if advance {
                    self.updateOrder()
                    if self.entriesRemaining > 1 || self.repeatMode == "all" { self.move(1) }
                    else { self.ended = true; self.pause() }
                } else {
                    self.emitPlayback()
                    self.loadLinkPageIfNeeded()
                }
            }
        }
    }

    private func move(_ delta: Int) {
        guard !queue.isEmpty else { return }
        updateOrder()
        if delta > 0 && entriesRemaining == 1 && linkCursor != nil {
            advanceFrom = generation
            loadLinkPageIfNeeded()
            return
        }
        if shuffle {
            guard let target = randomOrder.neighbor(delta, wrap: repeatMode == "all") else { return }
            index = target
            select(at: 0, play: true)
            return
        }
        let next = index + (delta < 0 ? -1 : 1)
        if queue.indices.contains(next) {
            index = next
        } else if repeatMode == "all" {
            index = next < 0 ? queue.count - 1 : 0
        } else {
            return
        }
        select(at: 0, play: true)
    }

    private func complete() {
        guard playingIntent, pendingSeek == nil else { return }
        if let loop { restartLoop(loop, play: true); return }
        updateOrder()
        if sleepMinutes == -1 || selected?.broadcast != nil {
            if sleepMinutes == -1 { installSleep(0) }
            ended = true
            pause()
        } else if repeatMode == "one" { select(at: 0, play: true) }
        else if entriesRemaining > 1 || linkCursor != nil || repeatMode == "all" { move(1) }
        else { ended = true; pause() }
    }

    private func installSleep(_ minutes: Int) {
        sleep?.invalidate()
        sleepMinutes = minutes
        sleep = minutes > 0 ? Timer.scheduledTimer(withTimeInterval: Double(minutes) * 60, repeats: false) { [weak self] _ in
            self?.installSleep(0)
            self?.pause()
        } : nil
        publish()
    }

    private func fail(_ value: String) {
        audioPolicy.cancel()
        if let entry = selected { pendingPosition = position(entry) }
        issue = value
        playingIntent = false
        pendingSeek = nil
        waitingToStart = false
        waitingForDsp = false
        dsp.clear()
        player.pause()
        publish()
        try? AVAudioSession.sharedInstance().setActive(false, options: [.notifyOthersOnDeactivation])
    }

    private func installCommands() {
        let center = MPRemoteCommandCenter.shared()
        func add(_ action: MPRemoteCommand, _ apply: @escaping (LocalAudioFiles, MPRemoteCommandEvent) -> Void) {
            let token = action.addTarget { [weak self] event in
                DispatchQueue.main.async { if let self { apply(self, event) } }
                return .success
            }
            commands.append((action, token))
        }
        add(center.playCommand) { host, _ in if !host.playingIntent { host.toggle() } }
        add(center.pauseCommand) { host, _ in host.pause() }
        add(center.togglePlayPauseCommand) { host, _ in host.toggle() }
        add(center.nextTrackCommand) { host, _ in host.move(1) }
        add(center.previousTrackCommand) { host, _ in host.move(-1) }
        add(center.changePlaybackPositionCommand) { host, event in
            if let value = event as? MPChangePlaybackPositionCommandEvent { host.seek(value.positionTime) }
        }
    }

    private func publish() {
        if playingIntent, player.timeControlStatus == .playing, let row = selected,
           row.url.isFileURL, let recent = catalog.played(row.id) {
            files.sink?(["recent": recent])
        }
        updateNowPlaying()
        persist()
        emitPlayback()
    }

    private func updateNowPlaying() {
        updateOrder()
        let commands = MPRemoteCommandCenter.shared()
        let wrap = repeatMode == "all" && queue.count > 1
        commands.nextTrackCommand.isEnabled = selected != nil && (entriesRemaining > 1 || linkCursor != nil || wrap)
        commands.previousTrackCommand.isEnabled = selected != nil && ((shuffle ? randomOrder.position : index) > 0 || wrap)
        commands.changePlaybackPositionCommand.isEnabled = selected.map { duration($0) > 0 } ?? false
        if let entry = selected {
            var info: [String: Any] = [
                MPMediaItemPropertyTitle: entry.title, MPMediaItemPropertyArtist: entry.artist,
                MPMediaItemPropertyAlbumTitle: entry.album, MPMediaItemPropertyPlaybackDuration: duration(entry),
                MPNowPlayingInfoPropertyElapsedPlaybackTime: position(entry),
                MPNowPlayingInfoPropertyPlaybackRate: player.timeControlStatus == .playing ? playbackRate : 0,
                MPNowPlayingInfoPropertyPlaybackQueueIndex: shuffle ? randomOrder.position : index,
                MPNowPlayingInfoPropertyPlaybackQueueCount: queue.count,
                MPNowPlayingInfoPropertyDefaultPlaybackRate: playbackRate,
            ]
            if entry.broadcast?.live == true {
                info[MPNowPlayingInfoPropertyIsLiveStream] = true
                info.removeValue(forKey: MPMediaItemPropertyPlaybackDuration)
            }
            info[MPMediaItemPropertyArtwork] = nowPlayingArtwork
            MPNowPlayingInfoCenter.default().nowPlayingInfo = info
        } else {
            MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
        }
    }

    private func persist(force: Bool = false) {
        lastCheckpoint = ProcessInfo.processInfo.systemUptime
        guard let entry = selected else { return }
        if let audio = entry.broadcast {
            guard !audio.live, issue == nil, !waitingToStart else { return }
            let pos = ms(position(entry))
            if let last = lastEpisode, last.id == entry.id, last.played == ended,
               ended || abs(last.position - pos) < (playingIntent && !force ? 15000 : 1000) { return }
            guard ended || pos > 0 else { return }
            lastEpisode = (entry.id, pos, ended)
            broadcasts.checkpoint(entry.id, position: pos, played: ended)
            return
        }
        guard entry.url.isFileURL else { return }
        if savedQueueRevision != revision {
            defaults.set(queue.filter { $0.url.isFileURL }.map(\.id), forKey: "echo.audioFiles.queue")
            savedQueueRevision = revision
        }
        if savedSelection != (revision, index) {
            let offset = queue.prefix(index).filter { $0.url.isFileURL }.count
            defaults.set(entry.id, forKey: "echo.audioFiles.selection")
            defaults.set(offset, forKey: "echo.audioFiles.selectionIndex")
            savedSelection = (revision, index)
        }
        defaults.set(ended ? 0 : position(entry), forKey: "echo.audioFiles.position")
    }

    private func emitCatalog() { files.sink?(catalog.state()) }

    private func emitPlayback() {
        updateOrder()
        let entry = selected
        let wraps = repeatMode == "all" && queue.count > 1
        var data: [String: Any] = [
            "queueRevision": revision, "queueIndex": index, "repeat": repeatMode, "shuffle": shuffle,
            "playing": player.timeControlStatus == .playing, "buffering": playingIntent && player.timeControlStatus != .playing && !ended,
            "ended": ended, "positionMs": entry.map { ms(position($0)) } ?? 0, "durationMs": entry.map { ms(duration($0)) } ?? 0,
            "speed": Double(playbackRate), "hasNext": index + 1 < queue.count || linkCursor != nil || wraps, "hasPrevious": index > 0 || wraps,
            "exclusive": false, "output": "system", "sleepTimerMinutes": sleepMinutes, "nightcore": nightcore,
        ]
        if let entry {
            data["trackId"] = entry.id; data["title"] = entry.title; data["artist"] = entry.artist; data["album"] = entry.album
            data["linkTrackId"] = entry.linkId; data["linkSourceKey"] = entry.source
            data["hasArtwork"] = entry.hasArtwork
            data["decoderName"] = "AVPlayer"
            data["artworkUrl"] = entry.broadcast?.artwork
            if let row = catalog.track(entry.id) {
                data["sourceSampleRateHz"] = row.sampleRateHz
                data["sourceMetadataReady"] = row.codec != nil
                data["sourceMimeType"] = row.sourceMimeType
                data["localTagsUpdated"] = true
                data["tagTrackNumber"] = row.trackNumber ?? row.cueNumber
                data["tagDiscNumber"] = row.discNumber
                data["tagYear"] = row.year
            }
        }
        if shuffle, entry != nil {
            let next = randomOrder.neighbor(1, wrap: wraps && linkCursor == nil)
            let previous = randomOrder.neighbor(-1, wrap: wraps)
            data["shuffleRevision"] = randomOrder.revision
            data["hasNext"] = next != nil || linkCursor != nil
            data["hasPrevious"] = previous != nil
            if let previous { data["previousTitle"] = queue[previous].title }
            if let next {
                let item = queue[next]
                data["shuffledNextIndex"] = next
                data["shuffledNext"] = ["id": item.id, "title": item.title, "artist": item.artist,
                                        "album": item.album, "durationMs": item.durationMs] as [String: Any]
            }
        }
        if entry != nil, !shuffle, repeatMode != "one" {
            let remaining = repeatMode == "all" && linkCursor == nil ? queue.count - 1 : queue.count - index - 1
            data["upcoming"] = (0..<min(8, remaining)).map { offset in
                let item = queue[(index + offset + 1) % queue.count]
                return ["id": item.id, "title": item.title, "artist": item.artist]
            }
        }
        data["abLoop"] = loop?.wire
        data["error"] = issue
        data.merge(dsp.wire(playing: player.timeControlStatus == .playing)) { _, new in new }
        data.merge(routeInfo) { _, new in new }
        if player.timeControlStatus == .playing {
            let rate = AVAudioSession.sharedInstance().sampleRate
            if rate.isFinite, (8000...384000).contains(rate) { data["sampleRateHz"] = Int(rate) }
        }
        transport.sink?(data)
    }

    private func position(_ entry: Entry) -> Double {
        guard player.currentItem != nil, pendingSeek == nil, issue == nil else { return pendingPosition }
        let value = player.currentTime().seconds - entry.start
        return value.isFinite ? max(0, value) : pendingPosition
    }

    private func duration(_ entry: Entry) -> Double {
        if entry.broadcast?.live == true { return 0 }
        if let end = entry.end { return end - entry.start }
        let value = player.currentItem?.duration.seconds ?? 0
        if value.isFinite && value > entry.start { return value - entry.start }
        return Double(entry.durationMs) / 1_000
    }

    private func stamp(_ second: Double) -> CMTime { CMTime(seconds: second, preferredTimescale: 1_000_000) }
    private func ms(_ seconds: Double) -> Int { Int(min(max(0, seconds.isFinite ? seconds : 0), 1_000_000_000) * 1_000) }
    private func number(_ value: Any?, defaultValue: Double = 0) -> Double {
        guard let number = (value as? NSNumber)?.doubleValue, number.isFinite, abs(number) < 1_000_000_000_000 else { return defaultValue }
        return number
    }

    private func pickerPresenter() -> UIViewController? {
        guard picking == nil, !fileActions.busy else { return nil }
        let windows = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
            .filter { $0.activationState == .foregroundActive }.flatMap { $0.windows }
        var presenter = windows.first(where: { $0.isKeyWindow })?.rootViewController
        while let next = presenter?.presentedViewController { presenter = next }
        return presenter
    }

    private func exportDocument(name: String, text: String, result: @escaping FlutterResult) {
        guard let presenter = pickerPresenter() else { return result(error("iosAudioFilesPicker")) }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let document = folder.appendingPathComponent(name)
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try text.write(to: document, atomically: true, encoding: .utf8)
        } catch {
            try? FileManager.default.removeItem(at: folder)
            return result(self.error("iosAudioFilesPicker"))
        }
        exportingPlaylist = folder
        let picker = UIDocumentPickerViewController(forExporting: [document], asCopy: true)
        picking = result
        picker.delegate = self
        presenter.present(picker, animated: true)
    }

    private func openPlaylistPicker(_ result: @escaping FlutterResult, export id: String? = nil) {
        guard picking == nil, let presenter = pickerPresenter() else { return result(error("iosAudioFilesPicker")) }
        let picker: UIDocumentPickerViewController
        if let id {
            guard let (name, text) = catalog.exportPlaylist(id) else { return result(error("iosPlaylistChanged")) }
            let safe = name.components(separatedBy: CharacterSet(charactersIn: "/\\:\n\r")).joined(separator: "_")
            return exportDocument(name: safe + ".m3u8", text: text, result: result)
        } else {
            importingPlaylist = true
            let types = ["m3u8", "m3u"].compactMap { UTType(filenameExtension: $0) }
            picker = UIDocumentPickerViewController(forOpeningContentTypes: types + [.plainText], asCopy: false)
        }
        picking = result
        picker.delegate = self
        presenter.present(picker, animated: true)
    }

    private func openPicker(_ result: @escaping FlutterResult, folder: Bool = false, relinking track: IosMusicTrack? = nil,
                            attachingLyricsTo lyricTrack: IosMusicTrack? = nil) {
        guard picking == nil, let presenter = pickerPresenter() else { return result(error("iosAudioFilesPicker")) }
        let lyricTypes: [UTType] = [.plainText, .xml, .json] + IosLocalLyrics.extensions.sorted().compactMap {
            UTType(filenameExtension: $0) ?? UTType(filenameExtension: $0, conformingTo: .data)
        }
        let extraTypes = (["cue"] + IosCueFiles.extraAudio).compactMap { UTType(filenameExtension: $0, conformingTo: .data) }
        let types: [UTType] = lyricTrack != nil ? lyricTypes : track == nil ? [.audio] + extraTypes + lyricTypes : [.audio]
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: folder ? [.folder] : types, asCopy: false)
        picker.allowsMultipleSelection = !folder && track == nil && lyricTrack == nil
        picker.delegate = self
        picking = result
        relinking = track
        importingFolder = folder
        attachingLyrics = lyricTrack
        presenter.present(picker, animated: true)
    }

    func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
        picking?(nil)
        picking = nil
        relinking = nil
        attachingLyrics = nil
        importingPlaylist = false
        importingFolder = false
        if let folder = exportingPlaylist { try? FileManager.default.removeItem(at: folder) }
        exportingPlaylist = nil
    }

    func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
        if let folder = exportingPlaylist {
            exportingPlaylist = nil
            try? FileManager.default.removeItem(at: folder)
            picking?(!urls.isEmpty)
            picking = nil
            return
        }
        if importingPlaylist {
            importingPlaylist = false
            imports.async { [weak self] in
                let document: [String: String]? = urls.first.flatMap { url in
                    guard ["m3u8", "m3u"].contains(url.pathExtension.lowercased()) else { return nil }
                    let access = url.startAccessingSecurityScopedResource()
                    defer { if access { url.stopAccessingSecurityScopedResource() } }
                    guard let file = try? FileHandle(forReadingFrom: url) else { return nil }
                    defer { try? file.close() }
                    let limit = 16 * 1024 * 1024
                    guard let bytes = try? file.read(upToCount: limit + 1), bytes.count <= limit,
                          let text = String(data: bytes, encoding: .utf8) ?? String(data: bytes, encoding: .windowsCP1252) else { return nil }
                    return ["name": url.deletingPathExtension().lastPathComponent, "text": text]
                }
                DispatchQueue.main.async {
                    guard let self else { return }
                    defer { self.picking = nil }
                    if let document { self.picking?(document) }
                    else { self.picking?(self.error("iosAudioFilesImport")) }
                }
            }
            return
        }
        let target = catalog.directory
        if let track = attachingLyrics {
            let whole = attachingWholeLyrics
            imports.async { [weak self] in
                let saved = urls.first.map { IosLocalLyrics.save($0, for: track.id, in: target, selected: true, whole: whole) } ?? false
                DispatchQueue.main.async {
                    guard let self else { return }
                    defer { self.picking = nil; self.attachingLyrics = nil }
                    if saved {
                        self.emitCatalog()
                        self.picking?(true)
                    } else {
                        self.picking?(self.error("iosAudioFilesLyrics"))
                    }
                }
            }
            return
        }
        let repair = relinking
        let folder = importingFolder
        let existing = folder ? catalog.tracks : []
        importingFolder = false
        imports.async { [weak self] in
            let items: [IosMusicTrack]
            if urls.count > IosFolderImport.selectionLimit {
                DispatchQueue.main.async {
                    self?.picking?(self?.error("iosImportLimit"))
                    self?.picking = nil
                }
                return
            } else if folder, let root = urls.first {
                do {
                    items = try IosCueFiles.importFolder(root, into: target, existing: existing)
                } catch {
                    let code = error as? IosFolderImport.Failure == .limit ? "iosImportLimit" : "iosAudioFilesImport"
                    DispatchQueue.main.async {
                        self?.picking?(self?.error(code))
                        self?.picking = nil
                    }
                    return
                }
            } else if let repair {
                items = urls.first.flatMap {
                    IosMusicCatalog.copyAudio($0, into: target, id: repair.id, title: repair.title)
                }.map { [$0] } ?? []
            } else {
                items = IosMusicCatalog.importAudio(urls, into: target)
            }
            DispatchQueue.main.async {
                guard let self else { return }
                defer { self.picking = nil; self.relinking = nil }
                if repair != nil {
                    guard let item = items.first else {
                        self.picking?(self.error("iosAudioFilesImport"))
                        return
                    }
                    guard self.catalog.relink(item) else {
                        try? FileManager.default.removeItem(at: target.appendingPathComponent(item.file))
                        self.picking?(self.error("iosAudioFilesMissing"))
                        return
                    }
                    self.queue = self.queue.map { entry in
                        guard entry.linkId == nil, entry.id == item.id else { return entry }
                        var repaired = self.localEntry(item)
                        repaired.occurrence = entry.occurrence
                        return repaired
                    }
                    self.revision += 1
                    if self.selected?.id == item.id, self.selected?.linkId == nil {
                        self.select(at: self.pendingPosition, play: self.playingIntent)
                    }
                } else {
                    self.catalog.append(items)
                }
                self.emitCatalog()
                if items.isEmpty && !urls.isEmpty && !folder { self.picking?(self.error("iosAudioFilesImport")) }
                else { self.picking?(items.count) }
            }
        }
    }
}

private extension URL {
    var originKey: String { (scheme ?? "") + "|" + (host ?? "") + "|" + String(port ?? (scheme == "https" ? 443 : 80)) }
}
