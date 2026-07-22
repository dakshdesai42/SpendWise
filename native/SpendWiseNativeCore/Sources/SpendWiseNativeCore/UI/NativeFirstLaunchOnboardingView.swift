#if canImport(SwiftUI)
import SwiftUI

// MARK: - NativeFirstLaunchOnboardingView
//
// The first 30 seconds of the app's life, redesigned as a night walk through
// the product. Five pages under one visual grammar:
//
//   0 WELCOME   — the brand mark under a slow orbit of category icons; the
//                 app introduces itself as a constellation of your spending.
//   1 MAGIC BAR — the typewriter demo, now with the parse made visible:
//                 amount / category / cadence chips stamp in before the
//                 entry card drops. Show the intelligence, not just the result.
//   2 STREAK    — a labeled week lights up day by day, a live counter climbs,
//                 and the flame stamps in on day seven.
//   3 SPLIT     — a dinner folds into two shares, then a "Settled up" pill
//                 stamps the moment closed.
//   4 LAUNCHPAD — a progress ring + four numbered moves; the CTA glows only
//                 when setup is complete.
//
// Chrome: a segmented progress rail on top (fills as you advance), one CTA
// below (one-primary-per-screen rule), Skip always available until the end.
// Every animation is a MotionGrammar verb or lives inside this file's
// choreography (raw durations are sanctioned here — timing IS the design).
// Reduce Motion collapses every demo to its finished state.

public struct NativeFirstLaunchOnboardingView: View {
    private let state: FirstLaunchOnboardingState
    private let onSelectStep: (FirstLaunchOnboardingStep) -> Void
    private let onFinish: () -> Void
    private let onSkip: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var currentPage = 0

    // Welcome orbit
    @State private var orbitAngle: Double = 0
    @State private var heroBreathing = false

    // Magic bar demo
    @State private var typedDemo = ""
    @State private var parsedChipCount = 0
    @State private var showDemoCard = false

    // Streak demo
    @State private var litDays = 0
    @State private var showFlame = false

    // Split demo
    @State private var showShares = false
    @State private var showSettled = false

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

    /// Segmented progress rail + Skip. The rail is the flow's map: five
    /// segments, filled through the current page, animating as you move.
    private var topBar: some View {
        HStack(spacing: SpendWiseSpacing.lg) {
            HStack(spacing: 6) {
                ForEach(0..<Self.pageCount, id: \.self) { index in
                    Capsule()
                        .fill(
                            index <= currentPage
                                ? SpendWiseColors.accentBlue
                                : SpendWiseColors.progressTrack
                        )
                        .frame(height: 4)
                        .animation(SpendWiseAnimation.standard, value: currentPage)
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Page \(currentPage + 1) of \(Self.pageCount)")

            Button("Skip") { onSkip() }
                .font(SpendWiseFont.callout)
                .foregroundStyle(SpendWiseColors.textTertiary)
                .opacity(currentPage == Self.pageCount - 1 ? 0 : 1)
                .disabled(currentPage == Self.pageCount - 1)
                .animation(SpendWiseAnimation.quick, value: currentPage)
                .accessibilityLabel("Skip onboarding")
        }
        .padding(.horizontal, SpendWiseSpacing.xl)
        .padding(.top, SpendWiseSpacing.lg)
    }

    private var bottomControls: some View {
        VStack(spacing: SpendWiseSpacing.lg) {
            if currentPage < Self.pageCount - 1 {
                PrimaryButton(currentPage == 0 ? "Show me" : "Continue") {
                    HapticFeedback.light()
                    withAnimation(SpendWiseMotionGrammar.morph) {
                        currentPage += 1
                    }
                }
            } else {
                PrimaryButton(state.isComplete ? "Start using SpendWise" : "Finish setup later") {
                    onFinish()
                }
                // The one glow: the finish line CTA breathes on the navy
                // night (clear in light mode via the adaptive token).
                .shadow(color: SpendWiseColors.primaryActionGlow, radius: 18, y: 4)
            }
        }
        .padding(.horizontal, SpendWiseSpacing.xl)
        .padding(.bottom, SpendWiseSpacing.xl)
        .padding(.top, SpendWiseSpacing.md)
    }

    /// Shared page scaffold: an ambient-lit demo stage on top, statement below.
    /// Each page hands in its accent so the room's light changes with the story.
    private func page<Stage: View>(
        title: String,
        subtitle: String,
        accent: Color,
        @ViewBuilder stage: () -> Stage
    ) -> some View {
        VStack(spacing: SpendWiseSpacing.xxl) {
            Spacer(minLength: 0)
            ZStack {
                stageGlow(accent)
                stage()
            }
            .frame(maxWidth: .infinity)
            .frame(height: 260)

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

    /// The stage's ambient light — a soft pool of the page's accent color.
    private func stageGlow(_ color: Color) -> some View {
        Circle()
            .fill(
                RadialGradient(
                    colors: [color.opacity(0.26), .clear],
                    center: .center,
                    startRadius: 10,
                    endRadius: 150
                )
            )
            .frame(width: 300, height: 300)
            .accessibilityHidden(true)
    }

    // MARK: - Page 0: Welcome (orbit)

    private static let orbitIcons: [(symbol: String, color: Color)] = [
        ("fork.knife", SpendWiseColors.accentOrange),
        ("cart.fill", SpendWiseColors.accentBlue),
        ("house.fill", SpendWiseColors.accentCyan),
        ("airplane", SpendWiseColors.accentGreen),
        ("cup.and.saucer.fill", SpendWiseColors.accentPink),
        ("gift.fill", SpendWiseColors.accentYellow)
    ]

    private var welcomePage: some View {
        page(
            title: "Know where it goes.",
            subtitle: "SpendWise turns everyday spending into plain sentences — what you spent, where, and what's left.",
            accent: SpendWiseColors.accentBlue
        ) {
            ZStack {
                // The orbit: six category moons circling the brand mark.
                ZStack {
                    Circle()
                        .strokeBorder(SpendWiseColors.surfaceBorder, lineWidth: 1)
                        .frame(width: 216, height: 216)

                    ForEach(Array(Self.orbitIcons.enumerated()), id: \.offset) { index, item in
                        orbitChip(symbol: item.symbol, color: item.color)
                            .offset(y: -108)
                            .rotationEffect(.degrees(Double(index) / Double(Self.orbitIcons.count) * 360))
                    }
                }
                .rotationEffect(.degrees(orbitAngle))

                // The brand mark: a gradient tile that breathes.
                RoundedRectangle(cornerRadius: SpendWiseRadius.lg, style: .continuous)
                    .fill(SpendWiseColors.primaryActionGradient)
                    .frame(width: 84, height: 84)
                    .overlay(
                        Image(systemName: "creditcard.fill")
                            .font(SpendWiseFont.scaled(size: 34, weight: .semibold))
                            .foregroundStyle(.white)
                    )
                    .shadow(color: SpendWiseColors.primaryActionGlow, radius: 22, y: 6)
                    .scaleEffect(heroBreathing ? 1.04 : 1)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("SpendWise. Spending categories orbiting the app icon.")
            .onAppear { startOrbit() }
        }
    }

    /// One orbiting category moon. Counter-rotated so the glyph stays upright
    /// while the ring turns. (The chip's own placement rotation is undone by
    /// the shared -orbitAngle; both ride the same animated value.)
    private func orbitChip(symbol: String, color: Color) -> some View {
        ZStack {
            Circle()
                .fill(SpendWiseColors.surface)
                .overlay(Circle().strokeBorder(SpendWiseColors.iconHairline, lineWidth: 1))
                .frame(width: 44, height: 44)
            Image(systemName: symbol)
                .font(SpendWiseFont.scaled(size: 17, weight: .semibold))
                .foregroundStyle(color)
        }
        .rotationEffect(.degrees(-orbitAngle))
    }

    private func startOrbit() {
        guard !reduceMotion, orbitAngle == 0 else { return }
        withAnimation(.linear(duration: 28).repeatForever(autoreverses: false)) {
            orbitAngle = 360
        }
        withAnimation(.easeInOut(duration: 2.4).repeatForever(autoreverses: true)) {
            heroBreathing = true
        }
    }

    // MARK: - Page 1: Magic bar

    private var magicBarPage: some View {
        page(
            title: "Type it like you'd say it.",
            subtitle: "One line — amount, place, and when. SpendWise reads it and files everything for you.",
            accent: SpendWiseColors.accentBlue
        ) {
            VStack(spacing: SpendWiseSpacing.lg) {
                // The magic bar, mid-thought.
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

                // The parse, made visible: what SpendWise understood, stamped
                // in piece by piece before the entry lands.
                HStack(spacing: SpendWiseSpacing.sm) {
                    if parsedChipCount > 0 {
                        parseChip(
                            icon: "banknote.fill",
                            label: CurrencyFormatter.format(20, currencyCode: state.currencyCode),
                            color: SpendWiseColors.accentGreen
                        )
                        .transition(SpendWiseMotionGrammar.stampIn)
                    }
                    if parsedChipCount > 1 {
                        parseChip(icon: "fork.knife", label: "Food", color: SpendWiseColors.accentOrange)
                            .transition(SpendWiseMotionGrammar.stampIn)
                    }
                    if parsedChipCount > 2 {
                        parseChip(icon: "repeat", label: "Daily", color: SpendWiseColors.accentBlue)
                            .transition(SpendWiseMotionGrammar.stampIn)
                    }
                }
                .frame(height: 32)

                // The entry card drops — the same verb a real expense uses.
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
            .accessibilityLabel("Demo: typing chai 20 daily is read as 20 for Food repeating daily, and becomes an entry.")
        }
    }

    private func parseChip(icon: String, label: String, color: Color) -> some View {
        HStack(spacing: 5) {
            Image(systemName: icon)
                .font(SpendWiseFont.scaled(size: 11, weight: .semibold))
            Text(label)
                .font(SpendWiseFont.moneyCaption)
        }
        .foregroundStyle(color)
        .padding(.horizontal, SpendWiseSpacing.md)
        .padding(.vertical, 6)
        .background(SpendWiseColors.surface)
        .clipShape(Capsule())
        .overlay(Capsule().strokeBorder(color.opacity(0.3), lineWidth: 1))
    }

    // MARK: - Page 2: Streak

    private static let weekLabels = ["S", "M", "T", "W", "T", "F", "S"]

    private var streakPage: some View {
        page(
            title: "One log a day keeps the flame.",
            subtitle: "Log anything once a day and your streak grows. Small habit, full picture.",
            accent: SpendWiseColors.accentOrange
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
                        .frame(width: 170, height: 170)

                    Image(systemName: "flame.fill")
                        .font(SpendWiseFont.scaled(size: 54, weight: .semibold))
                        .foregroundStyle(SpendWiseColors.accentOrange)
                        .scaleEffect(showFlame ? 1 : 0.3)
                        .opacity(showFlame ? 1 : 0)
                        .animation(SpendWiseMotionGrammar.stamp, value: showFlame)
                }

                // The counter climbs with the week.
                Text("\(litDays)-day streak")
                    .font(SpendWiseFont.moneyCallout)
                    .foregroundStyle(litDays > 0 ? SpendWiseColors.accentOrange : SpendWiseColors.textTertiary)
                    .contentTransition(.numericText(value: Double(litDays)))
                    .animation(SpendWiseAnimation.snappy, value: litDays)

                // A labeled week, lighting up day by day.
                HStack(spacing: SpendWiseSpacing.sm) {
                    ForEach(Array(Self.weekLabels.enumerated()), id: \.offset) { index, label in
                        let lit = index < litDays
                        Text(label)
                            .font(SpendWiseFont.label)
                            .foregroundStyle(lit ? SpendWiseColors.accentOrange : SpendWiseColors.textTertiary)
                            .frame(width: 32, height: 32)
                            .background(
                                RoundedRectangle(cornerRadius: SpendWiseRadius.sm, style: .continuous)
                                    .fill(lit ? SpendWiseColors.accentOrange.opacity(0.16) : SpendWiseColors.surface)
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: SpendWiseRadius.sm, style: .continuous)
                                    .strokeBorder(
                                        lit ? SpendWiseColors.accentOrange.opacity(0.4) : SpendWiseColors.surfaceBorder,
                                        lineWidth: 1
                                    )
                            )
                            .scaleEffect(lit ? 1 : 0.92)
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
            subtitle: "Dinners, trips, rent — share any expense with friends and settle up without the spreadsheet.",
            accent: SpendWiseColors.accentGreen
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

                if showSettled {
                    HStack(spacing: 6) {
                        Image(systemName: "checkmark.seal.fill")
                            .font(SpendWiseFont.scaled(size: 13, weight: .semibold))
                        Text("Settled up")
                            .font(SpendWiseFont.caption)
                    }
                    .foregroundStyle(SpendWiseColors.accentGreen)
                    .padding(.horizontal, SpendWiseSpacing.md)
                    .padding(.vertical, 6)
                    .background(SpendWiseColors.accentGreen.opacity(0.12))
                    .clipShape(Capsule())
                    .transition(SpendWiseMotionGrammar.stampIn)
                }
                Spacer(minLength: 0)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Demo: an 800 dinner splits into two shares of 400 each, then settles up.")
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
                HStack(spacing: SpendWiseSpacing.lg) {
                    progressRing

                    VStack(alignment: .leading, spacing: SpendWiseSpacing.xs) {
                        Text("Your first four moves")
                            .font(SpendWiseFont.title2)
                            .foregroundStyle(SpendWiseColors.textPrimary)
                        Text(state.isComplete
                             ? "All set — SpendWise is ready."
                             : "Each takes under a minute.")
                            .font(SpendWiseFont.callout)
                            .foregroundStyle(SpendWiseColors.textSecondary)
                    }
                }
                .padding(.top, SpendWiseSpacing.md)

                ForEach(Array(FirstLaunchOnboardingStep.allCases.enumerated()), id: \.element.id) { index, step in
                    stepRow(step, number: index + 1)
                }
            }
            .padding(.horizontal, SpendWiseSpacing.xl)
            .padding(.bottom, SpendWiseSpacing.lg)
        }
    }

    /// Setup progress as a ring — fills green as the four moves complete.
    private var progressRing: some View {
        ZStack {
            Circle()
                .stroke(SpendWiseColors.progressTrack, lineWidth: 6)
            Circle()
                .trim(from: 0, to: launchpadProgress.sanitizedFraction)
                .stroke(
                    SpendWiseColors.accentGreen,
                    style: StrokeStyle(lineWidth: 6, lineCap: .round)
                )
                .rotationEffect(.degrees(-90))
                .animation(SpendWiseAnimation.springSlow, value: launchpadProgress)
            Text("\(state.completedSteps)/\(state.totalSteps)")
                .font(SpendWiseFont.moneyCaption)
                .foregroundStyle(SpendWiseColors.textPrimary)
        }
        .frame(width: 60, height: 60)
        .accessibilityLabel("Setup progress \(state.completedSteps) of \(state.totalSteps)")
    }

    private var launchpadProgress: Double {
        guard state.totalSteps > 0 else { return 0 }
        return Double(state.completedSteps) / Double(state.totalSteps)
    }

    private func stepRow(_ step: FirstLaunchOnboardingStep, number: Int) -> some View {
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
                        if isComplete {
                            Image(systemName: "checkmark")
                                .font(SpendWiseFont.scaled(size: 16, weight: .bold))
                                .foregroundStyle(SpendWiseColors.accentGreen)
                        } else {
                            Image(systemName: step.icon)
                                .font(SpendWiseFont.scaled(size: 18, weight: .semibold))
                                .foregroundStyle(SpendWiseColors.accentBlue)
                        }
                    }

                    VStack(alignment: .leading, spacing: 3) {
                        Text(step.title)
                            .font(SpendWiseFont.callout)
                            .foregroundStyle(SpendWiseColors.textPrimary)
                            .strikethrough(isComplete, color: SpendWiseColors.textTertiary)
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
        .accessibilityLabel("Step \(number). \(step.title). \(stepDetailText(for: step))\(isComplete ? " Complete." : "")")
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
    //
    // Runs the active page's micro-demo. Cancels automatically when the page
    // changes (task is keyed on currentPage). Reduce Motion shows the
    // finished state instantly. Raw sleep durations are sanctioned here —
    // in onboarding, timing IS the design.

    private func runPageDemo(_ pageIndex: Int) async {
        switch pageIndex {
        case 1:
            if reduceMotion {
                typedDemo = Self.demoPhrase
                parsedChipCount = 3
                showDemoCard = true
                return
            }
            // Loop while the page is visible: type → parse → land → hold.
            while !Task.isCancelled {
                typedDemo = ""
                parsedChipCount = 0
                showDemoCard = false
                try? await Task.sleep(nanoseconds: 500_000_000)
                for char in Self.demoPhrase {
                    guard !Task.isCancelled else { return }
                    typedDemo.append(char)
                    HapticFeedback.light()
                    try? await Task.sleep(nanoseconds: 90_000_000)
                }
                try? await Task.sleep(nanoseconds: 300_000_000)
                for chip in 1...3 {
                    guard !Task.isCancelled else { return }
                    withAnimation(SpendWiseMotionGrammar.stamp) { parsedChipCount = chip }
                    HapticFeedback.light()
                    try? await Task.sleep(nanoseconds: 260_000_000)
                }
                try? await Task.sleep(nanoseconds: 200_000_000)
                guard !Task.isCancelled else { return }
                withAnimation(SpendWiseMotionGrammar.arrive) { showDemoCard = true }
                HapticFeedback.success()
                try? await Task.sleep(nanoseconds: 2_800_000_000)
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
                try? await Task.sleep(nanoseconds: 200_000_000)
            }
            guard !Task.isCancelled else { return }
            showFlame = true
            HapticFeedback.success()
        case 3:
            if reduceMotion {
                showShares = true
                showSettled = true
                return
            }
            showShares = false
            showSettled = false
            try? await Task.sleep(nanoseconds: 700_000_000)
            guard !Task.isCancelled else { return }
            withAnimation(SpendWiseMotionGrammar.arrive) { showShares = true }
            try? await Task.sleep(nanoseconds: 900_000_000)
            guard !Task.isCancelled else { return }
            withAnimation(SpendWiseMotionGrammar.stamp) { showSettled = true }
            HapticFeedback.success()
        default:
            break
        }
    }
}
#endif
