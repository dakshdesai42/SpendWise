#if canImport(SwiftUI)
import SwiftUI

// MARK: - CachedImage
//
// Drop-in replacement for AsyncImage tuned for lists. AsyncImage decodes every
// image at full pixel size and keeps no cache across view recreation, so a list
// of merchant logos / avatars re-fetches and re-decodes full-resolution bitmaps
// as rows recycle — the main source of the app's image memory + scroll churn.
//
// CachedImage instead:
//   - downsamples to the display size with ImageIO (never holds a full-res
//     bitmap for a 40pt avatar),
//   - decodes each (url, size) ONCE and reuses it from a bounded, self-evicting
//     NSCache shared app-wide,
//   - decodes off the main thread.
//
// API mirrors AsyncImage's two-closure form so call sites swap cleanly.

#if canImport(UIKit)
import UIKit
import ImageIO

/// Process-wide, bounded cache of already-decoded, downsampled images.
final class ImageCache: @unchecked Sendable {
    static let shared = ImageCache()

    private let cache: NSCache<NSString, UIImage> = {
        let cache = NSCache<NSString, UIImage>()
        cache.countLimit = 300                     // distinct thumbnails
        cache.totalCostLimit = 24 * 1024 * 1024    // ~24 MB of decoded pixels
        return cache
    }()

    private init() {}

    func image(forKey key: String) -> UIImage? {
        cache.object(forKey: key as NSString)
    }

    func insert(_ image: UIImage, forKey key: String) {
        // Cost ≈ decoded RGBA byte size, so totalCostLimit is meaningful.
        let cost = Int(image.size.width * image.size.height * 4)
        cache.setObject(image, forKey: key as NSString, cost: cost)
    }
}

enum ThumbnailDecoder {
    /// Decodes `data` straight to a thumbnail no larger than `maxPixel` on its
    /// longest side, without ever materializing the full-resolution bitmap.
    static func downsample(_ data: Data, maxPixel: CGFloat) -> UIImage? {
        let sourceOptions = [kCGImageSourceShouldCache: false] as CFDictionary
        guard let source = CGImageSourceCreateWithData(data as CFData, sourceOptions) else {
            return nil
        }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: max(1, maxPixel)
        ]
        guard let cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
            return nil
        }
        return UIImage(cgImage: cgImage)
    }
}

extension UIImage {
    /// Aspect-preserving downscale so the longest side is at most `maxPixel`.
    /// Used before persisting user photos so we never store/ship a 12 MP image
    /// for a small avatar.
    func spendWiseDownsampled(maxPixel: CGFloat) -> UIImage {
        let longestSide = max(size.width, size.height)
        guard longestSide > maxPixel, longestSide > 0 else { return self }
        let scale = maxPixel / longestSide
        let newSize = CGSize(width: size.width * scale, height: size.height * scale)
        let format = UIGraphicsImageRendererFormat.default()
        format.scale = 1
        let renderer = UIGraphicsImageRenderer(size: newSize, format: format)
        return renderer.image { _ in
            draw(in: CGRect(origin: .zero, size: newSize))
        }
    }
}

struct CachedImage<Content: View, Placeholder: View>: View {
    private let url: URL?
    private let targetSize: CGFloat
    private let content: (Image) -> Content
    private let placeholder: () -> Placeholder

    /// Modern devices are @3x; over-estimating costs a few extra pixels but
    /// avoids the deprecated `UIScreen.main` and keeps thumbnails crisp.
    private static var displayScale: CGFloat { 3 }

    @State private var uiImage: UIImage?

    init(
        url: URL?,
        targetSize: CGFloat,
        @ViewBuilder content: @escaping (Image) -> Content,
        @ViewBuilder placeholder: @escaping () -> Placeholder
    ) {
        self.url = url
        self.targetSize = targetSize
        self.content = content
        self.placeholder = placeholder
    }

    var body: some View {
        Group {
            if let uiImage {
                content(Image(uiImage: uiImage))
            } else {
                placeholder()
            }
        }
        .task(id: url) {
            await load()
        }
    }

    private func load() async {
        guard let url else {
            uiImage = nil
            return
        }
        let maxPixel = targetSize * Self.displayScale
        let key = "\(url.absoluteString)|\(Int(maxPixel))"
        if let cached = ImageCache.shared.image(forKey: key) {
            uiImage = cached
            return
        }
        let result = await Self.fetchAndDecode(url: url, maxPixel: maxPixel, key: key)
        guard !Task.isCancelled else { return }
        uiImage = result
    }

    /// Nonisolated so the network wait and the CPU-heavy decode run off the
    /// main actor; only the final state assignment hops back.
    private static func fetchAndDecode(url: URL, maxPixel: CGFloat, key: String) async -> UIImage? {
        if let cached = ImageCache.shared.image(forKey: key) { return cached }
        guard let (data, _) = try? await URLSession.shared.data(from: url) else { return nil }
        guard let image = ThumbnailDecoder.downsample(data, maxPixel: maxPixel) else { return nil }
        ImageCache.shared.insert(image, forKey: key)
        return image
    }
}

#else

// Non-UIKit (macOS / previews): keep the same API but defer to AsyncImage so
// the package still builds. The memory win is an iOS device concern.
struct CachedImage<Content: View, Placeholder: View>: View {
    private let url: URL?
    private let targetSize: CGFloat
    private let content: (Image) -> Content
    private let placeholder: () -> Placeholder

    init(
        url: URL?,
        targetSize: CGFloat,
        @ViewBuilder content: @escaping (Image) -> Content,
        @ViewBuilder placeholder: @escaping () -> Placeholder
    ) {
        self.url = url
        self.targetSize = targetSize
        self.content = content
        self.placeholder = placeholder
    }

    var body: some View {
        AsyncImage(url: url) { phase in
            if case .success(let image) = phase {
                content(image)
            } else {
                placeholder()
            }
        }
    }
}

#endif
#endif
