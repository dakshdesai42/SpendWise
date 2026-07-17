#if canImport(SwiftUI)
import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

// MARK: - SpendWise Motion Grammar
//
// Motion in SpendWise is a LANGUAGE, not decoration. Every animated event
// uses one of five verbs, and the same verb always means the same thing:
//
//   ┌──────────────────┬─────────────────────────────────────────────────┐
//   │ event            │ verb                                            │
//   ├──────────────────┼─────────────────────────────────────────────────┤
//   │ expense added    │ DROP   — the card falls into the timeline and   │
//   │                  │          settles with a soft spring             │
//   │ split added      │ FOLD   — the bill folds down into the group     │
//   │                  │          feed, like a ticket handed over        │
//   │ settlement       │ STAMP  — the receipt presses in, oversized      │
//   │                  │          then seated, like a rubber stamp       │
//   │ month change     │ MORPH  — numbers slide softly (numericText),    │
//   │                  │          charts re-shape under the same curve   │
//   │ theme switch     │ WASH   — the new mode sweeps down the screen    │
//   │                  │          like light changing in a room          │
//   └──────────────────┴─────────────────────────────────────────────────┘
//
// Rules:
//   1. New animated surfaces pick a verb from this table — never invent a
//      sixth curve for a first-class event.
//   2. Removal is always a quiet fade (events ARRIVE with character and
//      LEAVE without drama).
//   3. Reduce Motion collapses every verb to a plain cross-fade, here at
//      the grammar level — call sites never need to check.

public enum SpendWiseMotionGrammar {
    // MARK: Curves — the grammar's shared timing vocabulary.

    /// Arrival spring shared by drop/fold: enough bounce to feel physical,
    /// damped enough to feel expensive.
    public static let arrive: Animation = .spring(response: 0.48, dampingFraction: 0.8)

    /// Stamp: fast press, tiny overshoot — a thunk, not a bounce.
    public static let stamp: Animation = .spring(response: 0.32, dampingFraction: 0.62)

    /// Morph: soft, continuous re-shaping for numbers and charts on month
    /// change. Apply with `.animation(SpendWiseMotionGrammar.morph, value:)`.
    public static let morph: Animation = .spring(response: 0.55, dampingFraction: 0.9)

    /// How long the theme wash takes to sweep the screen.
    public static let washDuration: Double = 0.6

    private static var reduceMotion: Bool {
        #if canImport(UIKit)
        return UIAccessibility.isReduceMotionEnabled
        #else
        return false
        #endif
    }

    /// Quiet exit shared by every verb (rule 2).
    private static let quietExit: AnyTransition = .opacity

    // MARK: DROP — expense added

    public static var drop: AnyTransition {
        guard !reduceMotion else { return .opacity }
        return .asymmetric(
            insertion: .modifier(
                active: DropModifier(progress: 0),
                identity: DropModifier(progress: 1)
            ).animation(arrive),
            removal: quietExit
        )
    }

    private struct DropModifier: ViewModifier {
        var progress: Double
        func body(content: Content) -> some View {
            content
                .opacity(progress)
                .scaleEffect(0.94 + 0.06 * progress, anchor: .top)
                .offset(y: -26 * (1 - progress))
        }
    }

    // MARK: FOLD — split added

    public static var fold: AnyTransition {
        guard !reduceMotion else { return .opacity }
        return .asymmetric(
            insertion: .modifier(
                active: FoldModifier(progress: 0),
                identity: FoldModifier(progress: 1)
            ).animation(arrive),
            removal: quietExit
        )
    }

    private struct FoldModifier: ViewModifier {
        var progress: Double
        func body(content: Content) -> some View {
            content
                .opacity(progress < 0.15 ? 0 : progress)
                .rotation3DEffect(
                    .degrees(-72 * (1 - progress)),
                    axis: (x: 1, y: 0, z: 0),
                    anchor: .top,
                    perspective: 0.55
                )
        }
    }

    // MARK: STAMP — settlement recorded

    public static var stampIn: AnyTransition {
        guard !reduceMotion else { return .opacity }
        return .asymmetric(
            insertion: .modifier(
                active: StampModifier(progress: 0),
                identity: StampModifier(progress: 1)
            ).animation(stamp),
            removal: quietExit
        )
    }

    private struct StampModifier: ViewModifier {
        var progress: Double
        func body(content: Content) -> some View {
            content
                .opacity(progress)
                .scaleEffect(1.28 - 0.28 * progress)
                .rotationEffect(.degrees(-1.6 * (1 - progress)))
        }
    }

    // MARK: MORPH — month change (directional slide for whole sections)

    /// Direction: +1 when moving to a later month, -1 for earlier — content
    /// slides FROM where the user is heading, softly.
    public static func monthSlide(direction: Int) -> AnyTransition {
        guard !reduceMotion else { return .opacity }
        let from: Edge = direction >= 0 ? .trailing : .leading
        let to: Edge = direction >= 0 ? .leading : .trailing
        return .asymmetric(
            insertion: .move(edge: from).combined(with: .opacity).animation(morph),
            removal: .move(edge: to).combined(with: .opacity).animation(morph)
        )
    }
}

// MARK: - WASH — theme switch

/// A soft band of the destination theme's light sweeping down the screen
/// when the appearance changes — light changing in a room, not a hard cut.
/// Present it above everything for `washDuration + 0.2` and remove it; it
/// never blocks touches. Skipped entirely under Reduce Motion.
public struct SpendWiseThemeWash: View {
    @State private var swept = false

    public init() {}

    public var body: some View {
        GeometryReader { geo in
            LinearGradient(
                colors: [
                    Color.clear,
                    SpendWiseColors.backgroundGradientTop.opacity(0.9),
                    SpendWiseColors.background.opacity(0.55),
                    Color.clear
                ],
                startPoint: .top,
                endPoint: .bottom
            )
            .frame(height: geo.size.height * 0.9)
            .offset(y: swept ? geo.size.height * 1.1 : -geo.size.height * 0.95)
            .onAppear {
                withAnimation(.easeInOut(duration: SpendWiseMotionGrammar.washDuration)) {
                    swept = true
                }
            }
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    /// Whether the wash should run at all.
    public static var isEnabled: Bool {
        #if canImport(UIKit)
        return !UIAccessibility.isReduceMotionEnabled
        #else
        return true
        #endif
    }
}
#endif
