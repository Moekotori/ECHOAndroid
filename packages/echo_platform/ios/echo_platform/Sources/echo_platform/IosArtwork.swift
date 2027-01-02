import AVFoundation
import ImageIO
import UIKit

/// Downsample before decoding. Both the queue and Now Playing use the same limits.
enum IosArtwork {
    static func embedded(at url: URL, dimension: Int) -> UIImage? {
        let metadata = AVURLAsset(url: url).commonMetadata
        guard let data = AVMetadataItem.metadataItems(
            from: metadata, filteredByIdentifier: .commonIdentifierArtwork
        ).first?.dataValue else { return nil }
        return thumbnail(data, dimension: dimension)
    }

    static func thumbnail(_ data: Data, dimension: Int) -> UIImage? {
        guard data.count <= 8 * 1024 * 1024,
              let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        return thumbnail(source, dimension: dimension)
    }

    static func thumbnail(_ source: CGImageSource, dimension: Int) -> UIImage? {
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceThumbnailMaxPixelSize: dimension,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
            return nil
        }
        return UIImage(cgImage: image)
    }
}
