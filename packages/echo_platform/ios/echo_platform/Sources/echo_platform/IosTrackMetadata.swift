import AVFoundation
import AudioToolbox

/// Read the encoded source format off the main thread. The output route's
/// sample rate may differ, especially on Bluetooth or when a DSP tap is active.
enum IosTrackMetadata {
    private static let textKeys: Set<String> = [
        "TRCK", "TRACKNUMBER", "TPOS", "DISCNUMBER", "TYER", "TDRC", "DATE", "YEAR",
        "©DAY", "TCOM", "COMPOSER", "©WRT"
    ]

    static func fill(_ row: inout IosMusicTrack, from url: URL, asset: AVURLAsset) {
        row.sizeBytes = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize
        if let input = try? AVAudioFile(forReading: url) {
            let format = input.fileFormat.streamDescription.pointee
            if format.mSampleRate.isFinite, (1...1_000_000).contains(format.mSampleRate) {
                row.sampleRateHz = Int(format.mSampleRate.rounded())
            }
            if format.mChannelsPerFrame > 0 { row.channelCount = Int(format.mChannelsPerFrame) }
            if format.mBitsPerChannel > 0 { row.bitsPerChannel = Int(format.mBitsPerChannel) }
            switch format.mFormatID {
            case kAudioFormatMPEGLayer3: row.codec = "MP3"
            case kAudioFormatAppleLossless:
                row.codec = "ALAC"
                switch format.mFormatFlags {
                case 1: row.bitsPerChannel = 16
                case 2: row.bitsPerChannel = 20
                case 3: row.bitsPerChannel = 24
                case 4: row.bitsPerChannel = 32
                default: break
                }
            case kAudioFormatLinearPCM: row.codec = "PCM"
            case kAudioFormatFLAC: row.codec = "FLAC"
            case kAudioFormatMPEG4AAC, kAudioFormatMPEG4AAC_HE, kAudioFormatMPEG4AAC_HE_V2: row.codec = "AAC"
            default: break
            }
        }
        if row.codec == nil {
            let ext = url.pathExtension.uppercased()
            row.codec = ["FLAC", "MP3", "AAC", "ALAC"].contains(ext) ? ext : ""
        }
        for item in asset.metadata {
            guard let key = (item.key as? String)?.uppercased(), textKeys.contains(key),
                  let text = item.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !text.isEmpty else { continue }
            let n = Int(text.prefix(4).prefix { $0.isNumber })
            switch key {
            case "TRCK", "TRACKNUMBER": row.trackNumber = row.trackNumber ?? n
            case "TPOS", "DISCNUMBER": row.discNumber = row.discNumber ?? n
            case "TYER", "TDRC", "DATE", "YEAR", "©DAY":
                if let n, (1000...9999).contains(n) { row.year = row.year ?? n }
            case "TCOM", "COMPOSER", "©WRT": row.composer = String(text.prefix(512))
            default: break
            }
        }
    }
}
