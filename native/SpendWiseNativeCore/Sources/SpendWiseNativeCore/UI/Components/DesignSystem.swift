#if canImport(SwiftUI)
import SwiftUI

// MARK: - Colors

public enum SpendWiseColors {
    // Accent
    public static let accentBlue = Color(red: 10/255, green: 132/255, blue: 255/255)
    public static let accentGreen = Color(red: 50/255, green: 215/255, blue: 75/255)
    public static let accentOrange = Color(red: 255/255, green: 159/255, blue: 10/255)
    public static let accentRed = Color(red: 255/255, green: 69/255, blue: 58/255)
    public static let accentCyan = Color(red: 100/255, green: 210/255, blue: 255/255)
    public static let accentPink = Color(red: 255/255, green: 55/255, blue: 95/255)
    public static let accentYellow = Color(red: 255/255, green: 214/255, blue: 10/255)

    // Category palette aligned with the app's brighter system accents.
    public static let categorySky = accentBlue                                                  // #0A84FF
    public static let categoryTeal = accentCyan                                                 // #64D2FF
    public static let categoryGreen = accentGreen                                               // #32D74B
    public static let categoryAmber = accentOrange                                              // #FF9F0A
    public static let categoryCyan = accentCyan                                                 // #64D2FF
    public static let categoryRose = accentPink                                                 // #FF375F
    public static let categoryCoral = accentRed                                                 // #FF453A
    public static let categorySunflower = accentYellow                                          // #FFD60A
    public static let categoryLime = accentGreen                                                // #32D74B
    public static let categoryGray = Color(red: 142/255, green: 142/255, blue: 147/255)       // #8E8E93

    // Surfaces
    public static let surface = Color.white.opacity(0.06)
    public static let surfaceHover = Color.white.opacity(0.08)
    public static let surfaceActive = Color.white.opacity(0.12)
    public static let surfaceBorder = Color.white.opacity(0.08)

    // Text
    //
    // Opacity choices target WCAG AA contrast on `background` (pure black):
    //   textPrimary   = 1.00  (21:1)
    //   textSecondary = 0.65  (~14:1)          — body / supporting text
    //   textTertiary  = 0.50  (~10.5:1)        — captions, metadata (min 14pt+)
    //
    // `textTertiary` must NOT be used for interactive text or sub-11pt labels.
    public static let textPrimary = Color.white
    public static let textSecondary = Color.white.opacity(0.65)
    public static let textTertiary = Color.white.opacity(0.50)

    // Background
    public static let background = Color.black

    // Status
    public static func budgetColor(progress: Double) -> Color {
        if progress < 0.7 { return accentGreen }
        if progress < 0.9 { return accentOrange }
        return accentRed
    }
}

// MARK: - Typography (Dynamic Type)

public enum SpendWiseFont {
    /// Hero amount display (e.g. dashboard total). Scales with Dynamic Type.
    public static func largeTitle(_ size: CGFloat = 42) -> Font {
        .system(.largeTitle, design: .rounded).weight(.bold)
    }

    /// Dashboard-sized hero amount (~56pt at default Dynamic Type, scales with user preference).
    /// Prefer this over hardcoded `.system(size: 56)` so accessibility text sizes are respected.
    public static let heroAmount: Font = .system(.largeTitle, design: .rounded).weight(.bold)

    /// Sheet-sized hero amount (~34pt at default). For composer / sheet primary numbers.
    public static let heroAmountCompact: Font = .system(.title, design: .rounded).weight(.bold)

    /// Card hero number (~28pt at default). For sub-section amounts inside cards.
    public static let sectionAmount: Font = .system(.title2, design: .rounded).weight(.bold)

    public static let title: Font = .system(.title, design: .rounded).weight(.bold)
    public static let title2: Font = .system(.title2, design: .rounded).weight(.bold)
    public static let headline: Font = .system(.title3).weight(.semibold)
    public static let subheadline: Font = .system(.headline).weight(.semibold)
    public static let body: Font = .system(.body).weight(.medium)
    public static let callout: Font = .system(.callout).weight(.medium)
    public static let caption: Font = .system(.caption).weight(.medium)
    public static let label: Font = .system(.caption2).weight(.semibold)
    public static let amount: Font = .system(.body, design: .rounded).weight(.bold)
}

// MARK: - Animation
//
// The app speaks in four eases (snappy / quick / standard / emphasized) and
// three springs (springTight / spring / springSlow). Every animated site in
// the codebase should pick from this list — raw `.easeInOut(...)` or
// `.spring(response:...)` calls at call sites are a smell.
//
// Semantic guide:
//   - snappy   → numeric text flips, value-driven glyph changes
//   - quick    → tap-driven toggles, small state changes
//   - standard → list reorder, section disclosure, tab/segment switches
//   - emphasized → sheet chrome, big state changes
//
//   - springTight → micro-interactions inside a sheet (chip expand, pill select)
//   - spring      → the default for interactive elements
//   - springSlow  → progress bars filling; the pace itself carries meaning

public enum SpendWiseAnimation {
    /// 0.15s — numeric text / value flips. Shorter than `.quick` so the motion
    /// doesn't pull focus from whatever triggered the change.
    public static let snappy: Animation = .easeInOut(duration: 0.15)
    /// 0.2s — toggles, state changes, small UI updates.
    public static let quick: Animation = .easeInOut(duration: 0.2)
    /// 0.3s — standard transitions, list changes, segment switches.
    public static let standard: Animation = .easeInOut(duration: 0.3)
    /// 0.4s — sheet presentations, large state changes.
    public static let emphasized: Animation = .easeInOut(duration: 0.4)

    /// Tight spring (0.25 response). For in-sheet micro-interactions — pill
    /// selections inside the composer, chip expansion.
    public static let springTight: Animation = .spring(response: 0.25, dampingFraction: 0.85)
    /// Standard spring. The default for interactive elements that want spring
    /// feel rather than a curve.
    public static let spring: Animation = .spring(response: 0.35, dampingFraction: 0.85)
    /// Slow spring (0.6 response). For progress bars whose fill pace carries
    /// meaning (budget bar filling up as the month progresses, etc.).
    public static let springSlow: Animation = .spring(response: 0.6, dampingFraction: 0.8)
}

// MARK: - Elevation
//
// The app has one material — dark-glass-on-black — but surfaces sit at
// different "depths". Before this token existed every surface picked its own
// `Color.white.opacity(0.06/0.08/0.12)` fills and matching borders, which
// drifted over time. `SpendWiseElevation` collapses those ad-hoc choices into
// named levels:
//
//   - flat    → page background; no fill, no border (just a marker)
//   - base    → the resting surface of a card/section (matches old `surface`)
//   - raised  → a hovered/pressed state or a sub-surface nested inside `base`
//   - floating → sheets, toasts — sits visibly above the main content
//
// Each level exposes a `fill`, `stroke`, `strokeWidth`, and optional `shadow`
// so surfaces don't have to reach into raw colors. See `GlassCard` / `SummaryBand`
// for canonical consumers.

public enum SpendWiseElevation {
    case flat
    case base
    case raised
    case floating

    public var fill: Color {
        switch self {
        case .flat: return .clear
        case .base: return SpendWiseColors.surface            // white @ 0.06
        case .raised: return SpendWiseColors.surfaceHover      // white @ 0.08
        case .floating: return SpendWiseColors.surfaceActive   // white @ 0.12
        }
    }

    public var stroke: Color {
        switch self {
        case .flat: return .clear
        case .base, .raised: return SpendWiseColors.surfaceBorder  // white @ 0.08
        case .floating: return Color.white.opacity(0.12)
        }
    }

    public var strokeWidth: CGFloat {
        switch self {
        case .flat: return 0
        case .base, .raised: return 0.5
        case .floating: return 0.5
        }
    }

    /// Optional drop-shadow. Only `.floating` surfaces cast one — base/raised
    /// surfaces read as depth via tonal contrast alone (dark-glass aesthetic).
    public var shadow: (color: Color, radius: CGFloat, y: CGFloat)? {
        switch self {
        case .flat, .base, .raised: return nil
        case .floating: return (.black.opacity(0.3), 12, 4)
        }
    }
}

public extension View {
    /// Applies an elevation level as a surface: fill + stroke + optional shadow,
    /// clipped to the given corner radius (continuous). Keeps call sites honest
    /// — if you need a non-standard fill/stroke combo, reach for the raw tokens,
    /// but prefer this for the 90% case.
    func elevation(_ level: SpendWiseElevation, cornerRadius: CGFloat = SpendWiseRadius.md) -> some View {
        modifier(ElevationModifier(level: level, cornerRadius: cornerRadius))
    }
}

private struct ElevationModifier: ViewModifier {
    let level: SpendWiseElevation
    let cornerRadius: CGFloat

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        return content
            .background(shape.fill(level.fill))
            .overlay(shape.strokeBorder(level.stroke, lineWidth: level.strokeWidth))
            .clipShape(shape)
            .modifier(ElevationShadow(shadow: level.shadow))
    }
}

private struct ElevationShadow: ViewModifier {
    let shadow: (color: Color, radius: CGFloat, y: CGFloat)?

    func body(content: Content) -> some View {
        if let s = shadow {
            content.shadow(color: s.color, radius: s.radius, y: s.y)
        } else {
            content
        }
    }
}

// MARK: - Spacing

public enum SpendWiseSpacing {
    public static let xs: CGFloat = 4
    public static let sm: CGFloat = 8
    public static let md: CGFloat = 12
    public static let lg: CGFloat = 16
    public static let xl: CGFloat = 20
    public static let xxl: CGFloat = 24
    public static let xxxl: CGFloat = 32
}

// MARK: - Corner Radius

public enum SpendWiseRadius {
    public static let sm: CGFloat = 10
    public static let md: CGFloat = 14
    public static let lg: CGFloat = 20
    public static let xl: CGFloat = 24
    public static let full: CGFloat = 999
}
#endif
