#if canImport(SwiftUI)
import SwiftUI

// MARK: - GroupIconView
//
// One identity tile for a group, used on cards, the detail hero, and settings.
// Resolution order, richest first:
//   1. User-uploaded cover photo (`coverPhotoURL`)
//   2. User-chosen emoji (`coverEmoji`)
//   3. Keyword emoji inferred from the name ("Goa Trip" → ✈️)
//   4. Brand logo from the internet when the name matches a known merchant
//   5. Initials on a deterministic accent color
//
// So a group looks rich the instant it's named, with no manual step.

struct GroupIconView: View {
    let group: SplitGroup
    var size: CGFloat = 44

    private static let palette: [Color] = [
        SpendWiseColors.accentBlue, SpendWiseColors.accentGreen, SpendWiseColors.accentOrange,
        SpendWiseColors.accentCyan, SpendWiseColors.accentPink, SpendWiseColors.accentYellow
    ]

    private var accent: Color {
        let hash = abs(group.id.hashValue)
        return Self.palette[hash % Self.palette.count]
    }

    /// User emoji wins; otherwise infer one from the name.
    private var emoji: String? {
        if let set = group.coverEmoji, !set.isEmpty { return set }
        return GroupIconSuggester.suggestedEmoji(for: group.name)
    }

    /// A remote image to show: the user's photo, or — only when no emoji fits —
    /// a brand logo inferred from the name.
    private var photoURL: URL? {
        if let stored = group.coverPhotoURL, !stored.isEmpty, let url = URL(string: stored) {
            return url
        }
        if emoji == nil {
            return GroupIconSuggester.suggestedLogoURL(for: group.name, size: Int(size * 3))
        }
        return nil
    }

    private var cornerRadius: CGFloat { size * 0.28 }

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .fill(accent.opacity(0.18))

            if let photoURL {
                CachedImage(url: photoURL, targetSize: size) { image in
                    image.resizable().scaledToFill()
                } placeholder: {
                    glyph
                }
                .frame(width: size, height: size)
                .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
            } else {
                glyph
            }
        }
        .frame(width: size, height: size)
        .overlay(
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .strokeBorder(accent.opacity(0.28), lineWidth: 0.6)
        )
        .accessibilityHidden(true)
    }

    @ViewBuilder
    private var glyph: some View {
        if let emoji {
            Text(emoji).font(SpendWiseFont.scaled(size: size * 0.5))
        } else {
            Text(initials)
                .font(SpendWiseFont.scaled(size: size * 0.4, weight: .bold, design: .rounded))
                .foregroundStyle(accent)
        }
    }

    private var initials: String {
        let parts = group.name.split(separator: " ").prefix(2).compactMap(\.first)
        return parts.isEmpty ? "•" : parts.map(String.init).joined().uppercased()
    }
}
#endif
