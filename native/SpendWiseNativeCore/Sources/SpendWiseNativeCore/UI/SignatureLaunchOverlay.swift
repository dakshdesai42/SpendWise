#if canImport(SwiftUI)
import SwiftUI

// MARK: - The Signature
//
// Opening the app = signing your ledger for the day. A cyan pen-tip glides
// along the baseline and the cursive wordmark appears behind it like ink;
// at the end of the word the pen lifts, hops, and lands as the sparkle
// dotting the flourish — one light haptic, then the mark drifts up toward
// its seat in the nav bar as the real Home (already painted from the
// snapshot cache) fades in beneath.
//
// Rules: never blocks (the app loads behind it from frame one), a tap
// skips it, Reduce Motion gets a plain crossfade, and it plays only on
// cold launch — the host creates it once per process.
public struct SignatureLaunchOverlay: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private let onFinished: () -> Void

    public init(onFinished: @escaping () -> Void) {
        self.onFinished = onFinished
    }

    /// 0…1 — how much of the signature the pen has written.
    @State private var reveal: CGFloat = 0
    /// The pen has lifted and landed as the flourish's sparkle.
    @State private var penLanded = false
    /// The mark is drifting up into the chrome; overlay is fading.
    @State private var settling = false
    @State private var finished = false

    public var body: some View {
        ZStack {
            SpendWiseColors.background.ignoresSafeArea()
            wordmark
                .scaleEffect(settling ? 0.55 : 1)
                .offset(y: settling ? -240 : 0)
        }
        .opacity(settling ? 0 : 1)
        .contentShape(Rectangle())
        .onTapGesture { finish() }
        .task { await choreograph() }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("SpendWise")
        .accessibilityHint("Double tap to skip the opening animation")
    }

    // MARK: Wordmark

    private var gradient: LinearGradient {
        LinearGradient(
            colors: [SpendWiseColors.accentBlue, SpendWiseColors.accentCyan],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
    }

    private var wordmark: some View {
        HStack(alignment: .firstTextBaseline, spacing: 0) {
            Text("Spend")
                .foregroundStyle(SpendWiseColors.textPrimary)
            Text("Wise")
                .foregroundStyle(gradient)
        }
        .font(.custom("SnellRoundhand-Black", size: 46))
        .shadow(color: SpendWiseColors.accentBlue.opacity(0.35), radius: 14)
        // Ink appears behind the moving pen: a leading-edge mask with a
        // soft feather so strokes emerge, not pop.
        .mask(
            GeometryReader { proxy in
                HStack(spacing: 0) {
                    Rectangle()
                        .frame(width: max(0, proxy.size.width * reveal))
                    LinearGradient(
                        colors: [.black, .clear],
                        startPoint: .leading,
                        endPoint: .trailing
                    )
                    .frame(width: 24)
                    Spacer(minLength: 0)
                }
            }
        )
        // The pen tip riding the baseline.
        .overlay(
            GeometryReader { proxy in
                Circle()
                    .fill(SpendWiseColors.accentCyan)
                    .frame(width: 7, height: 7)
                    .shadow(color: SpendWiseColors.accentCyan.opacity(0.8), radius: 6)
                    .position(
                        x: min(proxy.size.width, proxy.size.width * reveal + 10),
                        y: proxy.size.height * 0.58
                    )
                    .opacity(penLanded || reveal <= 0.01 ? 0 : 1)
            }
        )
        // Where the pen lands: the sparkle dotting the final flourish.
        .overlay(alignment: .topTrailing) {
            Image(systemName: "sparkle")
                .font(SpendWiseFont.scaled(size: 13, weight: .black))
                .foregroundStyle(SpendWiseColors.accentCyan)
                .shadow(color: SpendWiseColors.accentCyan.opacity(0.7), radius: 5)
                .offset(x: 6, y: -6)
                .opacity(penLanded ? 1 : 0)
                .scaleEffect(penLanded ? 1 : 0.3, anchor: .center)
        }
        .padding(.horizontal, SpendWiseSpacing.xl)
    }

    // MARK: Choreography

    private func choreograph() async {
        guard !reduceMotion else {
            // Calm variant: the full mark, a breath, a crossfade.
            reveal = 1
            penLanded = true
            try? await Task.sleep(nanoseconds: 650_000_000)
            finish()
            return
        }

        // Beat 1 — the pen writes (0.85s).
        withAnimation(.easeInOut(duration: 0.85)) {
            reveal = 1
        }
        try? await Task.sleep(nanoseconds: 900_000_000)
        guard !finished else { return }

        // Beat 2 — the pen lifts and lands as the sparkle. The signature's
        // finishing tap gets the finishing tap.
        HapticFeedback.light()
        withAnimation(SpendWiseAnimation.springTight) {
            penLanded = true
        }
        try? await Task.sleep(nanoseconds: 380_000_000)

        // Beat 3 — the mark drifts up into the chrome; Home is beneath.
        finish()
    }

    private func finish() {
        guard !finished else { return }
        finished = true
        withAnimation(.easeInOut(duration: 0.45)) {
            settling = true
        }
        Task {
            try? await Task.sleep(nanoseconds: 460_000_000)
            onFinished()
        }
    }
}
#endif
