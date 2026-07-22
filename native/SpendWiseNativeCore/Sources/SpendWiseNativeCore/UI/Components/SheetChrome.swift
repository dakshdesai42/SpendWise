#if canImport(SwiftUI)
import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

// MARK: - Sheet anatomy
//
// Every sheet tells the same story top to bottom:
//   1. SheetHero        — what am I doing here?
//   2. inputs/actions   — labeled with SheetSectionLabel
//   3. preview/summary  — what will happen (GlassCard)
//   4. PrimaryButton    — commit
// Shared here so sheets can't drift back into ad-hoc forms.

/// Icon-in-premium-container + title + subtitle. The icon uses the same
/// SpendWiseIconContainer as category/brand icons so every sheet opens with
/// the app's signature tile.
struct SheetHero: View {
    let icon: String
    let tint: Color
    let title: String
    var subtitle: String? = nil

    var body: some View {
        VStack(spacing: SpendWiseSpacing.sm) {
            SpendWiseIconContainer(size: 48, accent: tint, style: .category) {
                Image(systemName: icon)
                    .font(SpendWiseFont.scaled(size: 20, weight: .semibold))
                    .foregroundStyle(tint)
            }

            Text(title)
                .font(SpendWiseFont.headline)
                .foregroundStyle(SpendWiseColors.textPrimary)

            if let subtitle {
                Text(subtitle)
                    .font(SpendWiseFont.caption)
                    .foregroundStyle(SpendWiseColors.textSecondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.bottom, SpendWiseSpacing.sm)
        .accessibilityElement(children: .combine)
    }
}

/// A SheetHero variant led by a person instead of an icon — for sheets
/// about someone (settle up, requests).
struct SheetPersonHero: View {
    let name: String
    let photoURL: String?
    let title: String
    var subtitle: String? = nil
    var subtitleTint: Color = SpendWiseColors.textSecondary

    var body: some View {
        VStack(spacing: SpendWiseSpacing.sm) {
            SplitAvatarView(name: name, photoURL: photoURL, size: 48)

            Text(title)
                .font(SpendWiseFont.headline)
                .foregroundStyle(SpendWiseColors.textPrimary)

            if let subtitle {
                Text(subtitle)
                    .font(SpendWiseFont.caption.weight(.semibold))
                    .foregroundStyle(subtitleTint)
                    .multilineTextAlignment(.center)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.bottom, SpendWiseSpacing.sm)
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Screen title

/// THE tab-screen title: identical size and rhythm on every tab so the app
/// reads as one publication ("Plan", "Activity", "Split"...).
struct ScreenTitle: View {
    let title: String
    var subtitle: String? = nil

    init(_ title: String, subtitle: String? = nil) {
        self.title = title
        self.subtitle = subtitle
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(SpendWiseFont.title)
                .foregroundStyle(SpendWiseColors.textPrimary)
            if let subtitle {
                Text(subtitle)
                    .font(SpendWiseFont.caption)
                    .foregroundStyle(SpendWiseColors.textTertiary)
            }
        }
        .accessibilityAddTraits(.isHeader)
    }
}

// MARK: - Screen navigation chrome

#if canImport(UIKit)
/// Activity set the visual direction: native large title, rounded 28pt bold,
/// and the app background behind the navigation bar. This shared modifier
/// applies that same chrome to every primary tab screen.
private let configureSpendWiseLargeTitleOnce: Void = {
    let size: CGFloat = 28
    let base = UIFont.systemFont(ofSize: size, weight: .bold)
    let font = base.fontDescriptor.withDesign(.rounded).map { UIFont(descriptor: $0, size: size) } ?? base
    UINavigationBar.appearance().largeTitleTextAttributes = [.font: font]
}()
#endif

extension View {
    func spendWiseLargeNavigationTitle(_ title: String) -> some View {
        modifier(SpendWiseLargeNavigationTitleModifier(title: title))
    }
}

private struct SpendWiseLargeNavigationTitleModifier: ViewModifier {
    let title: String

    func body(content: Content) -> some View {
        #if canImport(UIKit)
        _ = configureSpendWiseLargeTitleOnce
        #endif

        #if os(iOS)
        return content
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.large)
            .toolbarBackground(SpendWiseColors.backgroundGradientTop, for: .navigationBar)
        #else
        return content
            .navigationTitle(title)
        #endif
    }
}

/// THE section label for sheets: uppercase, tracked, secondary. One source
/// of truth so casing and color can't drift between sheets.
struct SheetSectionLabel: View {
    let text: String

    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text)
            .font(SpendWiseFont.label)
            .foregroundStyle(SpendWiseColors.textSecondary)
            .textCase(.uppercase)
            .tracking(1)
    }
}
#endif
