import Flutter
import UIKit
import UniformTypeIdentifiers

/// UIScene can receive a cold-start URL before Dart subscribes. Keep one
/// ephemeral link in memory and let the regular Flutter confirmation handle it.
final class IosIncomingLinks: NSObject, FlutterSceneLifeCycleDelegate, FlutterStreamHandler {
    private var pending: String?
    private var sink: FlutterEventSink?
    private let open: ([URL]) -> Bool

    init(open: @escaping ([URL]) -> Bool) {
        self.open = open
        super.init()
    }

    func scene(_ scene: UIScene, willConnectTo session: UISceneSession,
               options connectionOptions: UIScene.ConnectionOptions?) -> Bool {
        accept(connectionOptions?.urlContexts ?? [])
    }

    func scene(_ scene: UIScene, openURLContexts contexts: Set<UIOpenURLContext>) -> Bool {
        accept(contexts)
    }

    private func accept(_ contexts: Set<UIOpenURLContext>) -> Bool {
        guard let url = contexts.first(where: { Self.isPairing($0.url) })?.url else {
            guard (1...50).contains(contexts.count) else { return false }
            let files = contexts.map(\.url).filter { file in
                file.isFileURL && (file.host?.isEmpty != false || file.host == "localhost") &&
                    UTType(filenameExtension: file.pathExtension)?.conforms(to: .audio) == true
            }
            return !files.isEmpty && open(files.sorted {
                $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending
            })
        }
        if let sink { sink(url.absoluteString) }
        else { pending = url.absoluteString }
        return true
    }

    static func isPairing(_ url: URL) -> Bool {
        url.absoluteString.utf8.count <= 8192 && url.scheme == "echo" && url.host == "pair" &&
            url.user == nil && url.password == nil && url.port == nil &&
            url.path.isEmpty && url.fragment == nil && url.query != nil
    }

    func onListen(withArguments arguments: Any?, eventSink events: @escaping FlutterEventSink) -> FlutterError? {
        sink = events
        if let pending {
            self.pending = nil
            events(pending)
        }
        return nil
    }

    func onCancel(withArguments arguments: Any?) -> FlutterError? {
        sink = nil
        pending = nil
        return nil
    }
}
