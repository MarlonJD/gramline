import AppKit
import DMCore
import SwiftUI

struct AvatarView: View {
    let name: String
    let url: String?
    let cache: DecodedImageCache?
    var size: CGFloat = 36
    @State private var loadedImage: CGImage?
    private var remote: URL? { url.flatMap(URL.init(string:)) }
    private var image: CGImage? {
        guard let remote else { return nil }
        return cache?.cachedImage(for: remote, maximumPixels: 192) ?? loadedImage
    }
    var body: some View {
        ZStack {
            Circle().fill(.tint.opacity(0.12))
            if let image { Image(decorative: image, scale: 1).resizable().scaledToFill() }
            else { Text(String(name.prefix(1)).uppercased()).font(.system(size: size * 0.44, weight: .semibold)).foregroundStyle(.tint) }
        }
        .frame(width: size, height: size).clipShape(Circle()).accessibilityHidden(true)
        .task(id: remote) {
            guard let cache, let remote else { loadedImage = nil; return }
            do {
                let image = try await cache.image(for: remote, maximumPixels: 192)
                try Task.checkCancellation()
                loadedImage = image
            } catch { /* Initials remain visible when a profile image is unavailable. */ }
        }
    }
}
