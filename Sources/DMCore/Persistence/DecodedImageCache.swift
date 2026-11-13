import Foundation
import ImageIO

/// Decoded, account-scoped images that can be read during a view's first render.
@MainActor
public final class DecodedImageCache {
    private final class Entry {
        let image: CGImage
        let expiresAt = Date().addingTimeInterval(86_400)
        init(_ image: CGImage) { self.image = image }
    }

    private let files: SharedMediaCache
    private let images = NSCache<NSString, Entry>()
    private var generation = 0

    public init(files: SharedMediaCache) {
        self.files = files
        images.totalCostLimit = 64_000_000
    }

    public func cachedImage(for remote: URL, maximumPixels: Int) -> CGImage? {
        cachedImage(for: remote.absoluteString, maximumPixels: maximumPixels)
    }

    public func cachedImage(for identity: String, maximumPixels: Int) -> CGImage? {
        let key = key(for: identity, maximumPixels: maximumPixels)
        guard let entry = images.object(forKey: key) else { return nil }
        guard entry.expiresAt > Date() else { images.removeObject(forKey: key); return nil }
        return entry.image
    }

    public func image(for remote: URL, maximumPixels: Int) async throws -> CGImage {
        try await image(for: remote.absoluteString, maximumPixels: maximumPixels) {
            try await files.file(for: remote, kind: .image)
        }
    }

    /// Stable media identity lets a card reuse its decoded image even if its CDN address changes.
    public func image(for identity: String, maximumPixels: Int, loadFile: () async throws -> URL) async throws -> CGImage {
        try Task.checkCancellation()
        if let image = cachedImage(for: identity, maximumPixels: maximumPixels) { return image }
        let generation = self.generation
        let file = try await loadFile()
        try Task.checkCancellation()
        let image = try await Task.detached(priority: .userInitiated) {
            let options: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: maximumPixels,
                kCGImageSourceShouldCacheImmediately: true
            ]
            guard let source = CGImageSourceCreateWithURL(file as CFURL, nil),
                  let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
                throw CoreError(code: "image_decode", message: "This image could not be opened.")
            }
            return image
        }.value
        try Task.checkCancellation()
        guard generation == self.generation else { throw CancellationError() }
        images.setObject(Entry(image), forKey: key(for: identity, maximumPixels: maximumPixels), cost: image.bytesPerRow * image.height)
        return image
    }

    public func clear() async {
        generation += 1
        images.removeAllObjects()
        await files.clear()
    }

    private func key(for identity: String, maximumPixels: Int) -> NSString {
        "\(maximumPixels):\(identity)" as NSString
    }
}
