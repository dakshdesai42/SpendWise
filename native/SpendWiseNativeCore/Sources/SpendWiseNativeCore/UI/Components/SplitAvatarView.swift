#if canImport(SwiftUI)
import SwiftUI

/// Circular avatar for Split: profile photo when available, monogram
/// fallback otherwise. One component so faces look identical everywhere.
struct SplitAvatarView: View {
    let name: String
    let photoURL: String?
    var size: CGFloat = 36

    private var initials: String {
        let parts = name.split(separator: " ").prefix(2).compactMap(\.first)
        return parts.isEmpty ? "?" : parts.map(String.init).joined().uppercased()
    }

    var body: some View {
        Group {
            if let photoURL, let url = URL(string: photoURL) {
                CachedImage(url: url, targetSize: size) { image in
                    image
                        .resizable()
                        .scaledToFill()
                        .frame(width: size, height: size)
                        .clipShape(Circle())
                } placeholder: {
                    monogram
                }
                .frame(width: size, height: size)
            } else {
                monogram
            }
        }
        // Same premium finish as SpendWiseIconContainer, circular: hairline
        // ring + soft accent shadow, so faces and icon tiles share one shelf.
        .overlay(Circle().strokeBorder(SpendWiseColors.iconHairline, lineWidth: 0.6))
        // SCROLL PERF: shadow cast from a circle PATH behind the face, not
        // from the clipped image's alpha — feeds show many faces at once and
        // per-frame alpha shadows are a real scroll cost. Same soft look.
        .background(
            Circle()
                .fill(SpendWiseColors.surface)
                .shadow(
                    color: SpendWiseColors.accentBlue.opacity(0.14),
                    radius: max(2, size * 0.10),
                    y: max(1, size * 0.04)
                )
        )
        .accessibilityHidden(true)
    }

    private var monogram: some View {
        ZStack {
            Circle().fill(SpendWiseColors.surfaceHover)
            Circle().fill(
                LinearGradient(
                    colors: [
                        SpendWiseColors.accentBlue.opacity(0.24),
                        SpendWiseColors.accentBlue.opacity(0.10),
                        Color.white.opacity(0.03)
                    ],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
            )
            Circle()
                .strokeBorder(SpendWiseColors.accentBlue.opacity(0.22), lineWidth: 1)
                .blendMode(.screen)
            Text(initials)
                .font(SpendWiseFont.scaled(size: size * 0.36, weight: .semibold, design: .rounded))
                .foregroundStyle(SpendWiseColors.accentBlue)
        }
        .frame(width: size, height: size)
    }
}
#endif
