import SwiftUI

// MARK: - Hex Color Init

extension Color {
    init(hex: String) {
        let hex = hex.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
        var int: UInt64 = 0
        Scanner(string: hex).scanHexInt64(&int)

        let a, r, g, b: UInt64
        switch hex.count {
        case 3:
            (a, r, g, b) = (255, (int >> 8) * 17, (int >> 4 & 0xF) * 17, (int & 0xF) * 17)
        case 6:
            (a, r, g, b) = (255, int >> 16, int >> 8 & 0xFF, int & 0xFF)
        case 8:
            (a, r, g, b) = (int >> 24, int >> 16 & 0xFF, int >> 8 & 0xFF, int & 0xFF)
        default:
            (a, r, g, b) = (255, 0, 0, 0)
        }

        self.init(
            .sRGB,
            red: Double(r) / 255,
            green: Double(g) / 255,
            blue: Double(b) / 255,
            opacity: Double(a) / 255
        )
    }
}

// MARK: - App Theme Colors

extension Color {
    // Primary brand
    static let accentPrimary = Color(hex: "#2D8CFF")
    static let accentHover = Color(hex: "#247BE0")

    // Semantic
    static let success = Color(hex: "#32D74B")
    static let warning = Color(hex: "#FFD60A")
    static let danger = Color(hex: "#FF453A")

    // Surface (dark glass-morphism theme)
    static let surfacePrimary = Color(hex: "#000000")
    static let surfaceSecondary = Color(hex: "#1C1C1E")
    static let surfaceTertiary = Color(hex: "#2C2C2E")
    static let surfaceElevated = Color(hex: "#18181A")

    // Text
    static let textPrimary = Color.white
    static let textSecondary = Color.white.opacity(0.6)
    static let textTertiary = Color.white.opacity(0.4)

    // Borders
    static let borderSubtle = Color.white.opacity(0.06)
    static let borderLight = Color.white.opacity(0.08)
    static let borderMedium = Color.white.opacity(0.12)
}

// MARK: - Glass Morphism Modifiers

extension View {
    func glassCard(cornerRadius: CGFloat = 16) -> some View {
        self
            .background(
                RoundedRectangle(cornerRadius: cornerRadius)
                    .fill(Color.surfaceSecondary.opacity(0.85))
                    .background(
                        RoundedRectangle(cornerRadius: cornerRadius)
                            .fill(.ultraThinMaterial)
                    )
            )
            .overlay(
                RoundedRectangle(cornerRadius: cornerRadius)
                    .stroke(Color.borderLight, lineWidth: 1)
            )
    }

    func glassSurface(cornerRadius: CGFloat = 14) -> some View {
        self
            .background(
                RoundedRectangle(cornerRadius: cornerRadius)
                    .fill(Color.surfaceElevated)
            )
            .overlay(
                RoundedRectangle(cornerRadius: cornerRadius)
                    .stroke(Color.borderSubtle, lineWidth: 1)
            )
    }
}
