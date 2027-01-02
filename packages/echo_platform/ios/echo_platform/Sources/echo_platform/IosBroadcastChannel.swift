import Flutter
import Foundation

/// A single store and progress stream shared by the Link hub, the player,
/// and the dedicated radio and podcast screens.
final class IosBroadcastChannel: NSObject, FlutterStreamHandler {
    private var sink: FlutterEventSink?
    private let store = IosBroadcastStore(
        root: FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("EchoBroadcast", isDirectory: true),
        directory: IosBroadcastDirectory(read: IosBroadcastRequest.read)
    )

    func register(_ messenger: FlutterBinaryMessenger) {
        FlutterMethodChannel(name: "app.echo.platform/broadcast", binaryMessenger: messenger)
            .setMethodCallHandler(handle)
        FlutterEventChannel(name: "app.echo.platform/broadcast/progress", binaryMessenger: messenger)
            .setStreamHandler(self)
    }

    private func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
        let args = call.arguments as? [String: Any] ?? [:]
        let method = call.method
        Task { @MainActor in
            do {
                let data = try await store.dispatch(method, args: args)
                result(data)
                if method == "markPlayed" { sink?(true) }
            } catch { result(Self.failure(error)) }
        }
    }

    func episode(_ args: [String: Any], result: @escaping FlutterResult,
                 start: @escaping (IosBroadcastAudio) -> Bool) {
        let id = args["id"] as? String ?? ""
        let restart = args["restart"] as? Bool == true
        Task { @MainActor in
            do {
                let audio = try await store.audio(id, restart: restart)
                guard start(audio) else { throw IosBroadcastError.changed }
                result(nil)
            } catch { result(Self.failure(error)) }
        }
    }

    private var lastWrite: Task<Void, Never>?
    func checkpoint(_ id: String, position: Int, played: Bool) {
        let previous = lastWrite
        lastWrite = Task { @MainActor [weak self] in
            await previous?.value
            guard let self else { return }
            do {
                try await store.checkpoint(id, position: position, played: played)
                sink?(true)
            } catch {
                // Unfollowing the active show must not recreate its files.
            }
        }
    }

    private static func failure(_ error: Error) -> FlutterError {
        FlutterError(code: (error as? IosBroadcastError ?? .storage).rawValue,
                     message: "Broadcast unavailable", details: nil)
    }

    func onListen(withArguments arguments: Any?, eventSink events: @escaping FlutterEventSink) -> FlutterError? {
        sink = events
        return nil
    }

    func onCancel(withArguments arguments: Any?) -> FlutterError? {
        sink = nil
        return nil
    }
}
