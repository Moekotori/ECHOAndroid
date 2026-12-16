import AVFoundation
import EchoAudioDSP
import Foundation

/// The AVPlayer queue owns one mix per item. Live controls update the PCM tap without replacing the item.
final class IosPlaybackDsp {
    private final class Source {
        let settings: OpaquePointer
        let local: Bool
        var scanned = false
        var tagsScanned = false
        var startupExpired = false
        var hasMix = false
        var tags = IosReplayGain()
        var replayGainDb: Float?
        var submittedRevision: UInt32 = 0
        var wasPlaying = false
        var renderSerial: UInt32 = 0
        var lastPCMAt = ProcessInfo.processInfo.systemUptime

        init?(local: Bool) {
            guard let settings = echo_pcm_settings_create() else { return nil }
            self.settings = settings
            self.local = local
        }

        deinit { echo_pcm_settings_release(settings) }
    }

    private var source: Source?
    private var loadMix: Task<Void, Never>?
    private var loadTags: Task<Void, Never>?
    private var deadline: Task<Void, Never>?
    private var controls = IosDspControls()

    /// Keep local startup bounded, including files with unreadable metadata.
    var waitingForLocalProcessing: Bool {
        guard let source, source.local, controls.requested, !source.startupExpired else { return false }
        return !source.scanned || (source.hasMix && controls.replayGain != "off" && !source.tagsScanned)
    }

    func clear() {
        loadMix?.cancel()
        loadTags?.cancel()
        deadline?.cancel()
        source = nil
    }

    func attach(to item: AVPlayerItem, url: URL, changed: @escaping () -> Void) {
        clear()
        guard let next = Source(local: url.isFileURL) else { return }
        source = next
        publish()
        let asset = item.asset
        loadMix = Task { @MainActor [weak self, weak next, weak item] in
            let tracks = (try? await asset.loadTracks(withMediaType: .audio)) ?? []
            guard !Task.isCancelled, let self, let next, self.source === next, let item else { return }
            if let mix = EchoMakeAudioMix(Array(tracks.prefix(8)), next.settings) {
                item.audioMix = mix
                next.hasMix = true
            }
            next.scanned = true
            changed()
        }
        loadTags = Task { @MainActor [weak self, weak next] in
            let tags = await IosReplayGain.read(asset: asset, url: url)
            guard !Task.isCancelled, let self, let next, self.source === next else { return }
            next.tags = tags
            next.tagsScanned = true
            self.publish()
            changed()
        }
        if next.local {
            deadline = Task { @MainActor [weak self, weak next] in
                try? await Task.sleep(nanoseconds: 400_000_000)
                guard !Task.isCancelled, let self, let next, self.source === next else { return }
                next.startupExpired = true
                changed()
            }
        }
    }

    func configure(_ args: [String: Any]) -> Bool {
        guard let next = IosDspControls(args) else { return false }
        controls = next
        publish()
        return true
    }

    func wire(playing: Bool) -> [String: Any] {
        guard let source else { return [:] }
        let rate = echo_pcm_observed_rate(source.settings)
        let serial = echo_pcm_render_serial(source.settings)
        let now = ProcessInfo.processInfo.systemUptime
        if serial != source.renderSerial || (playing && !source.wasPlaying) {
            source.lastPCMAt = now
            source.renderSerial = serial
        }
        source.wasPlaying = playing
        let unsupported = rate < 0 || (source.scanned && !source.hasMix) ||
            (playing && now - source.lastPCMAt > 3)
        var data: [String: Any] = [:]
        if rate > 0 && !unsupported {
            data["dspSampleRateHz"] = Int(rate)
            data["dspChannels"] = Int(echo_pcm_observed_channels(source.settings))
        }
        if unsupported {
            data["dspState"] = "unavailable"
        } else if rate <= 0 || source.submittedRevision != echo_pcm_applied_revision(source.settings) {
            data["dspState"] = "pending"
        } else if echo_pcm_observed_processing(source.settings) != 0 {
            data["dspState"] = "processing"
            if let gain = source.replayGainDb { data["dspReplayGainDb"] = Double(gain) }
        } else {
            data["dspState"] = "idle"
        }
        return data
    }

    private func publish() {
        guard let source else { return }
        var config = controls.pcm
        source.replayGainDb = nil
        if controls.replayGain != "off" {
            let tag = source.tags.gain(mode: controls.replayGain)
            let adjustment = (tag ?? 0) + controls.replayPreamp
            config.gainDb += adjustment
            if tag != nil || adjustment != 0 { source.replayGainDb = adjustment }
        }
        config.gainDb = max(-120, min(30, config.gainDb))
        source.submittedRevision = echo_pcm_publish(source.settings, &config)
    }
}

private struct IosDspControls {
    var pcm = EchoPCMConfig()
    var replayGain = "off"
    var replayPreamp: Float = 0

    init() {}

    var requested: Bool {
        replayGain != "off" || pcm.bandCount > 0 || pcm.gainDb != 0 || pcm.balance != 0 ||
            pcm.route != 0 || pcm.swap != 0 || pcm.leftGainDb != 0 || pcm.rightGainDb != 0 ||
            pcm.invertLeft != 0 || pcm.invertRight != 0 || pcm.leftDelayMs != 0 ||
            pcm.rightDelayMs != 0 || pcm.crossfeed != 0 || pcm.compressor != 0 || pcm.ceilingDb != 0
    }

    init?(_ args: [String: Any]) {
        guard let enabled = args["enabled"] as? Bool,
              let gains = args["gainsDb"] as? [NSNumber], gains.count == 10,
              let replay = args["replayGain"] as? String,
              ["off", "auto", "track", "album"].contains(replay) else { return nil }
        if enabled {
            pcm.gainDb += number(args["preampDb"], -12...0)
            if let rows = args["parametricBands"] as? [[String: Any]] {
                for band in rows.prefix(31) { add(band, typedBy: "type") }
            } else {
                let frequencies: [Float] = [31, 62, 125, 250, 500, 1000, 2000, 4000, 8000, 16000]
                for (hz, gain) in zip(frequencies, gains) {
                    echo_pcm_config_add(&pcm, 0, -1, hz, number(gain, -12...12), 1.4142135)
                }
            }
        }

        if args["headphoneProfile"] is String {
            guard let text = args["headphoneConfiguration"] as? String,
                  text.utf8.count <= 16_384,
                  let json = try? JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any],
                  let bands = json["bands"] as? [[String: Any]], !bands.isEmpty, bands.count <= 32 else { return nil }
            pcm.gainDb += number(json["preampDb"], -60...24)
            for band in bands { add(band, typedBy: "type") }
        }

        if let tuning = args["mseb"] as? [NSNumber], tuning.count == 10 {
            mseb(tuning)
        }
        if let routing = args["channelRouting"] as? [String: Any], routing["enabled"] as? Bool != false {
            pcm.balance = number(args["balance"], -1...1)
            pcm.swap = routing["swap"] as? Bool == true ? 1 : 0
            pcm.constantPower = routing["constantPower"] as? Bool == false ? 0 : 1
            pcm.route = ["sum": 1, "left": 2, "right": 3][routing["mode"] as? String ?? ""] ?? 0
            applyChannel(routing["left"], channel: 0)
            applyChannel(routing["right"], channel: 1)
        } else if args["channelRouting"] == nil {
            pcm.balance = number(args["balance"], -1...1)
            pcm.constantPower = 1
        }

        replayGain = replay
        if let loudness = args["loudness"] as? [String: Any] {
            let volume = number(loudness["volumeDb"], -60...0)
            pcm.gainDb += volume
            replayPreamp = number(loudness["replayGainPreampDb"], -12...6)
            if let compensation = loudness["compensation"] as? [String: Any] {
                let reference = number(compensation["referenceDb"], -30...0)
                let strength = min(1, max(0, (reference - volume) / 24))
                echo_pcm_config_add(&pcm, 1, -1, 120, strength * number(compensation["bassDb"], 0...12), 0.707)
                echo_pcm_config_add(&pcm, 2, -1, 4500, strength * number(compensation["trebleDb"], 0...6), 0.707)
            }
        }
        if args["limiter"] as? Bool == true {
            pcm.ceilingDb = number(args["limiterCeilingDb"], -6 ... -0.1, default: -1)
        }
        pcm.compressor = ["gentle": 1, "night": 2][args["compressor"] as? String ?? ""] ?? 0
        if args["stereoEffect"] as? String == "crossfeed" {
            pcm.crossfeed = number(args["crossfeedAmount"], 0...0.6)
        }
    }

    private mutating func add(_ row: [String: Any], typedBy key: String) {
        let types: [String: Int32] = [
            "PK": 0, "peak_dip": 0, "LS": 1, "low_shelf": 1, "HS": 2,
            "high_shelf": 2, "low_pass": 3, "high_pass": 4, "band_stop": 5, "band_pass": 6,
        ]
        guard let name = row[key] as? String, let type = types[name],
              let hz = row["frequencyHz"] as? NSNumber else { return }
        let gain = number(row["gainDb"], -60...30)
        let q = number(row["q"], 0.1...24, default: 0.707)
        let slope = number(row["slope"], 6...48, default: 12)
        if (type == 3 || type == 4) && slope != 12 {
            let poles = max(1, Int((slope / 6).rounded()))
            for index in 0..<(poles / 2) {
                let q = Float(1 / (2 * cos(Double(2 * index + 1) * .pi / Double(2 * poles))))
                echo_pcm_config_add(&pcm, type, -1, number(hz, 1...20000), gain, q)
            }
            if poles % 2 != 0 {
                echo_pcm_config_add(&pcm, type == 3 ? 7 : 8, -1, number(hz, 1...20000), gain, q)
            }
        } else {
            echo_pcm_config_add(&pcm, type, -1, number(hz, 1...20000), gain, q)
        }
    }

    private mutating func mseb(_ values: [NSNumber]) {
        let bands: [(Int, Int32, Float, Float, Float)] = [
            (0, 1, 350, 3, 0.707), (0, 2, 4000, -3, 0.707),
            (1, 1, 70, 6, 0.707), (2, 0, 110, 4, 0.9), (3, 0, 250, 3, 0.65),
            (4, 0, 1200, 4, 0.65), (5, 0, 3000, 3, 1.5), (6, 0, 5800, 4.5, 2),
            (7, 0, 9200, 4.5, 2), (8, 0, 7500, 3, 0.45), (9, 2, 10000, 4, 0.707),
        ]
        for (index, kind, hz, db, q) in bands {
            let value = number(values[index], -100...100)
            if abs(value) >= 0.5 {
                echo_pcm_config_add(&pcm, kind, -1, hz, value / 100 * db, q)
            }
        }
    }

    private mutating func applyChannel(_ value: Any?, channel: Int32) {
        guard let side = value as? [String: Any] else { return }
        let gain = number(side["gainDb"], -12...6)
        let delay = number(side["delayMs"], 0...10)
        let inverted: Int32 = side["invert"] as? Bool == true ? 1 : 0
        if channel == 0 {
            pcm.leftGainDb = gain; pcm.leftDelayMs = delay; pcm.invertLeft = inverted
        } else {
            pcm.rightGainDb = gain; pcm.rightDelayMs = delay; pcm.invertRight = inverted
        }
        if let tone = side["toneDb"] as? [NSNumber], tone.count == 3 {
            for (index, kind, hz) in [(0, Int32(1), Float(160)), (1, 0, 1000), (2, 2, 4000)] {
                echo_pcm_config_add(&pcm, kind, channel, hz, number(tone[index], -6...3), 0.707)
            }
        }
    }

    private func number(_ value: Any?, _ range: ClosedRange<Float>, default fallback: Float = 0) -> Float {
        guard let value = (value as? NSNumber)?.floatValue, value.isFinite else { return fallback }
        return min(range.upperBound, max(range.lowerBound, value))
    }
}
