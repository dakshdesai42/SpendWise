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
    public static let textPrimary = Color.white
    public static let textSecondary = Color.white.opacity(0.6)
    public static let textTertiary = Color.white.opacity(0.35)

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

public enum SpendWiseAnimation {
    /// 0.2s — toggles, state changes, small UI updates
    public static let quick: Animation = .easeInOut(duration: 0.2)
    /// 0.3s — standard transitions, list changes
    public static let standard: Animation = .easeInOut(duration: 0.3)
    /// 0.4s — sheet presentations, large state changes
    public static let emphasized: Animation = .easeInOut(duration: 0.4)
    /// Spring — interactive elements
    public static let spring: Animation = .spring(response: 0.35, dampingFraction: 0.85)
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
