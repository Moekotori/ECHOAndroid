import Foundation

/// Retain security-scoped access only through confirmation and coordinated copy.
/// The Flutter side receives the batch ID and count, never provider URLs.
final class IosDocumentOffer {
    let id = UUID().uuidString
    let urls: [URL]
    private let scoped: [URL]

    init(_ urls: [URL]) {
        self.urls = urls
        scoped = urls.filter { $0.startAccessingSecurityScopedResource() }
    }

    deinit {
        for url in scoped { url.stopAccessingSecurityScopedResource() }
    }
}
