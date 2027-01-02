import Foundation

/// Enumerate only the selected subtree. Keep raw URLs on the native side and
/// pass them together so companion lyrics and CUE references resolve locally.
enum IosFolderImport {
    enum Failure: Error { case limit, unreadable }
    static let selectionLimit = 4096

    /// A filename or a byte count alone cannot distinguish two different
    /// recordings. The private copies are compared byte for byte on a worker.
    struct CopyIndex {
        private var candidates: [[String]: [URL]] = [:]

        mutating func remember(_ url: URL, key: [String]) {
            candidates[key, default: []].append(url)
        }

        mutating func insertIfNew(_ url: URL, key: [String]) -> Bool {
            if let old = candidates[key], old.contains(where: {
                FileManager.default.contentsEqual(atPath: $0.path, andPath: url.path)
            }) { return false }
            remember(url, key: key)
            return true
        }
    }

    static func collect(_ directory: URL, limit: Int = selectionLimit, byteLimit: Int = 64 * 1024 * 1024 * 1024,
                        accept: (URL) -> Bool) throws -> [URL] {
        let keys: Set<URLResourceKey> = [.isDirectoryKey, .isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey]
        let root = try directory.resourceValues(forKeys: keys)
        guard root.isDirectory == true, root.isSymbolicLink != true else { throw Failure.unreadable }
        var failed = false
        guard let files = FileManager.default.enumerator(
            at: directory, includingPropertiesForKeys: Array(keys),
            options: [.skipsHiddenFiles, .skipsPackageDescendants],
            errorHandler: { _, _ in failed = true; return true }
        ) else { throw Failure.unreadable }
        var visited = 0
        var remaining = byteLimit
        var urls = [URL]()
        for case let url as URL in files {
            visited += 1
            guard visited <= 20_000, files.level <= 32 else { throw Failure.limit }
            guard let values = try? url.resourceValues(forKeys: keys),
                  values.isSymbolicLink != true else {
                files.skipDescendants()
                continue
            }
            guard values.isRegularFile == true, accept(url) else { continue }
            let size = max(0, values.fileSize ?? 0)
            guard urls.count < limit, size <= remaining else { throw Failure.limit }
            remaining -= size
            urls.append(url)
        }
        if failed && urls.isEmpty { throw Failure.unreadable }
        return urls.sorted { $0.path.localizedStandardCompare($1.path) == .orderedAscending }
    }
}
