#if canImport(SwiftUI)
import SwiftUI

public struct GlassCard<Content: View>: View {
    private let cornerRadius: CGFloat
    private let padding: CGFloat
    private let elevationLevel: SpendWiseElevation
    private let content: Content

    public init(
        cornerRadius: CGFloat = SpendWiseRadius.lg,
        // The app's standard card padding (42 of 45 call sites use it) —
        // omit the parameter unless a card genuinely needs to differ.
        padding: CGFloat = SpendWiseLayout.cardPadding,
        elevation: SpendWiseElevation = .base,
        @ViewBuilder content: () -> Content
    ) {
        self.cornerRadius = cornerRadius
        self.padding = padding
        self.elevationLevel = elevation
        self.content = content()
    }

    public var body: some View {
        content
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .elevation(elevationLevel, cornerRadius: cornerRadius)
    }
}

public struct GlassCardModifier: ViewModifier {
    let cornerRadius: CGFloat
    let padding: CGFloat
    let elevation: SpendWiseElevation

    public func body(content: Content) -> some View {
        content
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .elevation(elevation, cornerRadius: cornerRadius)
    }
}

extension View {
    public func glassCard(
        cornerRadius: CGFloat = SpendWiseRadius.lg,
        padding: CGFloat = SpendWiseSpacing.xl,
        elevation: SpendWiseElevation = .base
    ) -> some View {
        modifier(GlassCardModifier(cornerRadius: cornerRadius, padding: padding, elevation: elevation))
    }
}
#endif
