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

/// Coalesces identical in-flight loads. Without this, two visible rows asking
/// for the same not-yet-cached (url, size) each download AND decode it — twice
/// the network, twice the CPU, for one image. Here the second caller awaits
/// the first's Task instead. One shared decode per unique thumbnail.
actor ImageLoader {
    static let shared = ImageLoader()
    private var inFlight: [String: Task<UIImage?, Never>] = [:]

    func image(url: URL, maxPixel: CGFloat, key: String) async -> UIImage? {
        if let cached = ImageCache.shared.image(forKey: key) { return cached }
        if let existing = inFlight[key] { return await existing.value }

        let task = Task<UIImage?, Never> {
            guard let (data, _) = try? await URLSession.shared.data(from: url) else { return nil }
            guard let image = ThumbnailDecoder.downsample(data, maxPixel: maxPixel) else { return nil }
            ImageCache.shared.insert(image, forKey: key)
            return image
        }
        inFlight[key] = task
        let result = await task.value
        inFlight[key] = nil
        return result
    }

    /// Warm the cache for images about to appear (group covers, avatars just
    /// below the fold) so they're already decoded when the row scrolls in —
    /// no fade-in, no "pop". Fire-and-forget; results land in the shared cache.
    func prefetch(urls: [URL], targetSize: CGFloat) {
        let maxPixel = targetSize * 3   // matches CachedImage.displayScale
        for url in urls {
            let key = "\(url.absoluteString)|\(Int(maxPixel))"
            guard ImageCache.shared.image(forKey: key) == nil, inFlight[key] == nil else { continue }
            Task { _ = await image(url: url, maxPixel: maxPixel, key: key) }
        }
    }
}

/// Decodes local avatar `Data` (the signed-in user's own photo) ONCE and
/// reuses the `UIImage`. Both Home and Settings show this avatar in computed
/// properties that re-run `UIImage(data:)` on every body pass — decoding the
/// same JPEG dozens of times per scroll. Keyed by the data's bytes so a photo
/// change re-decodes but a re-render doesn't.
enum LocalAvatarCache {
    private static let cache: NSCache<NSNumber, UIImage> = {
        let c = NSCache<NSNumber, UIImage>()
        c.countLimit = 4   // just the current user's photo, a couple of sizes
        return c
    }()

    static func image(for data: Data) -> UIImage? {
        let key = NSNumber(value: data.hashValue)
        if let hit = cache.object(forKey: key) { return hit }
        guard let decoded = UIImage(data: data) else { return nil }
        cache.setObject(decoded, forKey: key)
        return decoded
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
                    // Crossfade in, so a resolving photo never HARD-CUTS from
                    // the placeholder colour — that hard swap is the "shudder"
                    // at the top of a screen (e.g. the group cover hero). A
                    // cache hit skips the animation entirely (see load()).
                    .transition(.opacity)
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
        // Cache hit → already decoded → paint instantly, no fade (no flash).
        if let cached = ImageCache.shared.image(forKey: key) {
            uiImage = cached
            return
        }
        let result = await Self.fetchAndDecode(url: url, maxPixel: maxPixel, key: key)
        guard !Task.isCancelled else { return }
        // Fresh decode → ease it in so it resolves rather than pops.
        withAnimation(.easeOut(duration: 0.28)) {
            uiImage = result
        }
    }

    /// Routes through the shared loader so concurrent requests for the same
    /// thumbnail collapse to ONE download + decode. Off the main actor; only
    /// the final state assignment hops back.
    private static func fetchAndDecode(url: URL, maxPixel: CGFloat, key: String) async -> UIImage? {
        await ImageLoader.shared.image(url: url, maxPixel: maxPixel, key: key)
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

// A prefetch modifier that works on every platform: on iOS it warms the
// decode cache; elsewhere it's a harmless no-op so call sites compile.
public extension View {
    func spendWisePrefetchImages(_ urls: [URL], targetSize: CGFloat) -> some View {
        task(id: urls.map(\.absoluteString).joined(separator: "|")) {
            #if canImport(UIKit)
            await ImageLoader.shared.prefetch(urls: urls, targetSize: targetSize)
            #endif
        }
    }
}

#endif
