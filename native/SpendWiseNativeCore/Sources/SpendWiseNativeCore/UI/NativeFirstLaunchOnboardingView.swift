#if canImport(SwiftUI)
import SwiftUI

// MARK: - NativeFirstLaunchOnboardingView
//
// The first 30 seconds of the app's life. Four story pages that SHOW the
// app's three hooks — the magic bar, the streak flame, one-tap splitting —
// each with a live micro-demo in the app's own motion grammar, then a
// launchpad page with the four setup moves. Skippable at every moment;
// respectful of Reduce Motion throughout.

public struct NativeFirstLaunchOnboardingView: View {
    private let state: FirstLaunchOnboardingState
    private let onSelectStep: (FirstLaunchOnboardingStep) -> Void
    private let onFinish: () -> Void
    private let onSkip: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var currentPage = 0

    // Magic bar demo
    @State private var typedDemo = ""
    @State private var showDemoCard = false

    // Streak demo
    @State private var litDays = 0
    @State private var showFlame = false

    // Split demo
    @State private var showShares = false

    private static let demoPhrase = "chai 20 daily"
    private static let pageCount = 5

    public init(
        state: FirstLaunchOnboardingState,
        onSelectStep: @escaping (FirstLaunchOnboardingStep) -> Void,
        onFinish: @escaping () -> Void,
        onSkip: @escaping () -> Void
    ) {
        self.state = state
        self.onSelectStep = onSelectStep
        self.onFinish = onFinish
        self.onSkip = onSkip
    }

    public var body: some View {
        VStack(spacing: 0) {
            topBar

            TabView(selection: $currentPage) {
                welcomePage.tag(0)
                magicBarPage.tag(1)
                streakPage.tag(2)
                splitPage.tag(3)
                launchpadPage.tag(4)
            }
            #if os(iOS)
            .tabViewStyle(.page(indexDisplayMode: .never))
            #endif
            .animation(SpendWiseMotionGrammar.morph, value: currentPage)

            bottomControls
        }
        .spendWiseScreenBackground()
        .task(id: currentPage) {
            await runPageDemo(currentPage)
        }
    }

    // MARK: - Chrome

    private var topBar: some View {
        HStack {
            Spacer()
            Button("Skip") { onSkip() }
                .font(SpendWiseFont.callout)
                .foregroundStyle(SpendWiseColors.textTertiary)
                .padding(.horizontal, SpendWiseSpacing.xl)
                .padding(.top, SpendWiseSpacing.lg)
                .accessibilityLabel("Skip onboarding")
        }
    }

    private var bottomControls: some View {
        VStack(spacing: SpendWiseSpacing.lg) {
            pageDots

            if currentPage < Self.pageCount - 1 {
                PrimaryButton(currentPage == 0 ? "Show me" : "Next") {
                    HapticFeedback.light()
                    withAnimation(SpendWiseMotionGrammar.morph) {
                        currentPage += 1
                    }
                }
            } else {
                PrimaryButton(state.isComplete ? "Start using SpendWise" : "Finish setup later") {
                    onFinish()
                }
            }
        }
        .padding(.horizontal, SpendWiseSpacing.xl)
        .padding(.bottom, SpendWiseSpacing.xl)
        .padding(.top, SpendWiseSpacing.md)
    }

    private var pageDots: some View {
        HStack(spacing: 8) {
            ForEach(0..<Self.pageCount, id: \.self) { index in
                Capsule()
                    .fill(index == currentPage ? SpendWiseColors.accentBlue : SpendWiseColors.surfaceBorder)
                    .frame(width: index == currentPage ? 22 : 7, height: 7)
                    .animation(SpendWiseMotionGrammar.arrive, value: currentPage)
            }
        }
        .accessibilityLabel("Page \(currentPage + 1) of \(Self.pageCount)")
    }

    /// Shared page scaffold: demo stage on top, statement below.
    private func page<Stage: View>(
        title: String,
        subtitle: String,
        @ViewBuilder stage: () -> Stage
    ) -> some View {
        VStack(spacing: SpendWiseSpacing.xxl) {
            Spacer(minLength: 0)
            stage()
                .frame(maxWidth: .infinity)
                .frame(height: 240)
            VStack(spacing: SpendWiseSpacing.md) {
                Text(title)
                    .font(SpendWiseFont.title)
                    .foregroundStyle(SpendWiseColors.textPrimary)
                    .multilineTextAlignment(.center)
                Text(subtitle)
                    .font(SpendWiseFont.callout)
                    .foregroundStyle(SpendWiseColors.textSecondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, SpendWiseSpacing.xxl)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, SpendWiseSpacing.xl)
    }

    // MARK: - Page 0: Welcome

    private var welcomePage: some View {
        page(
            title: "Know where it goes.",
            subtitle: "SpendWise turns everyday spending into plain sentences — what you spent, where, and what's left."
        ) {
            ZStack {
                Circle()
                    .fill(
                        RadialGradient(
                            colors: [SpendWiseColors.accentBlue.opacity(0.35), .clear],
                            center: .center,
                            startRadius: 10,
                            endRadius: 130
                        )
                    )
                    .frame(width: 260, height: 260)

                VStack(spacing: SpendWiseSpacing.md) {
                    Image(systemName: "creditcard.fill")
                        .font(SpendWiseFont.scaled(size: 44, weight: .semibold))
                        .foregroundStyle(SpendWiseColors.accentBlue)
                    Text("SpendWise")
                        .font(SpendWiseFont.largeTitle)
                        .foregroundStyle(SpendWiseColors.textPrimary)
                }
            }
            .accessibilityHidden(true)
        }
    }

    // MARK: - Page 1: Magic bar

    private var magicBarPage: some View {
        page(
            title: "Type it like you'd say it.",
            subtitle: "One line — amount, place, and when. SpendWise fills in the rest, category included."
        ) {
            VStack(spacing: SpendWiseSpacing.lg) {
                // Mock magic bar with a typewriter demo.
                HStack(spacing: SpendWiseSpacing.md) {
                    Image(systemName: "sparkles")
                        .font(SpendWiseFont.scaled(size: 16, weight: .medium))
                        .foregroundStyle(SpendWiseColors.accentBlue)
                    Text(typedDemo.isEmpty ? " " : typedDemo)
                        .font(SpendWiseFont.headline)
                        .foregroundStyle(SpendWiseColors.textPrimary)
                    if !showDemoCard {
                        Rectangle()
                            .fill(SpendWiseColors.accentBlue)
                            .frame(width: 2, height: 20)
                    }
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, SpendWiseSpacing.lg)
                .padding(.vertical, SpendWiseSpacing.lg)
                .background(SpendWiseColors.surface)
                .clipShape(RoundedRectangle(cornerRadius: SpendWiseRadius.md, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: SpendWiseRadius.md, style: .continuous)
                        .strokeBorder(SpendWiseColors.accentBlue.opacity(0.5), lineWidth: 1.5)
                )

                // The parsed entry drops in, exactly like the real thing.
                if showDemoCard {
                    GlassCard(cornerRadius: SpendWiseRadius.lg, padding: SpendWiseSpacing.lg, elevation: .raised) {
                        HStack(spacing: SpendWiseSpacing.md) {
                            ZStack {
                                Circle()
                                    .fill(SpendWiseColors.accentOrange.opacity(0.15))
                                    .frame(width: 42, height: 42)
                                Image(systemName: "cup.and.saucer.fill")
                                    .font(SpendWiseFont.scaled(size: 17, weight: .semibold))
                                    .foregroundStyle(SpendWiseColors.accentOrange)
                            }
                            VStack(alignment: .leading, spacing: 3) {
                                Text("Chai")
                                    .font(SpendWiseFont.subheadline)
                                    .foregroundStyle(SpendWiseColors.textPrimary)
                                HStack(spacing: 4) {
                                    Text("Food")
                                    Text("·")
                                    Image(systemName: "arrow.trianglehead.2.clockwise")
                                        .font(.caption2)
                                    Text("Daily")
                                }
                                .font(SpendWiseFont.caption)
                                .foregroundStyle(SpendWiseColors.textSecondary)
                            }
                            Spacer(minLength: 0)
                            Text(CurrencyFormatter.format(20, currencyCode: state.currencyCode))
                                .font(SpendWiseFont.sectionAmount)
                                .foregroundStyle(SpendWiseColors.accentBlue)
                        }
                    }
                    .transition(SpendWiseMotionGrammar.drop)
                }
                Spacer(minLength: 0)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Demo: typing chai 20 daily creates a Food entry of 20 that repeats daily.")
        }
    }

    // MARK: - Page 2: Streak

    private var streakPage: some View {
        page(
            title: "One log a day keeps the flame.",
            subtitle: "Log anything once a day and your streak grows. Small habit, full picture."
        ) {
            VStack(spacing: SpendWiseSpacing.xl) {
                ZStack {
                    Circle()
                        .fill(
                            RadialGradient(
                                colors: [SpendWiseColors.accentOrange.opacity(showFlame ? 0.3 : 0), .clear],
                                center: .center,
                                startRadius: 5,
                                endRadius: 90
                            )
                        )
                        .frame(width: 180, height: 180)

                    Image(systemName: "flame.fill")
                        .font(SpendWiseFont.scaled(size: 56, weight: .semibold))
                        .foregroundStyle(SpendWiseColors.accentOrange)
                        .scaleEffect(showFlame ? 1 : 0.3)
                        .opacity(showFlame ? 1 : 0)
                        .animation(SpendWiseMotionGrammar.stamp, value: showFlame)
                }

                HStack(spacing: SpendWiseSpacing.md) {
                    ForEach(0..<7, id: \.self) { day in
                        Circle()
                            .fill(day < litDays ? SpendWiseColors.accentOrange : SpendWiseColors.surface)
                            .overlay(
                                Circle().strokeBorder(
                                    day < litDays ? SpendWiseColors.accentOrange.opacity(0.4) : SpendWiseColors.surfaceBorder,
                                    lineWidth: 1
                                )
                            )
                            .frame(width: 16, height: 16)
                            .animation(SpendWiseMotionGrammar.arrive, value: litDays)
                    }
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Demo: seven daily logs light the streak flame.")
        }
    }

    // MARK: - Page 3: Split

    private var splitPage: some View {
        page(
            title: "Split it in one tap.",
            subtitle: "Dinners, trips, rent — share any expense with friends and settle up without the spreadsheet."
        ) {
            VStack(spacing: SpendWiseSpacing.lg) {
                GlassCard(cornerRadius: SpendWiseRadius.lg, padding: SpendWiseSpacing.lg, elevation: .raised) {
                    HStack(spacing: SpendWiseSpacing.md) {
                        ZStack {
                            Circle()
                                .fill(SpendWiseColors.accentBlue.opacity(0.15))
                                .frame(width: 42, height: 42)
                            Image(systemName: "fork.knife")
                                .font(SpendWiseFont.scaled(size: 17, weight: .semibold))
                                .foregroundStyle(SpendWiseColors.accentBlue)
                        }
                        VStack(alignment: .leading, spacing: 3) {
                            Text("Dinner")
                                .font(SpendWiseFont.subheadline)
                                .foregroundStyle(SpendWiseColors.textPrimary)
                            Text("with Aarav")
                                .font(SpendWiseFont.caption)
                                .foregroundStyle(SpendWiseColors.textSecondary)
                        }
                        Spacer(minLength: 0)
                        Text(CurrencyFormatter.format(800, currencyCode: state.currencyCode))
                            .font(SpendWiseFont.sectionAmount)
                            .foregroundStyle(SpendWiseColors.textPrimary)
                    }
                }

                if showShares {
                    HStack(spacing: SpendWiseSpacing.md) {
                        shareChip(name: "You", amount: 400)
                        shareChip(name: "Aarav", amount: 400)
                    }
                    .transition(SpendWiseMotionGrammar.fold)
                }
                Spacer(minLength: 0)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Demo: an 800 dinner splits into two shares of 400 each.")
        }
    }

    private func shareChip(name: String, amount: Decimal) -> some View {
        VStack(spacing: 4) {
            Text(name)
                .font(SpendWiseFont.caption)
                .foregroundStyle(SpendWiseColors.textSecondary)
            Text(CurrencyFormatter.format(amount, currencyCode: state.currencyCode))
                .font(SpendWiseFont.moneyCallout)
                .foregroundStyle(SpendWiseColors.accentGreen)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, SpendWiseSpacing.md)
        .background(SpendWiseColors.surface)
        .clipShape(RoundedRectangle(cornerRadius: SpendWiseRadius.md, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: SpendWiseRadius.md, style: .continuous)
                .strokeBorder(SpendWiseColors.accentGreen.opacity(0.25), lineWidth: 1)
        )
    }

    // MARK: - Page 4: Launchpad

    private var launchpadPage: some View {
        ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: SpendWiseSpacing.lg) {
                VStack(alignment: .leading, spacing: SpendWiseSpacing.sm) {
                    Text("Your first four moves")
                        .font(SpendWiseFont.title)
                        .foregroundStyle(SpendWiseColors.textPrimary)
                    Text("\(state.completedSteps) of \(state.totalSteps) done — each takes under a minute.")
                        .font(SpendWiseFont.callout)
                        .foregroundStyle(SpendWiseColors.textSecondary)
                }
                .padding(.top, SpendWiseSpacing.md)

                BudgetProgressBar(
                    progress: launchpadProgress,
                    height: 8,
                    tint: SpendWiseColors.accentGreen
                )
                .accessibilityLabel("Setup progress \(state.completedSteps) of \(state.totalSteps)")

                ForEach(FirstLaunchOnboardingStep.allCases) { step in
                    stepRow(step)
                }
            }
            .padding(.horizontal, SpendWiseSpacing.xl)
            .padding(.bottom, SpendWiseSpacing.lg)
        }
    }

    private var launchpadProgress: Double {
        guard state.totalSteps > 0 else { return 0 }
        return Double(state.completedSteps) / Double(state.totalSteps)
    }

    private func stepRow(_ step: FirstLaunchOnboardingStep) -> some View {
        let isComplete = state.isComplete(step)

        return Button {
            HapticFeedback.light()
            onSelectStep(step)
        } label: {
            GlassCard(cornerRadius: SpendWiseRadius.md, padding: SpendWiseSpacing.lg) {
                HStack(spacing: SpendWiseSpacing.md) {
                    ZStack {
                        Circle()
                            .fill((isComplete ? SpendWiseColors.accentGreen : SpendWiseColors.accentBlue).opacity(0.15))
                            .frame(width: 42, height: 42)
                        Image(systemName: isComplete ? "checkmark.circle.fill" : step.icon)
                            .font(SpendWiseFont.scaled(size: 18, weight: .semibold))
                            .foregroundStyle(isComplete ? SpendWiseColors.accentGreen : SpendWiseColors.accentBlue)
                    }

                    VStack(alignment: .leading, spacing: 3) {
                        Text(step.title)
                            .font(SpendWiseFont.callout)
                            .foregroundStyle(SpendWiseColors.textPrimary)
                        Text(stepDetailText(for: step))
                            .font(SpendWiseFont.caption)
                            .foregroundStyle(SpendWiseColors.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                            .multilineTextAlignment(.leading)
                    }

                    Spacer(minLength: SpendWiseSpacing.sm)

                    Image(systemName: "chevron.right")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(SpendWiseColors.textTertiary)
                }
            }
        }
        .buttonStyle(.spendWiseTappable)
        .accessibilityLabel("\(step.title). \(stepDetailText(for: step))\(isComplete ? " Complete." : "")")
    }

    private func stepDetailText(for step: FirstLaunchOnboardingStep) -> String {
        if state.isComplete(step) {
            switch step {
            case .currency:
                return "Currency is set to \(state.currencyCode)."
            case .budget:
                return "A monthly budget is active."
            case .firstExpense:
                return "Your activity has started."
            case .recurringBill:
                return "At least one recurring bill is tracked."
            }
        }
        return step.subtitle
    }

    // MARK: - Demo choreography

    /// Runs the active page's micro-demo. Cancels automatically when the
    /// page changes (task is keyed on currentPage). Reduce Motion shows
    /// the finished state instantly.
    private func runPageDemo(_ pageIndex: Int) async {
        switch pageIndex {
        case 1:
            if reduceMotion {
                typedDemo = Self.demoPhrase
                showDemoCard = true
                return
            }
            // Loop the typewriter while the page is visible.
            while !Task.isCancelled {
                typedDemo = ""
                showDemoCard = false
                try? await Task.sleep(nanoseconds: 500_000_000)
                for char in Self.demoPhrase {
                    guard !Task.isCancelled else { return }
                    typedDemo.append(char)
                    HapticFeedback.light()
                    try? await Task.sleep(nanoseconds: 90_000_000)
                }
                try? await Task.sleep(nanoseconds: 350_000_000)
                guard !Task.isCancelled else { return }
                withAnimation(SpendWiseMotionGrammar.arrive) { showDemoCard = true }
                try? await Task.sleep(nanoseconds: 2_600_000_000)
            }
        case 2:
            if reduceMotion {
                litDays = 7
                showFlame = true
                return
            }
            litDays = 0
            showFlame = false
            try? await Task.sleep(nanoseconds: 400_000_000)
            for day in 1...7 {
                guard !Task.isCancelled else { return }
                litDays = day
                HapticFeedback.light()
                try? await Task.sleep(nanoseconds: 180_000_000)
            }
            guard !Task.isCancelled else { return }
            showFlame = true
            HapticFeedback.success()
        case 3:
            if reduceMotion {
                showShares = true
                return
            }
            showShares = false
            try? await Task.sleep(nanoseconds: 700_000_000)
            guard !Task.isCancelled else { return }
            withAnimation(SpendWiseMotionGrammar.arrive) { showShares = true }
        default:
            break
        }
    }
}
#endif
