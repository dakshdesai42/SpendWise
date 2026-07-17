#if canImport(SwiftUI)
import SwiftUI

// MARK: - SegmentedControl
//
// The app's shared segmented picker. Replaces the bespoke HStack-of-buttons
// pill in `NativePlanView` and anywhere else we want a segmented toggle that
// feels like the rest of the design system (glass-ish capsule, accent-blue
// selection, smooth animated indicator).
//
// Selection indicator uses `matchedGeometryEffect` so the blue capsule slides
// between segments instead of cross-fading — the subtle motion makes the
// segmented picker feel more premium than the iOS stock `.segmented` picker
// while still matching platform affordances.
//
// Generic over any `Hashable` value so callers can bind directly to their
// enum cases without stringly-typed workarounds.

public struct SegmentedControl<Value: Hashable>: View {
    public struct Segment: Identifiable {
        public let id: Value
        public let label: String

        public init(id: Value, label: String) {
            self.id = id
            self.label = label
        }
    }

    @Binding private var selection: Value
    private let segments: [Segment]
    @Namespace private var indicatorNamespace

    public init(selection: Binding<Value>, segments: [Segment]) {
        self._selection = selection
        self.segments = segments
    }

    public var body: some View {
        HStack(spacing: 0) {
            ForEach(segments) { segment in
                segmentButton(segment)
            }
        }
        .padding(3)
        .elevation(.base, cornerRadius: SpendWiseRadius.md)
    }

    private func segmentButton(_ segment: Segment) -> some View {
        let isSelected = selection == segment.id
        return Button {
            guard !isSelected else { return }
            HapticFeedback.selection()
            withAnimation(SpendWiseAnimation.spring) {
                selection = segment.id
            }
        } label: {
            Text(segment.label)
                .font(SpendWiseFont.subheadline)
                .foregroundStyle(isSelected ? Color.white : SpendWiseColors.textSecondary)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 10)
                .background(
                    ZStack {
                        if isSelected {
                            RoundedRectangle(cornerRadius: SpendWiseRadius.sm, style: .continuous)
                                .fill(SpendWiseColors.accentBlue.opacity(0.85))
                                .matchedGeometryEffect(id: "segmentedIndicator", in: indicatorNamespace)
                        }
                    }
                )
        }
        .buttonStyle(.spendWiseTappable)
        .accessibilityLabel(segment.label)
        .accessibilityAddTraits(isSelected ? [.isSelected, .isButton] : .isButton)
    }
}
#endif
