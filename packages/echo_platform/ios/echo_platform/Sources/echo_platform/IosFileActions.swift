import CoreGraphics
import Flutter
import ImageIO
import UIKit
import UniformTypeIdentifiers

/// Small user-selected resources and outbound shares. Music imports use
/// LocalAudioFiles' own catalog transaction and never pass file paths to Dart.
final class IosFileActions: NSObject, UIDocumentPickerDelegate {
    private enum Selection { case font, background }
    private let worker = DispatchQueue(label: "app.echo.platform.ios.resources", qos: .userInitiated)
    private var selection: Selection?
    private var pending: FlutterResult?
    private let fontURL = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("EchoLyricsFont")
    private let limit = 32 * 1024 * 1024
    var busy: Bool { pending != nil }

    private static func failure() -> FlutterError {
        FlutterError(code: "iosFileAction", message: "File unavailable", details: nil)
    }

    func loadFont(reset: Bool, result: @escaping FlutterResult) {
        worker.async {
            let data: Data?
            do {
                if FileManager.default.fileExists(atPath: self.fontURL.path) {
                    if reset {
                        try FileManager.default.removeItem(at: self.fontURL)
                        data = nil
                    } else {
                        data = try self.readFont(self.fontURL)
                    }
                } else { data = nil }
            } catch {
                DispatchQueue.main.async { result(Self.failure()) }
                return
            }
            DispatchQueue.main.async { result(data.map { FlutterStandardTypedData(bytes: $0) }) }
        }
    }

    private func readFont(_ url: URL) throws -> Data {
        let file = try FileHandle(forReadingFrom: url)
        defer { try? file.close() }
        guard let data = try file.read(upToCount: limit + 1), !data.isEmpty, data.count <= limit,
              let provider = CGDataProvider(data: data as CFData), CGFont(provider) != nil else {
            throw CocoaError(.fileReadCorruptFile)
        }
        return data
    }

    func pick(font: Bool, from presenter: UIViewController?, result: @escaping FlutterResult) {
        guard let presenter, !busy else { return result(Self.failure()) }
        selection = font ? .font : .background
        pending = result
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: font ? [.font] : [.image], asCopy: false)
        picker.delegate = self
        presenter.present(picker, animated: true)
    }

    func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) { finish(nil) }

    private func finish(_ value: Any?) {
        let result = pending
        pending = nil
        selection = nil
        result?(value)
    }

    func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
        guard let url = urls.first, let selection else { return finish(nil) }
        worker.async {
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            var error: NSError?
            var bytes: Data?
            NSFileCoordinator().coordinate(readingItemAt: url, options: [], error: &error) { item in
                switch selection {
                case .font:
                    do {
                        let data = try self.readFont(item)
                        try FileManager.default.createDirectory(at: self.fontURL.deletingLastPathComponent(),
                                                                withIntermediateDirectories: true)
                        try data.write(to: self.fontURL, options: .atomic)
                        bytes = data
                    } catch { return }
                case .background:
                    guard let source = CGImageSourceCreateWithURL(item as CFURL, nil) else { return }
                    bytes = IosArtwork.thumbnail(source, dimension: 2560)?.jpegData(compressionQuality: 0.9)
                }
            }
            let data = bytes
            DispatchQueue.main.async {
                if let data { self.finish(FlutterStandardTypedData(bytes: data)) }
                else { self.finish(Self.failure()) }
            }
        }
    }

    func shareAudio(_ track: IosMusicTrack, directory: URL, from presenter: UIViewController?,
                    result: @escaping FlutterResult) {
        guard let presenter, !busy else { return result(Self.failure()) }
        pending = result
        let source = directory.appendingPathComponent(track.file)
        let name = track.originalName.map { ($0 as NSString).deletingPathExtension } ?? track.title
        let safe = name.components(separatedBy: CharacterSet(charactersIn: "/\\:").union(.controlCharacters))
            .joined(separator: "_").prefix(48)
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let copy = folder.appendingPathComponent((safe.isEmpty ? "ECHO" : String(safe)) + "." + source.pathExtension)
        worker.async {
            do {
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                try FileManager.default.copyItem(at: source, to: copy)
            } catch {
                try? FileManager.default.removeItem(at: folder)
                DispatchQueue.main.async { self.finish(Self.failure()) }
                return
            }
            DispatchQueue.main.async { self.present(copy, from: presenter, cleanup: folder) }
        }
    }

    func shareImage(_ bytes: Data?, from presenter: UIViewController?, result: @escaping FlutterResult) {
        guard let presenter, !busy, let bytes, bytes.count <= limit, let image = UIImage(data: bytes)
        else { return result(Self.failure()) }
        pending = result
        present(image, from: presenter, cleanup: nil)
    }

    private func present(_ item: Any, from presenter: UIViewController, cleanup folder: URL?) {
        guard presenter.viewIfLoaded?.window != nil, presenter.presentedViewController == nil else {
            if let folder { try? FileManager.default.removeItem(at: folder) }
            return finish(Self.failure())
        }
        let sheet = UIActivityViewController(activityItems: [item], applicationActivities: nil)
        if let popover = sheet.popoverPresentationController {
            popover.sourceView = presenter.view
            let bounds = presenter.view.bounds
            popover.sourceRect = CGRect(x: bounds.midX, y: bounds.midY, width: 1, height: 1)
            popover.permittedArrowDirections = []
        }
        sheet.completionWithItemsHandler = { [weak self] _, _, _, error in
            if let folder { try? FileManager.default.removeItem(at: folder) }
            self?.finish(error == nil ? nil : Self.failure())
        }
        presenter.present(sheet, animated: true)
    }
}
