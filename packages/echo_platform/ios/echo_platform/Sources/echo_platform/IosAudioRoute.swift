import AVFoundation
import CryptoKit

/// Stable Dart route categories, independent of AVAudioSession port strings.
enum IosAudioRoute {
    static func kind(_ port: AVAudioSession.Port) -> String {
        switch port {
        case .bluetoothA2DP, .bluetoothHFP, .bluetoothLE: return "bluetooth"
        case .headphones, .lineOut: return "wired"
        case .usbAudio: return "usb"
        case .builtInSpeaker: return "speaker"
        case .builtInReceiver: return "system"
        default: return "other"
        }
    }

    static func isExternal(_ route: AVAudioSessionRouteDescription?) -> Bool {
        route?.outputs.contains { $0.portType != .builtInSpeaker && $0.portType != .builtInReceiver } == true
    }

    static func snapshot() -> [String: Any] {
        guard let port = AVAudioSession.sharedInstance().currentRoute.outputs.first else { return [:] }
        var data: [String: Any] = ["audioRouteName": port.portName, "audioRouteKind": kind(port.portType)]
        if !port.uid.isEmpty {
            data["audioRouteKey"] = SHA256.hash(data: Data(port.uid.utf8)).prefix(16)
                .map { String(format: "%02x", $0) }.joined()
        }
        return data
    }
}
