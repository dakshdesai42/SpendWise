#if canImport(SwiftUI)
import SwiftUI

/// A short, responsive first-run story. It asks only for choices that visibly
/// change the experience, keeps permissions contextual, and never asks for
/// income, balances, contacts, or free-form financial details.
public struct NativeFirstLaunchOnboardingView: View {
    private enum Stage: Hashable {
        case welcome
        case goal
        case followUp
        case addMethod
        case checkIn
        case currency
        case ready
    }

    private let state: FirstLaunchOnboardingState
    private let onFinish: (OnboardingPersonalization) -> Void
    private let onSkip: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var currentStage: Stage = .welcome
    @State private var personalization: OnboardingPersonalization
    @State private var pipBreathing = false

    public init(
        state: FirstLaunchOnboardingState,
        initialPersonalization: OnboardingPersonalization = OnboardingPersonalization(),
        onFinish: @escaping (OnboardingPersonalization) -> Void,
        onSkip: @escaping () -> Void
    ) {
        self.state = state
        self.onFinish = onFinish
        self.onSkip = onSkip
        _personalization = State(initialValue: initialPersonalization)
    }

    public var body: some View {
        VStack(spacing: 0) {
            topBar

            ZStack {
                stageView(currentStage)
                    .id(currentStage)
                    .transition(
                        reduceMotion
                            ? .opacity
                            : .asymmetric(
                                insertion: .move(edge: .trailing).combined(with: .opacity),
                                removal: .move(edge: .leading).combined(with: .opacity)
                            )
                    )
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .clipped()

            bottomControls
        }
        .spendWiseScreenBackground()
        .onAppear {
            guard !reduceMotion else { return }
            withAnimation(.easeInOut(duration: 2.4).repeatForever(autoreverses: true)) {
                pipBreathing = true
            }
        }
    }

    // MARK: - Flow

    private var stages: [Stage] {
        var result: [Stage] = [.welcome, .goal]
        if personalization.goal != nil {
            result.append(.followUp)
        }
        result.append(contentsOf: [.addMethod, .checkIn, .currency, .ready])
        return result
    }

    private var currentIndex: Int {
        stages.firstIndex(of: currentStage) ?? 0
    }

    private var canContinue: Bool {
        switch currentStage {
        case .welcome, .ready:
            return true
        case .goal:
            return personalization.goal != nil
        case .followUp:
            guard let goal = personalization.goal else { return false }
            return personalization.followUp?.goal == goal
        case .addMethod:
            return personalization.addMethod != nil
        case .checkIn:
            return personalization.checkIn != nil
        case .currency:
            return personalization.currencyChoice != nil
        }
    }

    private var primaryTitle: String {
        switch currentStage {
        case .welcome:
            return "Personalize SpendWise"
        case .ready:
            return personalization.recommendedDestination.actionTitle
        default:
            return "Continue"
        }
    }

    private var topBar: some View {
        HStack(spacing: SpendWiseSpacing.md) {
            Button {
                moveBack()
            } label: {
                Image(systemName: "chevron.left")
                    .font(SpendWiseFont.scaled(size: 15, weight: .semibold))
                    .foregroundStyle(SpendWiseColors.textSecondary)
                    .frame(width: 36, height: 36)
                    .background(SpendWiseColors.surface)
                    .clipShape(Circle())
                    .overlay(Circle().strokeBorder(SpendWiseColors.surfaceBorder, lineWidth: 1))
            }
            .buttonStyle(.plain)
            .opacity(currentStage == .welcome ? 0 : 1)
            .disabled(currentStage == .welcome)
            .accessibilityLabel("Back")

            HStack(spacing: 5) {
                ForEach(stages.indices, id: \.self) { index in
                    Capsule()
                        .fill(index <= currentIndex ? SpendWiseColors.accentBlue : SpendWiseColors.progressTrack)
                        .frame(height: 4)
                }
            }
            .animation(SpendWiseAnimation.standard, value: currentIndex)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Step \(currentIndex + 1) of \(stages.count)")

            Button("Skip") {
                onSkip()
            }
            .font(SpendWiseFont.callout)
            .foregroundStyle(SpendWiseColors.textTertiary)
            .frame(width: 44, alignment: .trailing)
            .opacity(currentStage == .ready ? 0 : 1)
            .disabled(currentStage == .ready)
            .accessibilityLabel("Skip setup")
        }
        .padding(.horizontal, SpendWiseLayout.screenMargin)
        .padding(.top, SpendWiseSpacing.lg)
        .padding(.bottom, SpendWiseSpacing.sm)
    }

    private var bottomControls: some View {
        VStack(spacing: SpendWiseSpacing.md) {
            PrimaryButton(primaryTitle, isEnabled: canContinue) {
                if currentStage == .ready {
                    onFinish(personalization)
                } else {
                    moveForward()
                }
            }

            if currentStage != .welcome && currentStage != .ready {
                Button("Skip for now") {
                    moveForward()
                }
                .font(SpendWiseFont.callout)
                .foregroundStyle(SpendWiseColors.textSecondary)
                .frame(minHeight: 32)
                .accessibilityHint("You can change this later in Settings")
            }
        }
        .padding(.horizontal, SpendWiseLayout.screenMargin)
        .padding(.top, SpendWiseSpacing.md)
        .padding(.bottom, SpendWiseSpacing.xl)
    }

    private func moveForward() {
        let activeStages = stages
        guard let index = activeStages.firstIndex(of: currentStage),
              index < activeStages.count - 1
        else {
            return
        }
        HapticFeedback.light()
        withAnimation(SpendWiseMotionGrammar.morph) {
            currentStage = activeStages[index + 1]
        }
    }

    private func moveBack() {
        let activeStages = stages
        guard let index = activeStages.firstIndex(of: currentStage), index > 0 else { return }
        HapticFeedback.light()
        withAnimation(SpendWiseMotionGrammar.morph) {
            currentStage = activeStages[index - 1]
        }
    }

    @ViewBuilder
    private func stageView(_ stage: Stage) -> some View {
        switch stage {
        case .welcome:
            welcomePage
        case .goal:
            goalPage
        case .followUp:
            followUpPage
        case .addMethod:
            addMethodPage
        case .checkIn:
            checkInPage
        case .currency:
            currencyPage
        case .ready:
            readyPage
        }
    }

    // MARK: - Welcome

    private var welcomePage: some View {
        ScrollView {
            VStack(spacing: SpendWiseSpacing.xxl) {
                Spacer(minLength: SpendWiseSpacing.lg)

                ZStack {
                    Circle()
                        .fill(
                            RadialGradient(
                                colors: [SpendWiseColors.accentBlue.opacity(0.24), .clear],
                                center: .center,
                                startRadius: 10,
                                endRadius: 145
                            )
                        )
                        .frame(width: 290, height: 290)

                    Circle()
                        .strokeBorder(SpendWiseColors.surfaceBorder, lineWidth: 1)
                        .frame(width: 218, height: 218)

                    Image("SpendWisePip")
                        .resizable()
                        .scaledToFit()
                        .frame(width: 148, height: 148)
                        .shadow(color: SpendWiseColors.accentBlue.opacity(0.18), radius: 18, y: 10)
                        .scaleEffect(pipBreathing ? 1.035 : 1)

                    welcomeOrbitIcon("fork.knife", color: SpendWiseColors.accentOrange)
                        .offset(x: -92, y: -76)
                    welcomeOrbitIcon("chart.bar.fill", color: SpendWiseColors.accentBlue)
                        .offset(x: 104, y: -38)
                    welcomeOrbitIcon("person.2.fill", color: SpendWiseColors.accentGreen)
                        .offset(x: 74, y: 92)
                    welcomeOrbitIcon("calendar", color: SpendWiseColors.accentPink)
                        .offset(x: -92, y: 72)
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Pip, your SpendWise guide")

                VStack(spacing: SpendWiseSpacing.md) {
                    Text("Make money feel clear.")
                        .font(SpendWiseFont.title)
                        .foregroundStyle(SpendWiseColors.textPrimary)
                        .multilineTextAlignment(.center)

                    Text("Answer a few useful questions and Pip will shape the first experience around what matters to you.")
                        .font(SpendWiseFont.callout)
                        .foregroundStyle(SpendWiseColors.textSecondary)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                }

                HStack(spacing: SpendWiseSpacing.sm) {
                    principleChip("Notice", icon: "eye.fill")
                    principleChip("Act", icon: "sparkles")
                    principleChip("Reflect", icon: "arrow.triangle.2.circlepath")
                }

                Text("Only three choices shape setup. Check-ins and currency can be skipped. No income, balances, or contacts.")
                    .font(SpendWiseFont.caption)
                    .foregroundStyle(SpendWiseColors.textTertiary)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, SpendWiseSpacing.lg)
            }
            .padding(.horizontal, SpendWiseLayout.screenMargin)
            .padding(.bottom, SpendWiseSpacing.xl)
        }
        .scrollIndicators(.hidden)
    }

    private func welcomeOrbitIcon(_ symbol: String, color: Color) -> some View {
        ZStack {
            Circle()
                .fill(SpendWiseColors.surface)
                .frame(width: 44, height: 44)
                .overlay(Circle().strokeBorder(SpendWiseColors.surfaceBorder, lineWidth: 1))
            Image(systemName: symbol)
                .font(SpendWiseFont.scaled(size: 16, weight: .semibold))
                .foregroundStyle(color)
        }
    }

    private func principleChip(_ label: String, icon: String) -> some View {
        HStack(spacing: 5) {
            Image(systemName: icon)
            Text(label)
        }
        .font(SpendWiseFont.caption)
        .foregroundStyle(SpendWiseColors.textSecondary)
        .padding(.horizontal, SpendWiseSpacing.md)
        .padding(.vertical, SpendWiseSpacing.sm)
        .background(SpendWiseColors.surface)
        .clipShape(Capsule())
        .overlay(Capsule().strokeBorder(SpendWiseColors.surfaceBorder, lineWidth: 1))
    }

    // MARK: - Goal

    private var goalPage: some View {
        questionPage(
            eyebrow: "YOUR FIRST WIN",
            title: "What would you like SpendWise to make easier?",
            subtitle: "Pick the result you want first. This changes what SpendWise shows you next."
        ) {
            ForEach(OnboardingGoal.allCases) { goal in
                answerCard(
                    title: goal.title,
                    subtitle: nil,
                    icon: goal.icon,
                    accent: goalAccent(goal),
                    isSelected: personalization.goal == goal
                ) {
                    var updated = personalization
                    updated.selectGoal(goal)
                    select(updated, kind: "goal", value: goal.rawValue)
                }
            }

            if let goal = personalization.goal {
                pipReaction(goal.pipResponse)
                    .transition(SpendWiseMotionGrammar.stampIn)
                goalPreview(goal)
                    .transition(SpendWiseMotionGrammar.drop)
            }
        }
    }

    private func goalAccent(_ goal: OnboardingGoal) -> Color {
        switch goal {
        case .understandSpending: return SpendWiseColors.accentBlue
        case .stayWithinLimit: return SpendWiseColors.accentGreen
        case .rememberBills: return SpendWiseColors.accentOrange
        case .splitCosts: return SpendWiseColors.accentCyan
        }
    }

    @ViewBuilder
    private func goalPreview(_ goal: OnboardingGoal) -> some View {
        GlassCard(cornerRadius: SpendWiseRadius.lg, elevation: .raised) {
            switch goal {
            case .understandSpending:
                VStack(alignment: .leading, spacing: SpendWiseSpacing.md) {
                    previewLabel("YOUR WEEK", icon: "chart.bar.fill", color: SpendWiseColors.accentBlue)
                    Text("Most of your small purchases happened after 4pm.")
                        .font(SpendWiseFont.subheadline)
                        .foregroundStyle(SpendWiseColors.textPrimary)
                    HStack(spacing: 5) {
                        ForEach([0.34, 0.52, 0.45, 0.76, 0.62, 0.88, 0.48], id: \.self) { value in
                            Capsule()
                                .fill(SpendWiseColors.accentBlue.opacity(0.75))
                                .frame(maxWidth: .infinity)
                                .frame(height: 42 * value)
                                .frame(maxHeight: 42, alignment: .bottom)
                        }
                    }
                }
            case .stayWithinLimit:
                VStack(alignment: .leading, spacing: SpendWiseSpacing.sm) {
                    previewLabel("SAFE TO SPEND TODAY", icon: "gauge.with.dots.needle.50percent", color: SpendWiseColors.accentGreen)
                    Text(CurrencyFormatter.format(42, currencyCode: displayCurrencyCode))
                        .font(SpendWiseFont.sectionAmount)
                        .foregroundStyle(SpendWiseColors.textPrimary)
                    Text("Based on your monthly limit and days remaining")
                        .font(SpendWiseFont.caption)
                        .foregroundStyle(SpendWiseColors.textSecondary)
                }
            case .rememberBills:
                HStack(spacing: SpendWiseSpacing.md) {
                    iconTile("repeat", color: SpendWiseColors.accentOrange)
                    VStack(alignment: .leading, spacing: 4) {
                        previewLabel("UP NEXT", icon: "calendar", color: SpendWiseColors.accentOrange)
                        Text("Subscription due Friday")
                            .font(SpendWiseFont.subheadline)
                            .foregroundStyle(SpendWiseColors.textPrimary)
                        Text("Ready before it becomes a surprise")
                            .font(SpendWiseFont.caption)
                            .foregroundStyle(SpendWiseColors.textSecondary)
                    }
                }
            case .splitCosts:
                VStack(alignment: .leading, spacing: SpendWiseSpacing.md) {
                    previewLabel("DINNER WITH AARAV", icon: "fork.knife", color: SpendWiseColors.accentCyan)
                    HStack {
                        Text(CurrencyFormatter.format(800, currencyCode: displayCurrencyCode))
                            .font(SpendWiseFont.sectionAmount)
                            .foregroundStyle(SpendWiseColors.textPrimary)
                        Spacer()
                        Text("You owe half")
                            .font(SpendWiseFont.caption)
                            .foregroundStyle(SpendWiseColors.accentOrange)
                            .padding(.horizontal, SpendWiseSpacing.md)
                            .padding(.vertical, 7)
                            .background(SpendWiseColors.accentOrange.opacity(0.12))
                            .clipShape(Capsule())
                    }
                    Text("One expense becomes a balance both people can explain.")
                        .font(SpendWiseFont.caption)
                        .foregroundStyle(SpendWiseColors.textSecondary)
                }
            }
        }
    }

    // MARK: - Conditional follow-up

    private var followUpPage: some View {
        Group {
            if let goal = personalization.goal {
                questionPage(
                    eyebrow: "ONE DETAIL",
                    title: goal.followUpQuestion,
                    subtitle: "This is the only follow-up. SpendWise does not need a full financial questionnaire."
                ) {
                    ForEach(goal.followUpChoices) { choice in
                        answerCard(
                            title: choice.title,
                            subtitle: nil,
                            icon: choice.icon,
                            accent: goalAccent(goal),
                            isSelected: personalization.followUp == choice
                        ) {
                            var updated = personalization
                            updated.followUp = choice
                            select(updated, kind: "follow_up", value: choice.rawValue)
                        }
                    }

                    if let choice = personalization.followUp, choice.goal == goal {
                        pipReaction(choice.pipResponse)
                            .transition(SpendWiseMotionGrammar.stampIn)
                        compactPreview(
                            title: choice.title,
                            subtitle: followUpPreviewText(choice),
                            icon: choice.icon,
                            color: goalAccent(goal)
                        )
                        .transition(SpendWiseMotionGrammar.drop)
                    }
                }
            } else {
                Color.clear
                    .task { moveForward() }
            }
        }
    }

    private func followUpPreviewText(_ choice: OnboardingFollowUpChoice) -> String {
        switch choice {
        case .dailyInsights: return "Home will favor a short daily pattern."
        case .weeklyInsights: return "Home will favor the wider weekly story."
        case .oneMonthlyLimit: return "Start with one calm number for the month."
        case .categoryLimits: return "Food, shopping, travel, and more can have separate limits."
        case .subscriptions: return "Recurring subscriptions stay grouped together."
        case .householdBills: return "Rent, utilities, and household costs stay visible."
        case .subscriptionsAndBills: return "One timeline covers subscriptions and household bills."
        case .friends: return "Fast one-to-one balances without creating a group."
        case .household: return "A long-running shared ledger for everyday costs."
        case .tripsAndGroups: return "A visual space for each trip, event, or group."
        }
    }

    // MARK: - Add method

    private var addMethodPage: some View {
        questionPage(
            eyebrow: "YOUR FASTEST PATH",
            title: "How would you prefer to add spending?",
            subtitle: "Choose the starting point. No connection or permission happens on this screen."
        ) {
            ForEach(OnboardingAddMethod.allCases) { method in
                answerCard(
                    title: method.title,
                    subtitle: method.subtitle,
                    icon: method.icon,
                    accent: SpendWiseColors.accentBlue,
                    isSelected: personalization.addMethod == method
                ) {
                    var updated = personalization
                    updated.addMethod = method
                    select(updated, kind: "add_method", value: method.rawValue)
                }
            }

            if let method = personalization.addMethod {
                pipReaction(method.pipResponse)
                    .transition(SpendWiseMotionGrammar.stampIn)
                addMethodPreview(method)
                    .transition(SpendWiseMotionGrammar.drop)
            }
        }
    }

    @ViewBuilder
    private func addMethodPreview(_ method: OnboardingAddMethod) -> some View {
        GlassCard(cornerRadius: SpendWiseRadius.lg, elevation: .raised) {
            switch method {
            case .naturalLanguage:
                VStack(alignment: .leading, spacing: SpendWiseSpacing.md) {
                    HStack(spacing: SpendWiseSpacing.sm) {
                        Image(systemName: "sparkles")
                            .foregroundStyle(SpendWiseColors.accentBlue)
                        Text(naturalLanguageExample)
                            .font(SpendWiseFont.subheadline)
                            .foregroundStyle(SpendWiseColors.textPrimary)
                        Spacer(minLength: 0)
                    }
                    HStack(spacing: SpendWiseSpacing.sm) {
                        previewChip("Amount", icon: "banknote.fill")
                        previewChip(naturalLanguageCategory, icon: "tag.fill")
                        previewChip("Date", icon: "calendar")
                    }
                }
            case .connectBank:
                VStack(alignment: .leading, spacing: SpendWiseSpacing.md) {
                    previewLabel("SECURE CONNECTION", icon: "lock.shield.fill", color: SpendWiseColors.accentGreen)
                    Text("Choose a bank, sign in through the bank connection, then review imported activity.")
                        .font(SpendWiseFont.callout)
                        .foregroundStyle(SpendWiseColors.textPrimary)
                    Text("SpendWise never asks you to type bank credentials into the app.")
                        .font(SpendWiseFont.caption)
                        .foregroundStyle(SpendWiseColors.textSecondary)
                }
            case .appleWallet:
                HStack(spacing: SpendWiseSpacing.md) {
                    iconTile("wallet.pass.fill", color: SpendWiseColors.accentBlue)
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Wallet import inbox")
                            .font(SpendWiseFont.subheadline)
                            .foregroundStyle(SpendWiseColors.textPrimary)
                        Text("Review first, then approve what belongs in SpendWise.")
                            .font(SpendWiseFont.caption)
                            .foregroundStyle(SpendWiseColors.textSecondary)
                    }
                    Spacer(minLength: 0)
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(SpendWiseColors.accentGreen)
                }
            case .later:
                compactPreview(
                    title: "One-tap manual add",
                    subtitle: "You can connect a source later from Settings.",
                    icon: "plus",
                    color: SpendWiseColors.accentBlue
                )
            }
        }
    }

    private var naturalLanguageExample: String {
        switch personalization.goal {
        case .rememberBills: return "netflix 499 monthly"
        case .splitCosts: return "dinner 800 with Aarav yesterday"
        case .stayWithinLimit: return "groceries 650 yesterday"
        case .understandSpending, .none: return "chai 40 yesterday"
        }
    }

    private var naturalLanguageCategory: String {
        switch personalization.goal {
        case .rememberBills: return "Recurring"
        case .splitCosts: return "Split"
        case .stayWithinLimit: return "Groceries"
        case .understandSpending, .none: return "Food"
        }
    }

    // MARK: - Check-in

    private var checkInPage: some View {
        questionPage(
            eyebrow: "PIP'S RHYTHM",
            title: "When should Pip help you check in?",
            subtitle: "Choose a rhythm, or skip it. Notification permission is only requested after you finish."
        ) {
            ForEach(OnboardingCheckInPreference.allCases) { preference in
                answerCard(
                    title: preference.title,
                    subtitle: checkInSubtitle(preference),
                    icon: preference.icon,
                    accent: preference == .none ? SpendWiseColors.textSecondary : SpendWiseColors.accentCyan,
                    isSelected: personalization.checkIn == preference
                ) {
                    var updated = personalization
                    updated.checkIn = preference
                    select(updated, kind: "check_in", value: preference.rawValue)
                }
            }

            if let preference = personalization.checkIn {
                pipReaction(preference.pipResponse)
                    .transition(SpendWiseMotionGrammar.stampIn)
                compactPreview(
                    title: preference.title,
                    subtitle: checkInPreview(preference),
                    icon: preference.icon,
                    color: preference == .none ? SpendWiseColors.textSecondary : SpendWiseColors.accentCyan
                )
                .transition(SpendWiseMotionGrammar.drop)
            }
        }
    }

    private func checkInSubtitle(_ preference: OnboardingCheckInPreference) -> String? {
        switch preference {
        case .afterSpending: return "A useful confirmation after each save"
        case .evening: return "A quick check for anything you missed"
        case .weekly: return "One recap of patterns worth noticing"
        case .none: return "Keep the app quiet"
        }
    }

    private func checkInPreview(_ preference: OnboardingCheckInPreference) -> String {
        switch preference {
        case .afterSpending: return "Uses the save confirmation already inside SpendWise."
        case .evening: return "A daily review is scheduled only after you allow notifications."
        case .weekly: return "A weekly digest is scheduled only after you allow notifications."
        case .none: return "No daily review or weekly digest will be enabled."
        }
    }

    // MARK: - Currency

    private var currencyPage: some View {
        questionPage(
            eyebrow: "ONE LAST CHECK",
            title: "Is this your main currency?",
            subtitle: "SpendWise suggested it from your current profile. There is no long currency list here."
        ) {
            GlassCard(cornerRadius: SpendWiseRadius.xl, elevation: .raised) {
                HStack(spacing: SpendWiseSpacing.lg) {
                    ZStack {
                        RoundedRectangle(cornerRadius: SpendWiseRadius.md, style: .continuous)
                            .fill(SpendWiseColors.blueSelectedSurface)
                            .frame(width: 62, height: 62)
                        Text(CurrencyFormatter.symbol(for: displayCurrencyCode))
                            .font(SpendWiseFont.sectionAmount)
                            .foregroundStyle(SpendWiseColors.accentBlue)
                    }
                    VStack(alignment: .leading, spacing: 4) {
                        Text(displayCurrencyCode)
                            .font(SpendWiseFont.title2)
                            .foregroundStyle(SpendWiseColors.textPrimary)
                        Text("Used for new entries and summaries")
                            .font(SpendWiseFont.caption)
                            .foregroundStyle(SpendWiseColors.textSecondary)
                    }
                }
            }

            answerCard(
                title: "Yes, use \(displayCurrencyCode)",
                subtitle: "Keep this as my main currency",
                icon: "checkmark.circle.fill",
                accent: SpendWiseColors.accentGreen,
                isSelected: personalization.currencyChoice == .useSuggested
            ) {
                var updated = personalization
                updated.currencyChoice = .useSuggested
                select(updated, kind: "currency", value: OnboardingCurrencyChoice.useSuggested.rawValue)
            }

            answerCard(
                title: "Change",
                subtitle: "Open the currency picker after setup",
                icon: "arrow.triangle.2.circlepath",
                accent: SpendWiseColors.accentBlue,
                isSelected: personalization.currencyChoice == .change
            ) {
                var updated = personalization
                updated.currencyChoice = .change
                select(updated, kind: "currency", value: OnboardingCurrencyChoice.change.rawValue)
            }

            if personalization.currencyChoice == .useSuggested {
                pipReaction("Perfect. I’ll keep amounts consistent in \(displayCurrencyCode).")
                    .transition(SpendWiseMotionGrammar.stampIn)
            } else if personalization.currencyChoice == .change {
                pipReaction("No problem. I’ll open Currency in Settings when we finish.")
                    .transition(SpendWiseMotionGrammar.stampIn)
            }
        }
    }

    private var displayCurrencyCode: String {
        let code = state.currencyCode.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        return code.isEmpty ? "USD" : code
    }

    // MARK: - Ready

    private var readyPage: some View {
        ScrollView {
            VStack(spacing: SpendWiseSpacing.xxl) {
                Spacer(minLength: SpendWiseSpacing.lg)

                ZStack {
                    Circle()
                        .fill(
                            RadialGradient(
                                colors: [SpendWiseColors.accentGreen.opacity(0.24), .clear],
                                center: .center,
                                startRadius: 8,
                                endRadius: 112
                            )
                        )
                        .frame(width: 224, height: 224)
                    Image("SpendWisePip")
                        .resizable()
                        .scaledToFit()
                        .frame(width: 126, height: 126)
                        .scaleEffect(pipBreathing ? 1.03 : 1)
                    Image(systemName: "checkmark.circle.fill")
                        .font(SpendWiseFont.scaled(size: 30, weight: .bold))
                        .foregroundStyle(SpendWiseColors.accentGreen)
                        .background(Circle().fill(SpendWiseColors.background).padding(3))
                        .offset(x: 56, y: 52)
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Pip is ready")

                VStack(spacing: SpendWiseSpacing.sm) {
                    Text("SpendWise is ready for you.")
                        .font(SpendWiseFont.title)
                        .foregroundStyle(SpendWiseColors.textPrimary)
                        .multilineTextAlignment(.center)
                    Text(readyMessage)
                        .font(SpendWiseFont.callout)
                        .foregroundStyle(SpendWiseColors.textSecondary)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                }

                GlassCard(cornerRadius: SpendWiseRadius.xl, elevation: .raised) {
                    VStack(spacing: 0) {
                        summaryRow(
                            icon: personalization.goal?.icon ?? "sparkles",
                            label: "Focus",
                            value: personalization.goal?.title ?? "Explore at my own pace",
                            color: personalization.goal.map(goalAccent) ?? SpendWiseColors.accentBlue
                        )
                        Divider().overlay(SpendWiseColors.separator)
                        summaryRow(
                            icon: personalization.addMethod?.icon ?? "hand.tap.fill",
                            label: "Add spending",
                            value: personalization.addMethod?.title ?? "Decide later",
                            color: SpendWiseColors.accentBlue
                        )
                        Divider().overlay(SpendWiseColors.separator)
                        summaryRow(
                            icon: personalization.checkIn?.icon ?? "bell.slash.fill",
                            label: "Check-ins",
                            value: personalization.checkIn?.title ?? "Decide later",
                            color: SpendWiseColors.accentCyan
                        )
                    }
                }

                HStack(spacing: SpendWiseSpacing.sm) {
                    Image(systemName: "lock.shield.fill")
                        .foregroundStyle(SpendWiseColors.accentGreen)
                    Text("Only these preferences are saved. Analytics receives no financial amounts or personal details.")
                        .font(SpendWiseFont.caption)
                        .foregroundStyle(SpendWiseColors.textTertiary)
                }
                .padding(.horizontal, SpendWiseSpacing.md)
            }
            .padding(.horizontal, SpendWiseLayout.screenMargin)
            .padding(.bottom, SpendWiseSpacing.xl)
        }
        .scrollIndicators(.hidden)
    }

    private var readyMessage: String {
        switch personalization.goal {
        case .understandSpending:
            return "We’ll begin with a clear view of where your money goes."
        case .stayWithinLimit:
            return "We’ll begin by making your comfortable limit visible."
        case .rememberBills:
            return "We’ll begin by giving recurring payments one calm home."
        case .splitCosts:
            return "We’ll begin where shared spending becomes easy to explain."
        case .none:
            return "Nothing is locked in. Explore and shape it as you go."
        }
    }

    // MARK: - Shared question components

    private func questionPage<Content: View>(
        eyebrow: String,
        title: String,
        subtitle: String,
        @ViewBuilder content: () -> Content
    ) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: SpendWiseSpacing.lg) {
                VStack(alignment: .leading, spacing: SpendWiseSpacing.sm) {
                    Text(eyebrow)
                        .font(SpendWiseFont.label)
                        .tracking(1.1)
                        .foregroundStyle(SpendWiseColors.accentBlue)
                    Text(title)
                        .font(SpendWiseFont.title)
                        .foregroundStyle(SpendWiseColors.textPrimary)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(subtitle)
                        .font(SpendWiseFont.callout)
                        .foregroundStyle(SpendWiseColors.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.bottom, SpendWiseSpacing.sm)

                content()

                HStack(spacing: 6) {
                    Image(systemName: "gearshape.fill")
                    Text("You can change this later in Settings.")
                }
                .font(SpendWiseFont.caption)
                .foregroundStyle(SpendWiseColors.textTertiary)
                .frame(maxWidth: .infinity, alignment: .center)
                .padding(.top, SpendWiseSpacing.sm)
            }
            .padding(.horizontal, SpendWiseLayout.screenMargin)
            .padding(.top, SpendWiseSpacing.lg)
            .padding(.bottom, SpendWiseSpacing.xl)
            .animation(SpendWiseAnimation.standard, value: personalization)
        }
        .scrollIndicators(.hidden)
    }

    private func answerCard(
        title: String,
        subtitle: String?,
        icon: String,
        accent: Color,
        isSelected: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: SpendWiseSpacing.md) {
                ZStack {
                    RoundedRectangle(cornerRadius: SpendWiseRadius.sm, style: .continuous)
                        .fill(isSelected ? accent.opacity(0.18) : SpendWiseColors.surfaceActive)
                        .frame(width: 46, height: 46)
                    Image(systemName: icon)
                        .font(SpendWiseFont.scaled(size: 17, weight: .semibold))
                        .foregroundStyle(isSelected ? accent : SpendWiseColors.textSecondary)
                }

                VStack(alignment: .leading, spacing: 3) {
                    Text(title)
                        .font(SpendWiseFont.subheadline)
                        .foregroundStyle(SpendWiseColors.textPrimary)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                    if let subtitle {
                        Text(subtitle)
                            .font(SpendWiseFont.caption)
                            .foregroundStyle(SpendWiseColors.textSecondary)
                            .multilineTextAlignment(.leading)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }

                Spacer(minLength: SpendWiseSpacing.sm)

                Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                    .font(SpendWiseFont.scaled(size: 21, weight: .semibold))
                    .foregroundStyle(isSelected ? accent : SpendWiseColors.textTertiary)
            }
            .padding(SpendWiseSpacing.lg)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: SpendWiseRadius.lg, style: .continuous)
                    .fill(isSelected ? SpendWiseColors.blueSelectedSurface : SpendWiseColors.surface)
            )
            .overlay(
                RoundedRectangle(cornerRadius: SpendWiseRadius.lg, style: .continuous)
                    .strokeBorder(
                        isSelected ? SpendWiseColors.blueSelectedBorder : SpendWiseColors.surfaceBorder,
                        lineWidth: isSelected ? 1.5 : 1
                    )
            )
            .contentShape(RoundedRectangle(cornerRadius: SpendWiseRadius.lg, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private func pipReaction(_ text: String) -> some View {
        HStack(alignment: .top, spacing: SpendWiseSpacing.md) {
            Image("SpendWisePip")
                .resizable()
                .scaledToFit()
                .frame(width: 46, height: 46)
                .accessibilityHidden(true)

            Text(text)
                .font(SpendWiseFont.callout)
                .foregroundStyle(SpendWiseColors.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, SpendWiseSpacing.lg)
                .padding(.vertical, SpendWiseSpacing.md)
                .background(SpendWiseColors.blueSelectedSurface)
                .clipShape(
                    UnevenRoundedRectangle(
                        topLeadingRadius: 5,
                        bottomLeadingRadius: SpendWiseRadius.lg,
                        bottomTrailingRadius: SpendWiseRadius.lg,
                        topTrailingRadius: SpendWiseRadius.lg
                    )
                )
                .overlay(
                    UnevenRoundedRectangle(
                        topLeadingRadius: 5,
                        bottomLeadingRadius: SpendWiseRadius.lg,
                        bottomTrailingRadius: SpendWiseRadius.lg,
                        topTrailingRadius: SpendWiseRadius.lg
                    )
                    .strokeBorder(SpendWiseColors.blueSelectedBorder, lineWidth: 1)
                )
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Pip says: \(text)")
    }

    private func compactPreview(
        title: String,
        subtitle: String,
        icon: String,
        color: Color
    ) -> some View {
        HStack(spacing: SpendWiseSpacing.md) {
            iconTile(icon, color: color)
            VStack(alignment: .leading, spacing: 4) {
                Text(title)
                    .font(SpendWiseFont.subheadline)
                    .foregroundStyle(SpendWiseColors.textPrimary)
                Text(subtitle)
                    .font(SpendWiseFont.caption)
                    .foregroundStyle(SpendWiseColors.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .padding(SpendWiseSpacing.lg)
        .background(SpendWiseColors.surface)
        .clipShape(RoundedRectangle(cornerRadius: SpendWiseRadius.lg, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: SpendWiseRadius.lg, style: .continuous)
                .strokeBorder(SpendWiseColors.surfaceBorder, lineWidth: 1)
        )
    }

    private func iconTile(_ symbol: String, color: Color) -> some View {
        ZStack {
            RoundedRectangle(cornerRadius: SpendWiseRadius.sm, style: .continuous)
                .fill(color.opacity(0.14))
                .frame(width: 46, height: 46)
            Image(systemName: symbol)
                .font(SpendWiseFont.scaled(size: 17, weight: .semibold))
                .foregroundStyle(color)
        }
    }

    private func previewLabel(_ text: String, icon: String, color: Color) -> some View {
        HStack(spacing: 6) {
            Image(systemName: icon)
            Text(text)
        }
        .font(SpendWiseFont.label)
        .tracking(0.7)
        .foregroundStyle(color)
    }

    private func previewChip(_ text: String, icon: String) -> some View {
        HStack(spacing: 5) {
            Image(systemName: icon)
            Text(text)
        }
        .font(SpendWiseFont.caption)
        .foregroundStyle(SpendWiseColors.textSecondary)
        .padding(.horizontal, SpendWiseSpacing.sm)
        .padding(.vertical, 6)
        .background(SpendWiseColors.surfaceActive)
        .clipShape(Capsule())
    }

    private func summaryRow(icon: String, label: String, value: String, color: Color) -> some View {
        HStack(spacing: SpendWiseSpacing.md) {
            iconTile(icon, color: color)
            VStack(alignment: .leading, spacing: 3) {
                Text(label.uppercased())
                    .font(SpendWiseFont.label)
                    .foregroundStyle(SpendWiseColors.textTertiary)
                Text(value)
                    .font(SpendWiseFont.subheadline)
                    .foregroundStyle(SpendWiseColors.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, SpendWiseSpacing.md)
    }

    private func select(_ updated: OnboardingPersonalization, kind: String, value: String) {
        HapticFeedback.selection()
        withAnimation(SpendWiseAnimation.springTight) {
            personalization = updated
        }
        AnalyticsTracker.shared.track(.onboardingPreferenceSelected(kind: kind, value: value))
    }
}
#endif
