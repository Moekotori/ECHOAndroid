import Flutter
import Foundation
import UIKit

public final class EchoLinkPlugin: NSObject, FlutterPlugin {
    public static func register(with registrar: FlutterPluginRegistrar) {
        let messenger = registrar.messenger()
        let audio = LocalAudioFiles.register(messenger)
        registrar.register(IosRoutePickerFactory(), withId: "app.echo.platform/route-picker")
        let links = IosIncomingLinks(open: audio.offerDocuments)
        registrar.addSceneDelegate(links)
        FlutterEventChannel(name: "app.echo.platform/link/pairing", binaryMessenger: messenger)
            .setStreamHandler(links)
        let credentials = FlutterMethodChannel(name: "app.echo.platform/link", binaryMessenger: messenger)
        registrar.addMethodCallDelegate(EchoLinkPlugin(), channel: credentials)
        FlutterEventChannel(name: "app.echo.platform/link/discovery", binaryMessenger: messenger)
            .setStreamHandler(LinkDiscovery())
        FlutterMethodChannel(name: "app.echo.platform/links", binaryMessenger: messenger)
            .setMethodCallHandler(openExternalLink)
    }

    private static func openExternalLink(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
        guard call.method == "open" else { return result(FlutterMethodNotImplemented) }
        guard let text = (call.arguments as? [String: Any])?["url"] as? String,
              let url = URL(string: text),
              url.scheme == "https" || url.scheme == "http" else { return result(false) }
        UIApplication.shared.open(url) { result($0) }
    }

    private let storageQueue = DispatchQueue(label: "app.echo.platform.link.credentials")

    public func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
        storageQueue.async {
            let value = LinkCredentials.handle(call)
            DispatchQueue.main.async { result(value) }
        }
    }
}
