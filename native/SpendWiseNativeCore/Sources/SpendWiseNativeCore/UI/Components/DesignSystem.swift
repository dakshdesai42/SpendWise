#if canImport(SwiftUI)
import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

// MARK: - Colors

/// One color that renders differently per scheme. UIKit-backed so it adapts
/// live everywhere without environment plumbing; non-UIKit platforms fall
/// back to the dark value (the app's native identity).
private func adaptive(light: Color, dark: Color) -> Color {
    #if canImport(UIKit)
    return Color(UIColor { trait in
        trait.userInterfaceStyle == .dark ? UIColor(dark) : UIColor(light)
    })
    #else
    return dark
    #endif
}

private func rgb(_ hex: UInt32) -> Color {
    Color(
        red: Double((hex >> 16) & 0xFF) / 255,
        green: Double((hex >> 8) & 0xFF) / 255,
        blue: Double(hex & 0xFF) / 255
    )
}

public enum SpendWiseColors {
    // Accent — light variants are deliberately darker: light backgrounds
    // need stronger contrast.
    // MIDNIGHT BLUE: the dark theme's identity IS blue — a deep navy night
    // where the blue doesn't sit on the surface as chrome, it saturates the
    // canvas, the cards, and the light. Interactive blue brightens on navy
    // (the iOS dark-blue convention) so it stays legible against blue depths.
    // Light mode is unchanged.
    public static let accentBlue = adaptive(
        light: rgb(0x006ADC), dark: rgb(0x3F83F8))   // interactive blue — sampled from the original theme's FAB
    public static let accentGreen = adaptive(
        light: rgb(0x168A45), dark: rgb(0x43D18C))   // positive money
    public static let accentOrange = adaptive(
        light: rgb(0xB85C00), dark: rgb(0xF6B44B))   // warnings / budget amber
    public static let accentRed = adaptive(
        light: rgb(0xD92D20), dark: rgb(0xFF5C7A))   // overspend / danger
    public static let accentCyan = adaptive(
        light: rgb(0x087EA4), dark: rgb(0x4FD1C5))   // clean teal
    public static let accentPink = adaptive(
        light: rgb(0xC11574), dark: rgb(0xFF5C7A))
    public static let accentYellow = adaptive(
        light: rgb(0xA15C00), dark: rgb(0xF6B44B))

    /// Brand identity color: blue in both modes. Main CTAs and the selected tab
    /// use this so blue stays the signature; teal lives on as a supporting
    /// accent (`accentCyan`/categories), not the brand color.
    public static let accentPrimary = adaptive(
        light: rgb(0x006ADC), dark: rgb(0x3F83F8))
    public static let accentPrimaryDeep = adaptive(
        light: rgb(0x087EA4), dark: rgb(0x2563EB))

    /// Pressed state for the primary button.
    public static let accentBluePressed = adaptive(
        light: rgb(0x0057B8), dark: rgb(0x0D5DCE))

    // DARK-MODE BLUE SYSTEM — dedicated solids instead of opacity mixing.
    // Layered low-opacity blue over navy goes milky; these stay electric.
    /// Solid fill for primary buttons (Save, confirm, FAB).
    public static let buttonBlue = adaptive(
        light: rgb(0x006ADC), dark: rgb(0x146EF5))
    /// Pressed = darker and saturated, never faded.
    public static let buttonBluePressed = adaptive(
        light: rgb(0x0057B8), dark: rgb(0x0D5DCE))
    /// Solid surface behind selected/soft blue chips and pills.
    public static let blueSelectedSurface = adaptive(
        light: rgb(0xE8F0FE), dark: rgb(0x102A52))
    /// Border for selected blue surfaces when one is needed.
    public static let blueSelectedBorder = adaptive(
        light: rgb(0xB6D0F7), dark: rgb(0x245DA8))
    /// The FAB's energy — reserved for the one floating +.
    public static let fabGlow = rgb(0x1B78FF).opacity(0.22)

    /// SpendWise's signature action gradient: a blue→teal glow. Blue leads as
    /// the brand identity; teal adds the vibrant edge on black metal.
    public static var primaryActionGradient: LinearGradient {
        LinearGradient(
            colors: [accentPrimary, accentPrimaryDeep],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
    }
    /// The CTA's halo on the navy night — clear in light (glows on paper
    /// read as printing errors).
    public static let primaryActionGlow = adaptive(
        light: Color.clear, dark: rgb(0x3F83F8).opacity(0.30))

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

    // Surfaces — light mode keeps SOLID white cards. Midnight cards are
    // solid blue-slate: navy lifted two steps, cool blue hairlines, and a
    // faint cool sheen along the top edge so each card catches the room's
    // blue light. Depth comes from tone + shadow + that one sheen — not
    // from transparency.
    // Card fills sampled from the original theme: barely lifted from the
    // canvas — the hairline and the atmosphere do the separating, not a
    // bright fill. Restraint was the old theme's whole trick.
    public static let surface = adaptive(
        light: rgb(0xFFFFFF), dark: rgb(0x0C121F))
    public static let surfaceHover = adaptive(
        light: rgb(0xFDFBF7), dark: rgb(0x111829))
    public static let surfaceActive = adaptive(
        light: rgb(0xF1F4F8), dark: rgb(0x172136))
    /// Hairlines are moonlit blue, not neutral white — the tint is what
    /// makes a border feel like part of the night instead of a wireframe.
    public static let surfaceBorder = adaptive(
        light: rgb(0xE4E7EC), dark: rgb(0x9EC1FF).opacity(0.12))
    /// A whisper of cool light along each card's top edge. The old theme's
    /// cards were near-flat, so this stays faint.
    public static let surfaceSheenTop = adaptive(
        light: Color.clear, dark: rgb(0xBFDBFF).opacity(0.06))
    public static let surfaceSheenBottom = adaptive(
        light: Color.clear, dark: rgb(0xBFDBFF).opacity(0.015))
    public static let surfaceTopGloss = adaptive(
        light: Color.clear, dark: rgb(0xBFDBFF).opacity(0.03))

    // Lines & tracks
    //
    // `separator` is for hairline dividers between rows inside a card.
    // `progressTrack` is the unfilled portion of any progress bar.
    // `chartGrid` is for chart grid lines.
    // Always reach for these instead of raw `Color.white.opacity(...)` so the
    // values can't drift between screens.
    public static let separator = adaptive(
        light: rgb(0xECEFF3), dark: rgb(0x9EC1FF).opacity(0.08))
    public static let progressTrack = adaptive(
        light: rgb(0xE8ECF1), dark: rgb(0x9EC1FF).opacity(0.12))
    public static let chartGrid = adaptive(
        light: rgb(0xE8ECF1), dark: rgb(0x9EC1FF).opacity(0.09))

    /// Hairline stroke on icon containers/avatars.
    public static let iconHairline = adaptive(
        light: rgb(0xE4E7EC), dark: rgb(0x9EC1FF).opacity(0.18))

    // MARK: Money glow (Midnight Blue signature)
    //
    // On the navy night, money is light: the hero number glows softly —
    // green when it flows to you, amber when it flows away. Clear in light
    // mode. Alpha baked in; apply via `.spendWiseAccentGlow(_, opacity: 1)`
    // and keep it to ONE element per screen.
    public static let moneyGlowPositive = adaptive(
        light: Color.clear, dark: rgb(0x43D18C).opacity(0.26))
    public static let moneyGlowNegative = adaptive(
        light: Color.clear, dark: rgb(0xF6B44B).opacity(0.22))

    /// Soft card-lift shadow — same trick in both modes now: cards sit ON
    /// the paper, they don't float as glass. Deeper in dark because ink
    /// swallows soft shadows.
    public static let lightOnlyCardShadow = adaptive(
        light: Color.black.opacity(0.07), dark: Color.black.opacity(0.28))
    public static let floatingShadow = adaptive(
        light: Color.black.opacity(0.12), dark: Color.black.opacity(0.45))

    // Text
    //
    // Dark: opacity on white targets WCAG AA on pure black.
    // Light: solid grays per the light palette spec.
    // `textTertiary` must NOT be used for interactive text or sub-11pt labels.
    public static let textPrimary = adaptive(
        light: rgb(0x121417), dark: rgb(0xF7F8FA))
    public static let textSecondary = adaptive(
        light: rgb(0x5F6673), dark: rgb(0x9C9DA3))
    public static let textTertiary = adaptive(
        light: rgb(0x8A93A3), dark: rgb(0x68696E))

    // Background — flat token; screens get the gradient through
    // `spendWiseScreenBackground()`. Light: warm cream falling to cool blue,
    // like paper. Midnight: deep NAVY, not neutral black — the blue is the
    // room, and the glow overlay lights it from above.
    // Values sampled from the original app's dark theme screenshots:
    // navy up top, falling to near-black, with the teal glow (below)
    // pooling in the bottom-left corner.
    public static let background = adaptive(
        light: rgb(0xF7F3EA), dark: rgb(0x070B14))
    public static let backgroundGradientTop = adaptive(
        light: rgb(0xFBF8F1), dark: rgb(0x0A1322))
    public static let backgroundGradientBottom = adaptive(
        light: rgb(0xEEF3F8), dark: rgb(0x05080D))

    // Status
    public static func budgetColor(progress: Double) -> Color {
        if progress < 0.7 { return accentGreen }
        if progress < 0.9 { return accentOrange }
        return accentRed
    }
}

// MARK: - App Appearance

public enum AppAppearancePreference: String, CaseIterable, Identifiable, Sendable {
    case system
    case light
    case dark

    public static let storageKey = "appearance.colorScheme"

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .system: return "System"
        case .light: return "Daylight"
        case .dark: return "Midnight"
        }
    }

    public var subtitle: String {
        switch self {
        case .system: return "Follow your iPhone appearance."
        case .light: return "Use SpendWise's warm light theme."
        case .dark: return "The classic SpendWise night — navy above, a teal glow below."
        }
    }

    public var colorScheme: ColorScheme? {
        switch self {
        case .system: return nil
        case .light: return .light
        case .dark: return .dark
        }
    }

    public static func value(for rawValue: String) -> AppAppearancePreference {
        AppAppearancePreference(rawValue: rawValue) ?? .system
    }
}

// MARK: - Screen Background

/// The canvas behind every screen: blue-black midnight atmosphere in dark
/// mode, a soft warm-to-cool gradient in light mode (per the light palette
/// spec — flat cream reads cheap, the gradient reads like paper).
public struct SpendWiseScreenBackground: View {
    @Environment(\.colorScheme) private var colorScheme

    public init() {}

    public var body: some View {
        ZStack {
            LinearGradient(
                colors: [
                    SpendWiseColors.backgroundGradientTop,
                    SpendWiseColors.background,
                    SpendWiseColors.backgroundGradientBottom
                ],
                startPoint: .top,
                endPoint: .bottom
            )

            if colorScheme == .dark {
                // The original theme's atmosphere, rebuilt from screenshots:
                // a soft blue light source above, and a teal-green glow
                // pooling in the BOTTOM-LEFT corner — the asymmetry is what
                // made the old canvas feel alive instead of mirrored.
                RadialGradient(
                    colors: [
                        rgb(0x2F7DFF).opacity(0.10),
                        Color.clear
                    ],
                    center: .top,
                    startRadius: 10,
                    endRadius: 420
                )
                .blendMode(.screen)

                RadialGradient(
                    colors: [
                        rgb(0x3FBFA0).opacity(0.07),
                        Color.clear
                    ],
                    center: .bottomLeading,
                    startRadius: 20,
                    endRadius: 480
                )
                .blendMode(.screen)

            }
        }
    }
}

public extension View {
    /// Standard full-bleed screen background. Use instead of
    /// `.spendWiseScreenBackground()`.
    func spendWiseScreenBackground() -> some View {
        background(SpendWiseScreenBackground().ignoresSafeArea())
    }

    /// Soft accent glow for a single hero element — the balance number, the
    /// primary CTA. Used sparingly, this is what makes one element look lit
    /// from within against black. Don't sprinkle it everywhere.
    func spendWiseAccentGlow(
        _ color: Color = SpendWiseColors.accentPrimary,
        radius: CGFloat = 22,
        opacity: Double = 0.4
    ) -> some View {
        shadow(color: color.opacity(opacity), radius: radius)
    }
}

// MARK: - Typography (Dynamic Type)

public enum SpendWiseFont {
    /// Use this for any place that genuinely needs an explicit base size.
    /// `Font.system(size:)` is fixed-size in practice; `custom(..., relativeTo:)`
    /// keeps the current visual scale while opting into Dynamic Type.
    public static func scaled(
        size: CGFloat,
        weight: Font.Weight = .regular,
        design: Font.Design = .default,
        relativeTo relativeTextStyle: Font.TextStyle? = nil
    ) -> Font {
        let style = relativeTextStyle ?? textStyle(for: size)

        // Non-default designs (rounded/monospaced/serif) can't be reached
        // through `Font.custom` — "SF Pro Rounded" is not a resolvable font
        // name on iOS, so every rounded token silently fell back to plain
        // SF Pro (thin, narrow money everywhere). Build the real design via
        // UIKit's descriptor and wrap it in UIFontMetrics for Dynamic Type.
        #if canImport(UIKit)
        if design != .default {
            let base = UIFont.systemFont(ofSize: size, weight: uiWeight(for: weight))
            let designed = base.fontDescriptor.withDesign(uiDesign(for: design))
                .map { UIFont(descriptor: $0, size: size) } ?? base
            let metrics = UIFontMetrics(forTextStyle: uiTextStyle(for: style))
            return Font(metrics.scaledFont(for: designed))
        }
        #else
        if design != .default {
            return Font.system(size: size, weight: weight, design: design)
        }
        #endif

        return Font.custom(
            systemFontName(for: design),
            size: size,
            relativeTo: style
        )
        .weight(weight)
    }

    #if canImport(UIKit)
    private static func uiWeight(for weight: Font.Weight) -> UIFont.Weight {
        switch weight {
        case .ultraLight: return .ultraLight
        case .thin: return .thin
        case .light: return .light
        case .regular: return .regular
        case .medium: return .medium
        case .semibold: return .semibold
        case .bold: return .bold
        case .heavy: return .heavy
        case .black: return .black
        default: return .regular
        }
    }

    private static func uiDesign(for design: Font.Design) -> UIFontDescriptor.SystemDesign {
        switch design {
        case .rounded: return .rounded
        case .serif: return .serif
        case .monospaced: return .monospaced
        case .default: return .default
        @unknown default: return .default
        }
    }

    private static func uiTextStyle(for style: Font.TextStyle) -> UIFont.TextStyle {
        switch style {
        case .largeTitle: return .largeTitle
        case .title: return .title1
        case .title2: return .title2
        case .title3: return .title3
        case .headline: return .headline
        case .subheadline: return .subheadline
        case .body: return .body
        case .callout: return .callout
        case .footnote: return .footnote
        case .caption: return .caption1
        case .caption2: return .caption2
        default: return .body
        }
    }
    #endif

    /// Hero amount display (e.g. dashboard total). Scales with Dynamic Type.
    /// (The old `largeTitle(_ size:)` silently ignored its size parameter —
    /// use `heroAmount` / `heroAmountCompact` for explicit sizing intent.)
    public static let largeTitle: Font = scaled(size: 34, weight: .bold, design: .rounded, relativeTo: .largeTitle)

    /// Dashboard-sized hero amount — the single biggest number in the app.
    /// Scales relative to `.largeTitle`; still pair with `minimumScaleFactor`
    /// + `lineLimit(1)` so long amounts shrink instead of clipping.
    public static let heroAmount: Font = scaled(size: 52, weight: .bold, design: .rounded, relativeTo: .largeTitle)

    /// Sheet-sized hero amount (~34pt at default). For composer / sheet primary numbers.
    public static let heroAmountCompact: Font = scaled(size: 36, weight: .bold, design: .rounded, relativeTo: .title)

    /// Card hero number (~28pt at default). For sub-section amounts inside cards.
    public static let sectionAmount: Font = scaled(size: 28, weight: .bold, design: .rounded, relativeTo: .title2)

    public static let title: Font = scaled(size: 28, weight: .bold, design: .rounded, relativeTo: .title)
    public static let title2: Font = scaled(size: 22, weight: .bold, design: .rounded, relativeTo: .title2)
    public static let headline: Font = scaled(size: 20, weight: .semibold, relativeTo: .title3)
    public static let subheadline: Font = scaled(size: 17, weight: .semibold, relativeTo: .headline)
    public static let body: Font = scaled(size: 17, weight: .medium, relativeTo: .body)
    public static let callout: Font = scaled(size: 16, weight: .medium, relativeTo: .callout)
    // Captions whisper (regular weight) so heroes can speak — screens feel
    // dense when everything carries the same visual mass.
    public static let caption: Font = scaled(size: 12, weight: .regular, relativeTo: .caption)
    public static let label: Font = scaled(size: 11, weight: .semibold, relativeTo: .caption2)
    public static let amount: Font = scaled(size: 18, weight: .semibold, design: .rounded, relativeTo: .body)

    /// Inline money in rows and summaries (~17pt heavy rounded). Amounts are
    /// the app's subject — they never borrow a text font and never look thin.
    public static let moneyCallout: Font = scaled(size: 16, weight: .semibold, design: .rounded, relativeTo: .callout)
    /// Small money in captions, chips, and bill lines (~13pt bold rounded).
    public static let moneyCaption: Font = scaled(size: 13, weight: .semibold, design: .rounded, relativeTo: .caption)

    private static func textStyle(for size: CGFloat) -> Font.TextStyle {
        switch size {
        case 34...:
            return .largeTitle
        case 28..<34:
            return .title
        case 22..<28:
            return .title2
        case 20..<22:
            return .title3
        case 17..<20:
            return .headline
        case 15..<17:
            return .body
        case 13..<15:
            return .callout
        case 11..<13:
            return .caption
        default:
            return .caption2
        }
    }

    private static func systemFontName(for design: Font.Design) -> String {
        switch design {
        case .rounded:
            return "SF Pro Rounded"
        case .serif:
            return ".NewYork"
        case .monospaced:
            return ".AppleSystemUIFontMonospaced"
        case .default:
            return ".AppleSystemUIFont"
        @unknown default:
            return ".AppleSystemUIFont"
        }
    }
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
    // RULE: every animation in the app uses one of these tokens (or a
    // MotionGrammar verb). Raw durations are allowed ONLY inside dedicated
    // choreography (onboarding, receipt stamp, auth entrance) where timing
    // IS the design.
    public static let snappy: Animation = .easeInOut(duration: 0.15)
    /// 0.2s — toggles, state changes, small UI updates.
    public static let quick: Animation = .easeInOut(duration: 0.2)
    /// 0.3s — standard transitions, list changes, segment switches.
    public static let standard: Animation = .easeInOut(duration: 0.3)
    /// 0.4s — sheet presentations, large state changes.
    public static let emphasized: Animation = .easeInOut(duration: 0.4)

    /// The universal press feel — every button's tap-down/tap-up rides this,
    /// so the whole app's tactility is tuned from one line. Snappy and a touch
    /// springy so a tap feels physical, not mushy.
    public static let press: Animation = .spring(response: 0.3, dampingFraction: 0.7)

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

extension View {
    /// The pinned-dock lift: one upward shadow shared by every bottom dock
    /// (keypad, composer) so "floats above the page" always looks the same.
    public func spendWiseDockShadow() -> some View {
        shadow(color: .black.opacity(0.12), radius: 12, y: -4)
    }

    /// Apple HIG floor: visuals may be small, hit areas may not. Wraps a
    /// small control's LABEL so the tappable region is at least 44pt while
    /// the drawing stays its designed size. Apply inside the Button/Menu
    /// label — hit testing follows the label's bounds.
    public func minTouchTarget(_ side: CGFloat = 44) -> some View {
        frame(minWidth: side, minHeight: side)
            .contentShape(Rectangle())
    }
}

// STRICT ELEVATION RULE — depth is information, not decoration:
//   flat     page background, section headers, metadata
//   base     the everyday interactive card
//   raised   selected or currently-relevant content ONLY (a request that
//            needs an answer, the entry being composed, the card being
//            explained) — never a whole screen of raised cards
//   floating sheets, toasts, persistent composers — things above the page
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
        // BORDER DIET: the everyday card draws no outline — its fill, top
        // gloss, specular edge, and shadow carry the depth. Outlines are
        // reserved for surfaces that float above other content.
        case .flat, .base: return .clear
        case .raised, .floating: return SpendWiseColors.surfaceBorder
        }
    }

    /// Top-down gloss baked into the fill so surfaces read as lit metal.
    /// Clear for `.flat` (no surface to light).
    public var topGloss: Color {
        switch self {
        case .flat: return .clear
        case .base, .raised, .floating: return SpendWiseColors.surfaceTopGloss
        }
    }

    public var strokeWidth: CGFloat {
        switch self {
        case .flat, .base: return 0
        case .raised, .floating: return 0.5
        }
    }

    /// Both modes lift cards the same way: solid fill + hairline + a soft
    /// drop shadow (light: black 7%; dark: black 28% — ink swallows soft
    /// shadows, so it needs more). One depth language everywhere.
    public var shadow: (color: Color, radius: CGFloat, y: CGFloat)? {
        switch self {
        case .flat:
            return nil
        case .base, .raised:
            return (SpendWiseColors.lightOnlyCardShadow, 16, 6)
        case .floating:
            return (SpendWiseColors.floatingShadow, 12, 4)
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
            // Base fill + a top-down gloss baked in: the surface reads as lit
            // from above (brushed-metal depth) instead of a flat painted panel.
            .background(
                shape
                    .fill(level.fill)
                    .overlay(
                        shape.fill(
                            LinearGradient(
                                colors: [level.topGloss, .clear],
                                startPoint: .top,
                                endPoint: .bottom
                            )
                        )
                    )
            )
            .overlay(shape.strokeBorder(level.stroke, lineWidth: level.strokeWidth))
            // Specular edge: a bright hairline along the TOP that fades down the
            // sides — the single biggest "milled metal" cue on dark surfaces.
            .overlay(
                shape.strokeBorder(
                    LinearGradient(
                        colors: [SpendWiseColors.surfaceSheenTop, SpendWiseColors.surfaceSheenBottom],
                        startPoint: .top,
                        endPoint: .bottom
                    ),
                    lineWidth: level.strokeWidth
                )
            )
            .clipShape(shape)
            // SCROLL PERF: cast the drop shadow from the shape's PATH, not
            // from the clipped content's alpha. Shadowing clipped content
            // forces Core Animation to re-rasterize each card every frame
            // during a scroll (the app's main list stutter). A shape placed
            // BEHIND the opaque card — same geometry — gives an identical
            // shadow that CA derives from the path directly, for near-free.
            .background(ElevationShadow(shape: shape, fill: level.fill, shadow: level.shadow))
    }
}

private struct ElevationShadow: View {
    let shape: RoundedRectangle
    let fill: Color
    let shadow: (color: Color, radius: CGFloat, y: CGFloat)?

    var body: some View {
        if let s = shadow {
            // Opaque fill (hidden behind the card) so the shape casts a real
            // shadow; only the blurred spill shows past the card's edges.
            shape.fill(fill).shadow(color: s.color, radius: s.radius, y: s.y)
        }
    }
}

// MARK: - Spacing

public enum SpendWiseSpacing {
    public static let xs: CGFloat = 4
    public static let sm: CGFloat = 8
    public static let md: CGFloat = 12
    // Fine tokens above stay tight — chips and row internals keep their
    // precision. The coarse tokens below carry the app's breathing room:
    // gutters, section gaps, and card padding run ~20-25% more generous.
    public static let lg: CGFloat = 18
    public static let xl: CGFloat = 24
    public static let xxl: CGFloat = 30
    public static let xxxl: CGFloat = 40
}

// MARK: - Layout Rhythm
//
// Semantic spacing: SAY WHAT THE GAP IS, not how big it is. Screens that use
// these four tokens automatically share the same vertical rhythm — raw
// SpendWiseSpacing values in layout code are a smell.

public enum SpendWiseLayout {
    /// Vertical gap between sections on a screen (hero → cards → lists).
    public static let sectionGap: CGFloat = 28
    /// Inner padding of cards (GlassCard's default).
    public static let cardPadding = SpendWiseSpacing.lg      // 18
    /// Vertical padding of rows inside cards (pairs with 36–44pt content
    /// for a comfortable tap target).
    public static let rowVerticalPadding: CGFloat = 10
    /// Gap between adjacent buttons / action chips.
    public static let buttonGap = SpendWiseSpacing.md        // 12
    /// Horizontal screen margin.
    public static let screenMargin = SpendWiseSpacing.xl     // 24
}

// MARK: - Corner Radius

// ONE RADIUS SCALE — four sizes, each with a job. Reach for the role,
// not a number:
//   xl 24 — hero surfaces (covers, recap cards, sheet heroes)
//   lg 18 — the standard card
//   md 14 — buttons, inputs, controls
//   sm 12 — small inner elements (thumbnails, nested rows)
//   full  — pills and chips (always fully rounded)
public enum SpendWiseRadius {
    public static let sm: CGFloat = 12
    public static let md: CGFloat = 14
    public static let lg: CGFloat = 18
    public static let xl: CGFloat = 24
    public static let full: CGFloat = 999
}
#endif


// MARK: - Fraction hygiene
//
// Every progress bar multiplies a track width by a 0…1 fraction. A zero
// denominator upstream makes that fraction NaN or infinite — and NaN slips
// straight through min/max clamps into `.frame(width:)`, logging "Invalid
// frame dimension" and rendering garbage. One law: every fraction is
// sanitized AT THE SINK, so no caller can break a bar.
public extension Double {
    /// Finite and clamped to 0…1; non-finite collapses to 0.
    var sanitizedFraction: Double {
        guard isFinite else { return 0 }
        return Swift.min(Swift.max(self, 0), 1)
    }
}
