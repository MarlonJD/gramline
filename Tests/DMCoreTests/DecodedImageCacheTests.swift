import CoreGraphics
import DMCore
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers

@MainActor
struct DecodedImageCacheTests {
    @Test func stableMediaIdentityKeepsDecodedPreviewAcrossAddressChanges() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "gramline-images-\(UUID())")
        defer { try? FileManager.default.removeItem(at: root) }
        let downloads = try ImageDownloads(root: root)
        let files = SharedMediaCache(directory: root.appending(path: "cache"), download: { _, _, _ in try await downloads.file() })
        let cache = DecodedImageCache(files: files)
        let remote = URL(string: "https://s.fbcdn.net/preview.png?token=old")!
        let identity = "post:album:child-one"
        let original = try await cache.image(for: identity, maximumPixels: 16) { try await files.file(for: remote, kind: .image) }
        let reused = try await cache.image(for: identity, maximumPixels: 16) {
            Issue.record("Revisiting cached media requested a new file")
            throw CancellationError()
        }
        #expect(reused === original)
        #expect(cache.cachedImage(for: identity, maximumPixels: 16) === original)
        #expect(cache.cachedImage(for: "post:album:child-two", maximumPixels: 16) == nil)
        #expect(await downloads.count == 1)

        let otherAccount = DecodedImageCache(files: SharedMediaCache(directory: root.appending(path: "other-account")))
        #expect(otherAccount.cachedImage(for: identity, maximumPixels: 16) == nil)
        await cache.clear()
        #expect(cache.cachedImage(for: identity, maximumPixels: 16) == nil)
    }

    @Test func revisitingImagesHasASynchronousResultAtTheRequestedSize() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "gramline-images-\(UUID())")
        defer { try? FileManager.default.removeItem(at: root) }
        let downloads = try ImageDownloads(root: root)
        let cache = DecodedImageCache(files: SharedMediaCache(directory: root.appending(path: "cache"), download: { _, _, _ in try await downloads.file() }))
        let first = URL(string: "https://s.fbcdn.net/first.png")!
        let second = URL(string: "https://s.fbcdn.net/second.png")!

        #expect(cache.cachedImage(for: first, maximumPixels: 16) == nil)
        let original = try await cache.image(for: first, maximumPixels: 16)
        _ = try await cache.image(for: second, maximumPixels: 16)
        #expect(cache.cachedImage(for: first, maximumPixels: 16) === original)
        #expect(try await cache.image(for: first, maximumPixels: 16) === original)
        #expect(cache.cachedImage(for: first, maximumPixels: 8) == nil)
        let avatar = try await cache.image(for: first, maximumPixels: 8)
        #expect(original.width == 16)
        #expect(avatar.width == 8)
        #expect(await downloads.count == 2)

        await cache.clear()
        #expect(cache.cachedImage(for: first, maximumPixels: 16) == nil)
        #expect(cache.cachedImage(for: second, maximumPixels: 16) == nil)
        #expect(cache.cachedImage(for: first, maximumPixels: 8) == nil)
    }

    @Test func cancelledReplacementPreservesPreviouslyDecodedImages() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "gramline-images-\(UUID())")
        defer { try? FileManager.default.removeItem(at: root) }
        let downloads = try ImageDownloads(root: root)
        let cache = DecodedImageCache(files: SharedMediaCache(directory: root.appending(path: "cache"), download: { _, _, _ in try await downloads.file() }))
        let originalURL = URL(string: "https://s.fbcdn.net/wallpaper.png?version=1")!
        let updatedURL = URL(string: "https://s.fbcdn.net/wallpaper.png?version=2")!
        let original = try await cache.image(for: originalURL, maximumPixels: 16)
        await downloads.pause()
        let replacement = Task { try await cache.image(for: updatedURL, maximumPixels: 16) }
        await downloads.waitUntilPaused()
        replacement.cancel()
        await downloads.resume()
        do { _ = try await replacement.value; Issue.record("Cancelled image load completed") }
        catch { #expect(error is CancellationError) }
        #expect(cache.cachedImage(for: originalURL, maximumPixels: 16) === original)
        #expect(cache.cachedImage(for: updatedURL, maximumPixels: 16) == nil)
    }

    @Test func clearingDuringALoadCannotRestoreAccountImages() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "gramline-images-\(UUID())")
        defer { try? FileManager.default.removeItem(at: root) }
        let downloads = try ImageDownloads(root: root)
        let cache = DecodedImageCache(files: SharedMediaCache(directory: root.appending(path: "cache"), download: { _, _, _ in try await downloads.file() }))
        let remote = URL(string: "https://s.fbcdn.net/wallpaper.png")!
        await downloads.pause()
        let pending = Task { try await cache.image(for: remote, maximumPixels: 16) }
        await downloads.waitUntilPaused()
        await cache.clear()
        await downloads.resume()
        do { _ = try await pending.value; Issue.record("Cleared image load completed") }
        catch { #expect(error is CancellationError) }
        #expect(cache.cachedImage(for: remote, maximumPixels: 16) == nil)
    }
}

private actor ImageDownloads {
    let root: URL
    let png: Data
    var count = 0
    private var shouldPause = false
    private var paused: CheckedContinuation<Void, Never>?
    private var waiting: CheckedContinuation<Void, Never>?

    init(root: URL) throws {
        self.root = root
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let context = try #require(CGContext(data: nil, width: 32, height: 16, bitsPerComponent: 8, bytesPerRow: 128,
                                             space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.setFillColor(CGColor(red: 0.2, green: 0.5, blue: 0.8, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 32, height: 16))
        let output = NSMutableData()
        let destination = try #require(CGImageDestinationCreateWithData(output, UTType.png.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(destination, try #require(context.makeImage()), nil)
        #expect(CGImageDestinationFinalize(destination))
        png = output as Data
    }

    func file() async throws -> URL {
        count += 1
        if shouldPause {
            await withCheckedContinuation { paused = $0; waiting?.resume(); waiting = nil }
        }
        let url = root.appending(path: UUID().uuidString)
        try png.write(to: url)
        return url
    }

    func pause() { shouldPause = true }
    func waitUntilPaused() async {
        if paused == nil { await withCheckedContinuation { waiting = $0 } }
    }
    func resume() { shouldPause = false; paused?.resume(); paused = nil }
}
