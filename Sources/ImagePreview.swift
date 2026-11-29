import AppKit
import ImageIO
import SwiftUI

@MainActor
struct ImagePreview: View {
    let file: URL
    let pixels: Int
    @State private var image: CGImage?

    private static let cache: NSCache<NSString, Thumbnail> = {
        let cache = NSCache<NSString, Thumbnail>()
        cache.countLimit = 48
        cache.totalCostLimit = 12 * 1024 * 1024
        return cache
    }()

    var body: some View {
        Group {
            if let image {
                Image(decorative: image, scale: 1).resizable().scaledToFit()
            } else {
                Image(systemName: "photo").foregroundStyle(.secondary).accessibilityLabel(L10n.text("Preview unavailable"))
            }
        }
        .task(id: file) {
            let key = "\(file.path)#\(pixels)" as NSString
            if let thumbnail = Self.cache.object(forKey: key) {
                image = thumbnail.image
                return
            }
            image = nil
            let thumbnail = await ImagePreviewDecoder.shared.thumbnail(file, pixels: pixels)
            guard !Task.isCancelled, let thumbnail else { return }
            Self.cache.setObject(Thumbnail(thumbnail), forKey: key, cost: thumbnail.bytesPerRow * thumbnail.height)
            image = thumbnail
        }
        .onDisappear { image = nil }
    }

    private final class Thumbnail {
        let image: CGImage
        init(_ image: CGImage) { self.image = image }
    }
}

actor ImagePreviewDecoder {
    static let shared = ImagePreviewDecoder()

    func thumbnail(_ file: URL, pixels: Int) -> CGImage? {
        autoreleasepool {
            guard !Task.isCancelled, let data = try? Data(contentsOf: file, options: .mappedIfSafe),
                  let payload = try? PropertyListDecoder().decode(ClipboardPayload.self, from: data),
                  let imageData = payload.imageData, !Task.isCancelled,
                  let source = CGImageSourceCreateWithData(imageData as CFData, [
                      kCGImageSourceShouldCache: false
                  ] as CFDictionary) else { return nil }
            return CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: pixels,
                kCGImageSourceShouldCacheImmediately: true
            ] as CFDictionary)
        }
    }
}
