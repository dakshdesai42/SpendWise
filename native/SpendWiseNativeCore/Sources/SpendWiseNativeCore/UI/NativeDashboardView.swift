#if canImport(SwiftUI)
import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

public struct NativeDashboardView: View {
    // MARK: - Cached Formatters (avoid repeated allocation)
    private static let billDateFormatter: DateFormatter = {
        let f = DateFormatter(); f.dateFormat = "MMM d"; return f
    }()

    @Bindable private var viewModel: DashboardViewModel
    private let profile: UserProfile?
    private let localAvatarData: Data?
    private let userId: String
    private let month: String
    private let onAddExpense: ((EntryType) -> Void)?
    private let onProfileTap: (() -> Void)?
    private let onGoalsTap: (() -> Void)?
    private let onBillsTap: (() -> Void)?
    private let onBudgetTap: (() -> Void)?
    private let walletImportCount: Int
    private let onWalletImportTap: (() -> Void)?
    /// Opens the merchant detail screen from Top Merchants rows.
    private let onMerchantTap: ((String) -> Void)?
    /// Notices computed outside the dashboard (e.g. Split debts), appended
    /// to the "SpendWise noticed" rotation.
    private let extraNotices: [SpendWiseNotice]
    /// Navigates to the Split tab when a split notice's chevron is tapped.
    private let onOpenSplit: (() -> Void)?
    /// TRIP MODE: the active trip's vitals (host-computed) + taps.
    private let tripPulse: TripPulseData?
    private let onTripTap: (() -> Void)?
    private let onTripQuickAdd: (() -> Void)?

    /// Freshness memory: the notice shown last time, so the next app open
    /// can lead with something new (urgent kinds always win regardless).
    @AppStorage("dashboard.lastShownNoticeId") private var lastShownNoticeId: String = ""

    @State private var showAllCategories = false
    @State private var displayMonth: String
    @State private var monthLoadTask: Task<Void, Never>?
    // Progressive-disclosure: heavy / lower-priority sections default to collapsed
    // so the scroll doesn't fatigue users who only want the top-line summary.
    @AppStorage("dashboard.showMerchantIntelligence") private var showMerchantIntelligence: Bool = false
    @AppStorage("dashboard.showAvoidableSpend") private var showAvoidableSpend: Bool = false
    // Tier-2 reveal: everything analytical lives behind one "Insights"
    // disclosure so the default scroll is just the money-state cards.
    @AppStorage("dashboard.showInsights") private var showInsights: Bool = false
    /// The "set a savings goal" promo card is dismissible — a permanent ad in
    /// tier-1 real estate wears out its welcome.
    @AppStorage("dashboard.goalsPromoDismissed") private var goalsPromoDismissed: Bool = false
    /// Day bar currently held down in the week strip — while pressed, the
    /// strip header shows that day instead of the week total.
    @State private var pressedWeekDay: DailySpend?
    /// Which "SpendWise noticed" sentence is showing; tap cycles through.
    @State private var noticeIndex = 0
    /// FUSION: the recap opens as one sentence; tap unfolds the grid.
    @State private var recapExpanded = false

    private let profileAvatarSize: CGFloat = 36

    public init(
        viewModel: DashboardViewModel,
        profile: UserProfile? = nil,
        localAvatarData: Data? = nil,
        userId: String = "",
        month: String = "",
        onAddExpense: ((EntryType) -> Void)? = nil,
        onProfileTap: (() -> Void)? = nil,
        onGoalsTap: (() -> Void)? = nil,
        onBillsTap: (() -> Void)? = nil,
        onBudgetTap: (() -> Void)? = nil,
        walletImportCount: Int = 0,
        onWalletImportTap: (() -> Void)? = nil,
        onMerchantTap: ((String) -> Void)? = nil,
        extraNotices: [SpendWiseNotice] = [],
        onOpenSplit: (() -> Void)? = nil,
        tripPulse: TripPulseData? = nil,
        onTripTap: (() -> Void)? = nil,
        onTripQuickAdd: (() -> Void)? = nil
    ) {
        self.viewModel = viewModel
        self.profile = profile
        self.localAvatarData = localAvatarData
        self.userId = userId
        self.month = month
        self.onAddExpense = onAddExpense
        self.onProfileTap = onProfileTap
        self.onGoalsTap = onGoalsTap
        self.onBillsTap = onBillsTap
        self.onBudgetTap = onBudgetTap
        self.walletImportCount = walletImportCount
        self.onWalletImportTap = onWalletImportTap
        self.onMerchantTap = onMerchantTap
        self.extraNotices = extraNotices
        self.onOpenSplit = onOpenSplit
        self.tripPulse = tripPulse
        self.onTripTap = onTripTap
        self.onTripQuickAdd = onTripQuickAdd
        self._displayMonth = State(initialValue: month.isEmpty ? MonthKeyFormatter.monthKey(for: Date()) : month)
    }

    public var body: some View {
        NavigationStack {
            ZStack(alignment: .bottomTrailing) {
                ScrollView(.vertical, showsIndicators: false) {
                    VStack(spacing: 0) {
                        heroSection
                            .padding(.bottom, SpendWiseSpacing.xxxl)

                        VStack(alignment: .leading, spacing: SpendWiseLayout.sectionGap) {
                            if viewModel.isLoading && !hasDashboardContent {
                                dashboardLoadingState
                            } else if let error = viewModel.errorMessage, !hasDashboardContent {
                                dashboardErrorState(error)
                            } else {
                                if let error = viewModel.errorMessage {
                                    dashboardErrorBanner(error)
                                }
                                if viewModel.isLoading {
                                    dashboardLoadingBanner
                                }

                                // Time-travel: browsing an old month gets a
                                // clear marker and a one-tap way home.
                                offMonthPill

                                // ABOVE THE FOLD: hero → ONE message → Today.
                                // Wallet imports outrank the rotating notice;
                                // whichever loses moves below Today instead of
                                // stacking here. Ordering, not removing.
                                if walletImportCount > 0 {
                                    walletImportBanner
                                } else {
                                    spendWiseNoticedCard
                                }
                                // TRIP MODE: while a trip is active it owns a
                                // compact pulse right under the message slot.
                                if let tripPulse {
                                    tripPulseStrip(tripPulse)
                                }

                                // First-month empty state (only exists when
                                // there's no Today to show yet).
                                firstWeekMomentumCard

                                // Tier 2 — what happened TODAY. The diary's
                                // first page, promoted above everything that
                                // merely comments on the month.
                                todaySection

                                // Tier 3 — the demoted message, rhythm, and
                                // forward-looking sections.
                                if walletImportCount > 0 {
                                    spendWiseNoticedCard
                                }
                                thisWeekStrip

                                // A bill due within 72 hours outranks goals.
                                if hasUrgentBill {
                                    upcomingBillsSection
                                }
                                goalsSection
                                if !hasUrgentBill, !homeBills.isEmpty {
                                    upcomingBillsSection
                                }

                                // Tier 4 — analysis, collapsed by default.
                                insightsGroup
                            }
                            Spacer(minLength: 100)
                        }
                        .padding(.horizontal, SpendWiseSpacing.xl)
                    }
                }
                .refreshable {
                    HapticFeedback.light()
                    guard !userId.isEmpty else { return }
                    do {
                        try await viewModel.load(userId: userId, month: displayMonth, currencyCode: profile?.currency ?? "USD")
                    } catch {
                        // `viewModel.errorMessage` already reflects the failure.
                    }
                }

                // Floating Add Button
                addFAB
                    .padding(.trailing, SpendWiseSpacing.xl)
                    .padding(.bottom, SpendWiseSpacing.xxl)
            }
            .spendWiseScreenBackground()
            // The wordmark lives where "Home" used to: SpendWise set in the
            // app's rounded money type — "Spend" in ink, "Wise" catching the
            // signature blue→cyan light. The hero below stays the screen's
            // real headline; this is the quiet brand signature above it.
            .navigationTitle("Home")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .principal) {
                    spendWiseWordmark
                }
                // Nav triage: the flame earns its spot (habit loop made
                // visible); the avatar didn't — Settings is already a tab.
                #if os(iOS)
                ToolbarItem(placement: .topBarLeading) {
                    streakChip
                }
                #endif
            }
        }
        .sheet(isPresented: $showAllCategories) {
            allCategoriesSheet
        }
        .onAppear {
            // Sync initial gate state so the ViewModel skips expensive insight
            // calculations for sections the user has collapsed.
            viewModel.shouldComputeMerchantInsights = showMerchantIntelligence
            viewModel.shouldComputeAvoidableSpend = showAvoidableSpend
        }
        .onChange(of: showMerchantIntelligence) { _, newValue in
            viewModel.shouldComputeMerchantInsights = newValue
        }
        .onChange(of: showAvoidableSpend) { _, newValue in
            viewModel.shouldComputeAvoidableSpend = newValue
        }
    }

    /// The logging streak: a quiet flame that only exists while it's alive.
    /// It celebrates - it never guilts. Beating your record earns an amber
    /// ring; a broken streak simply isn't shown.
    @ViewBuilder
    private var streakChip: some View {
        let streak = StreakCalculator.effectiveStreak(
            currentStreak: profile?.currentStreak ?? 0,
            lastLogDate: profile?.lastLogDate
        )
        if streak >= 1 {
            let isRecord = streak > 1 && streak >= (profile?.longestStreak ?? 0)
            HStack(spacing: 4) {
                Image(systemName: "flame.fill")
                    .font(SpendWiseFont.scaled(size: 12, weight: .semibold))
                    .foregroundStyle(SpendWiseColors.accentOrange)
                Text("\(streak)")
                    .font(SpendWiseFont.caption.monospacedDigit().weight(.bold))
                    .foregroundStyle(SpendWiseColors.textPrimary)
                    .contentTransition(.numericText())
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(SpendWiseColors.surface)
            .clipShape(Capsule())
            .overlay(
                Capsule().strokeBorder(
                    isRecord
                        ? SpendWiseColors.accentOrange.opacity(0.55)
                        : SpendWiseColors.surfaceBorder,
                    lineWidth: isRecord ? 1.2 : 0.5
                )
            )
            .animation(SpendWiseMotionGrammar.morph, value: streak)
            .accessibilityElement(children: .combine)
            .accessibilityLabel(
                "\(streak) day logging streak\(isRecord ? ", your best yet" : "")"
            )
        }
    }

    private var hasDashboardContent: Bool {
        viewModel.transactionCount > 0
            || viewModel.totalSpent > .zero
            || viewModel.totalIncome > .zero
            || viewModel.monthlyBudget != nil
            || !viewModel.upcomingBills.isEmpty
            || !viewModel.activeGoals.isEmpty
            || viewModel.monthlyRecap != nil
            || !viewModel.monthlyTrends.isEmpty
            || !viewModel.monthOverMonthInsights.isEmpty
    }

    private var dashboardLoadingState: some View {
        // A skeleton shaped like Home, matching the rest of the app — no
        // spinner. Rarely seen thanks to the snapshot cache, but it's exactly
        // the first-run moment a new tester judges.
        SkeletonView.DashboardScaffold()
            .padding(.horizontal, SpendWiseLayout.screenMargin)
            .padding(.top, SpendWiseSpacing.md)
    }

    private var dashboardLoadingBanner: some View {
        ScreenStatusBanner("Refreshing Home", style: .info, isLoading: true)
    }

    private func dashboardErrorBanner(_ message: String) -> some View {
        ScreenErrorBanner(message)
    }

    private func dashboardErrorState(_ message: String) -> some View {
        ScreenErrorState(message: message) {
            HapticFeedback.light()
            guard !userId.isEmpty else { return }
            scheduleDashboardLoad(for: displayMonth)
        }
    }

    // MARK: - Hero Section
    //
    // One glance, fully answered: month (tappable), amount, verdict vs last
    // month, budget pulse, and the single most actionable number (safe to
    // spend today). The old separate month pill and budget card are folded
    // in here — swipe horizontally to change months.

    private var heroSection: some View {
        VStack(spacing: 0) {
            // The statement: month label → amount → verdict → budget pulse.
            VStack(spacing: SpendWiseSpacing.md) {
                // The one month selector — identical grammar to Activity,
                // Budget, and the heatmap. The hero owns the swipe below,
                // so the navigator's own swipe stays off.
                MonthNavigator(
                    monthKey: displayMonth,
                    isAtCurrentMonth: isDisplayingCurrentMonth,
                    titlePrefix: "Spent in",
                    swipeEnabled: false,
                    onPrevious: { navigateMonth(by: -1) },
                    onNext: { navigateMonth(by: 1) },
                    onSelectMonth: { month in jumpToMonth(month) }
                )

                // THE AMOUNT IS THE CONTROL: tap the month's spend to see
                // where it went — no extra button cluttering the hero.
                Button {
                    HapticFeedback.light()
                    showAllCategories = true
                } label: {
                    Text(CurrencyFormatter.format(viewModel.totalSpent, currencyCode: profile?.currency ?? "USD"))
                        .font(SpendWiseFont.heroAmount)
                        .foregroundStyle(SpendWiseColors.textPrimary)
                        .contentTransition(.numericText())
                        .minimumScaleFactor(0.5)
                        .lineLimit(1)
                        // The one jewel glow: a soft bloom so the hero number reads
                        // lit-from-within against the black canvas. Over budget,
                        // the light itself turns — same grammar as the Budget tab.
                        .spendWiseAccentGlow(
                            isOverBudget ? SpendWiseColors.moneyGlowNegative : SpendWiseColors.textPrimary,
                            radius: 14,
                            opacity: isOverBudget ? 0.30 : 0.16
                        )
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Spent \(CurrencyFormatter.format(viewModel.totalSpent, currencyCode: profile?.currency ?? "USD")) this month")
                .accessibilityHint("Shows the category breakdown")

                // Verdict: the "is that okay?" line.
                if let verdict = spendVerdict {
                    HStack(spacing: 4) {
                        Image(systemName: verdict.icon)
                            .font(.caption2.weight(.bold))
                        Text(verdict.text)
                            .font(SpendWiseFont.caption)
                    }
                    .foregroundStyle(verdict.color)
                    .transition(.opacity.combined(with: .move(edge: .top)))
                }

                // Budget pulse: thin bar + ONE money line. Two different
                // "safe" numbers on one screen erode trust in both — the
                // cashflow verdict (knows payday + bills) speaks for Home;
                // the pace line appears only when no verdict exists. "Safe
                // today" lives in the Budget tab, which owns that math.
                if let budget = viewModel.monthlyBudget, budget > 0 {
                    let hasCashflowLine = isDisplayingCurrentMonth
                        && (viewModel.cashflowVerdict?.safeTotal ?? 0) > 0
                    VStack(spacing: SpendWiseSpacing.sm) {
                        BudgetProgressBar(progress: viewModel.budgetProgress, height: 4)
                            .frame(maxWidth: 220)

                        if !hasCashflowLine {
                            let remaining = budget - viewModel.budgetSpent
                            Text(remaining >= .zero
                                 ? "\(CurrencyFormatter.format(remaining, currencyCode: profile?.currency ?? "USD")) left"
                                 : "\(CurrencyFormatter.format(-remaining, currencyCode: profile?.currency ?? "USD")) over")
                                .font(SpendWiseFont.caption)
                                .foregroundStyle(SpendWiseColors.budgetColor(progress: viewModel.budgetProgress))
                        }
                    }
                    .padding(.top, 2)
                    .accessibilityElement(children: .combine)
                    // CASHFLOW MEMORY: the sentence a generic forecast
                    // can't say — bounded by YOUR payday and commitments.
                    if isDisplayingCurrentMonth,
                       let verdict = viewModel.cashflowVerdict,
                       verdict.safeTotal > 0 {
                        // Tap the verdict to open the Plan that produced it.
                        Button {
                            HapticFeedback.light()
                            onBudgetTap?()
                        } label: {
                        Text("After bills & goals: \(CurrencyFormatter.format(verdict.safeTotal, currencyCode: profile?.currency ?? "USD")) safe \(verdict.horizonLabel.map { "until \($0) · \(verdict.horizonDate.formatted(.dateTime.month(.abbreviated).day()))" } ?? (verdict.horizonIsPayday ? "until \(verdict.horizonDate.formatted(.dateTime.month(.abbreviated).day()))" : "this month"))")
                            .font(SpendWiseFont.caption)
                            .foregroundStyle(SpendWiseColors.accentGreen)
                            .padding(.top, 1)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityHint("Opens Plan")
                    }
                } else if viewModel.totalIncome > .zero {
                    // No budget set — income/net is the next-best context.
                    let netBalance = viewModel.totalIncome - viewModel.totalSpent
                    HStack(spacing: SpendWiseSpacing.sm) {
                        Text("+\(CurrencyFormatter.format(viewModel.totalIncome, currencyCode: profile?.currency ?? "USD")) income")
                            .font(SpendWiseFont.caption)
                            .foregroundStyle(SpendWiseColors.accentGreen)
                        Text("·")
                            .font(SpendWiseFont.caption)
                            .foregroundStyle(SpendWiseColors.textTertiary)
                        Text("net \(netBalance >= .zero ? "+" : "−")\(CurrencyFormatter.format(netBalance >= .zero ? netBalance : -netBalance, currencyCode: profile?.currency ?? "USD"))")
                            .font(SpendWiseFont.caption)
                            .foregroundStyle(netBalance >= .zero ? SpendWiseColors.accentGreen : SpendWiseColors.accentRed)
                    }
                }
            }
            .frame(maxWidth: .infinity)
            // Motion grammar: month change = MORPH. The amount's digits roll
            // (numericText), the verdict/budget lines settle in place. The old
            // `.id(displayMonth)` + edge slide rebuilt and shoved the whole
            // block sideways — that's the jump this replaces.
            .animation(SpendWiseMotionGrammar.morph, value: displayMonth)
            .accessibilityElement(children: .combine)
            .accessibilityLabel(heroAccessibilityLabel)
        }
        // Swipe anywhere on the hero to move between months.
        // `simultaneousGesture` so the month-label and avatar buttons fire on
        // the FIRST tap — an exclusive `.gesture` would delay child taps
        // while SwiftUI rules out a drag.
        .contentShape(Rectangle())
        .simultaneousGesture(
            DragGesture(minimumDistance: 24)
                .onEnded { value in
                    guard abs(value.translation.width) > abs(value.translation.height) else { return }
                    HapticFeedback.selection()
                    navigateMonth(by: value.translation.width > 0 ? -1 : 1)
                }
        )
    }

    private static let heroMonthFormatter: DateFormatter = {
        let f = DateFormatter(); f.dateFormat = "MMMM"; return f
    }()

    private var heroMonthName: String {
        guard let date = MonthKeyNavigator.date(from: displayMonth) else { return "this month" }
        return Self.heroMonthFormatter.string(from: date)
    }

    /// "Is that okay?" — spend vs the previous month, from trend data the
    /// view model already loads. Orange for more, green for less; quiet
    /// neutral when roughly flat.
    private var spendVerdict: (text: String, icon: String, color: Color)? {
        let trends = viewModel.monthlyTrends
        guard let index = trends.firstIndex(where: { $0.month == displayMonth }), index > 0 else { return nil }
        let current = trends[index].spending
        let previous = trends[index - 1].spending
        guard previous > 0 else { return nil }

        let ratio = NSDecimalNumber(decimal: current).doubleValue / NSDecimalNumber(decimal: previous).doubleValue
        let percent = Int(abs(ratio - 1) * 100)

        if percent < 3 {
            return ("about the same as last month", "equal", SpendWiseColors.textTertiary)
        }
        if ratio < 1 {
            return ("\(percent)% less than last month", "arrow.down.right", SpendWiseColors.accentGreen)
        }
        return ("\(percent)% more than last month", "arrow.up.right", SpendWiseColors.accentOrange)
    }

    private var heroAccessibilityLabel: String {
        var label = "Spent in \(heroMonthName): \(CurrencyFormatter.format(viewModel.totalSpent, currencyCode: profile?.currency ?? "USD"))"
        if let verdict = spendVerdict {
            label += ", \(verdict.text)"
        }
        if let budget = viewModel.monthlyBudget, budget > 0 {
            let remaining = budget - viewModel.budgetSpent
            label += remaining >= .zero
                ? ", \(CurrencyFormatter.format(remaining, currencyCode: profile?.currency ?? "USD")) left in budget"
                : ", over budget"
        }
        return label
    }

    // MARK: - Floating Add Button

    /// The label, not the signature: Snell lives in the launch overlay
    /// where it's an act; up here the brand reads as an instrument —
    /// headline type, the blue→cyan light only on "Wise".
    private var spendWiseWordmark: some View {
        HStack(spacing: 0) {
            Text("Spend")
                .foregroundStyle(SpendWiseColors.textPrimary)
            Text("Wise")
                .foregroundStyle(SpendWiseColors.primaryActionGradient)
        }
        .font(SpendWiseFont.headline)
        .accessibilityLabel("SpendWise")
        .accessibilityAddTraits(.isHeader)
    }

    /// The active trip, one glance: name, total, your side — tap opens the
    /// group. Cyan-tinted so it reads "travel", not another insight card.
    private func tripPulseStrip(_ pulse: TripPulseData) -> some View {
        Button {
            HapticFeedback.light()
            onTripTap?()
        } label: {
            HStack(spacing: SpendWiseSpacing.md) {
                Image(systemName: "airplane")
                    .font(SpendWiseFont.scaled(size: 14, weight: .semibold))
                    .foregroundStyle(SpendWiseColors.accentCyan)
                    .frame(width: 32, height: 32)
                    .background(SpendWiseColors.accentCyan.opacity(0.14))
                    .clipShape(Circle())

                VStack(alignment: .leading, spacing: 1) {
                    Text(pulse.name)
                        .font(SpendWiseFont.callout)
                        .foregroundStyle(SpendWiseColors.textPrimary)
                        .lineLimit(1)
                    Text("\(pulse.billCount) \(pulse.billCount == 1 ? "bill" : "bills") · Trip Mode")
                        .font(SpendWiseFont.caption)
                        .foregroundStyle(SpendWiseColors.textTertiary)
                }

                Spacer(minLength: SpendWiseSpacing.md)

                MoneyStatusColumn(
                    label: pulse.yourNet == 0 ? "all square" : (pulse.yourNet < 0 ? "you owe" : "you're owed"),
                    amount: pulse.yourNet == 0 ? pulse.totalSpent : abs(pulse.yourNet),
                    currencyCode: pulse.currencyCode,
                    tint: pulse.yourNet < 0 ? SpendWiseColors.accentOrange : SpendWiseColors.accentCyan
                )

                Image(systemName: "chevron.right")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(SpendWiseColors.textTertiary)
            }
            .padding(SpendWiseSpacing.lg)
            .background(SpendWiseColors.accentCyan.opacity(0.07))
            .clipShape(RoundedRectangle(cornerRadius: SpendWiseRadius.lg, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: SpendWiseRadius.lg, style: .continuous))
        }
        .buttonStyle(.spendWiseTappable)
        .accessibilityLabel("Trip Mode: \(pulse.name)")
        .accessibilityHint("Opens the trip")
    }

    private var addFAB: some View {
        // Using a SwiftUI `Menu` instead of `.confirmationDialog` — dialog is for
        // destructive / confirming choices; this is "pick an action" which should
        // feel like a native popover anchored to the FAB.
        Menu {
            if let tripPulse, let onTripQuickAdd {
                Button {
                    HapticFeedback.medium()
                    onTripQuickAdd()
                } label: {
                    Label("Add to \(tripPulse.name)", systemImage: "airplane")
                }
            }
            Button {
                HapticFeedback.medium()
                onAddExpense?(.expense)
            } label: {
                Label("Add Expense", systemImage: "arrow.up.circle")
            }

            Button {
                HapticFeedback.medium()
                onAddExpense?(.income)
            } label: {
                Label("Add Income", systemImage: "arrow.down.circle")
            }
        } label: {
            // Same species as every other FAB: solid buttonBlue + the one
            // glow — no second dialect for the app's most-repeated control.
            Image(systemName: "plus")
                .font(SpendWiseFont.scaled(size: 22, weight: .bold))
                .foregroundStyle(.white)
                .frame(width: 56, height: 56)
                .background(Circle().fill(SpendWiseColors.buttonBlue))
                .shadow(color: SpendWiseColors.fabGlow, radius: 14, y: 6)
        }
        .menuOrder(.fixed)
        .contentShape(Circle())
        .accessibilityLabel("Add new entry")
        .accessibilityHint("Opens a menu to add an expense or income")
        .simultaneousGesture(TapGesture().onEnded { HapticFeedback.medium() })
    }

    private var profileAvatar: some View {
        Group {
            if let localAvatarImage {
                localAvatarImage
                    .resizable()
                    .scaledToFill()
                    .frame(width: profileAvatarSize, height: profileAvatarSize)
                    .clipShape(Circle())
            } else if let photoURL = profile?.photoURL, let url = URL(string: photoURL) {
                CachedImage(url: url, targetSize: profileAvatarSize) { image in
                    image
                        .resizable()
                        .scaledToFill()
                        .frame(width: profileAvatarSize, height: profileAvatarSize)
                        .clipShape(Circle())
                } placeholder: {
                    avatarFallback
                }
            } else {
                avatarFallback
            }
        }
    }

    #if canImport(UIKit)
    private var localAvatarImage: Image? {
        // Decoded once and cached — this runs on every body pass otherwise.
        guard let localAvatarData, let uiImage = LocalAvatarCache.image(for: localAvatarData) else {
            return nil
        }
        return Image(uiImage: uiImage)
    }
    #else
    private var localAvatarImage: Image? { nil }
    #endif

    private var avatarFallback: some View {
        Image(systemName: "person.fill")
            .font(SpendWiseFont.scaled(size: 18, weight: .medium))
            .foregroundStyle(SpendWiseColors.textSecondary)
            .frame(width: profileAvatarSize, height: profileAvatarSize)
            .glassEffect(.regular, in: .circle)
    }

    private var greeting: String {
        let hour = Calendar.current.component(.hour, from: Date())
        let name = profile?.displayName.components(separatedBy: " ").first ?? ""
        let timeGreeting: String
        if hour < 12 { timeGreeting = "Good morning" }
        else if hour < 17 { timeGreeting = "Good afternoon" }
        else { timeGreeting = "Good evening" }
        return name.isEmpty ? timeGreeting : "\(timeGreeting), \(name)"
    }

    /// Direct jump from the month picker (vs. single chevron steps).
    private func jumpToMonth(_ month: String) {
        let current = MonthKeyFormatter.monthKey(for: Date())
        guard month <= current, month != displayMonth else { return }
        withAnimation(SpendWiseMotionGrammar.morph) {
            displayMonth = month
            noticeIndex = 0
        }
        guard !userId.isEmpty else { return }
        scheduleDashboardLoad(for: month)
    }

    private var isDisplayingCurrentMonth: Bool {
        displayMonth == MonthKeyFormatter.monthKey(for: Date())
    }

    private func navigateMonth(by delta: Int) {
        let newMonth: String?
        if delta < 0 {
            newMonth = MonthKeyNavigator.previousMonth(from: displayMonth)
        } else {
            newMonth = MonthKeyNavigator.nextMonth(from: displayMonth)
        }
        guard let newMonth else { return }
        let current = MonthKeyFormatter.monthKey(for: Date())
        if newMonth > current { return }
        withAnimation(SpendWiseMotionGrammar.morph) {
            displayMonth = newMonth
            noticeIndex = 0
        }
        guard !userId.isEmpty else { return }
        scheduleDashboardLoad(for: newMonth)
    }

    private func scheduleDashboardLoad(for month: String) {
        monthLoadTask?.cancel()
        monthLoadTask = Task {
            do {
                try await viewModel.load(userId: userId, month: month, currencyCode: profile?.currency ?? "USD")
            } catch {
                // `viewModel.errorMessage` already reflects the failure.
            }
        }
    }

    // MARK: - Wallet Import Banner

    /// Surfaces pending Apple Wallet transactions awaiting review. Hidden
    /// when there's nothing to review or the feature isn't wired/available.
    @ViewBuilder
    private var walletImportBanner: some View {
        if walletImportCount > 0, let onWalletImportTap {
            Button {
                HapticFeedback.light()
                onWalletImportTap()
            } label: {
                HStack(spacing: SpendWiseSpacing.md) {
                    Image(systemName: "wallet.bifold.fill")
                        .font(SpendWiseFont.scaled(size: 22, weight: .semibold))
                        .foregroundStyle(SpendWiseColors.accentBlue)

                    VStack(alignment: .leading, spacing: 2) {
                        Text("\(walletImportCount) Apple Pay transaction\(walletImportCount == 1 ? "" : "s") to review")
                            .font(SpendWiseFont.callout)
                            .foregroundStyle(SpendWiseColors.textPrimary)
                        Text("Approve to add them to Activity.")
                            .font(SpendWiseFont.caption)
                            .foregroundStyle(SpendWiseColors.textSecondary)
                    }

                    Spacer(minLength: 0)

                    Image(systemName: "chevron.right")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(SpendWiseColors.textTertiary)
                }
                .padding(SpendWiseSpacing.lg)
                .background(SpendWiseColors.accentBlue.opacity(0.08))
                .clipShape(RoundedRectangle(cornerRadius: SpendWiseRadius.lg, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: SpendWiseRadius.lg, style: .continuous)
                        .strokeBorder(SpendWiseColors.accentBlue.opacity(0.2), lineWidth: 1)
                )
            }
            .buttonStyle(.spendWiseTappable)
            .accessibilityLabel("\(walletImportCount) Apple Pay transactions ready to review")
            .accessibilityHint("Opens the Wallet import inbox")
        }
    }

    // MARK: - Month-over-Month Insights

    private var insightsSection: some View {
        VStack(alignment: .leading, spacing: SpendWiseSpacing.md) {
            sectionHeader("Month over Month")

            // De-boxed: a list, not an object — no card fencing.
            VStack(spacing: SpendWiseSpacing.lg) {
                ForEach(viewModel.monthOverMonthInsights) { insight in
                    insightRow(insight)
                }
            }
            .padding(.horizontal, SpendWiseSpacing.xs)
        }
    }

    private func insightRow(_ insight: MonthOverMonthInsight) -> some View {
        let info = CategoryIcon.info(for: insight.category)
        let isUp = insight.direction == .up
        let color = isUp ? SpendWiseColors.accentOrange : SpendWiseColors.accentGreen
        let arrow = isUp ? "arrow.up.right" : "arrow.down.right"
        let currencyCode = profile?.currency ?? "USD"

        let percentText: String
        if let pct = insight.percentChange {
            percentText = "\(Int(abs(pct).rounded()))%"
        } else {
            percentText = "New"
        }

        return HStack(spacing: SpendWiseSpacing.md) {
            CategoryIconView(category: insight.category, size: 30)

            VStack(alignment: .leading, spacing: 2) {
                Text(info.label)
                    .font(SpendWiseFont.callout)
                    .foregroundStyle(SpendWiseColors.textPrimary)
                HStack(spacing: 4) {
                    Image(systemName: arrow)
                        .font(.caption2.weight(.bold))
                    Text("\(isUp ? "Up" : "Down") \(percentText) vs last month")
                        .font(SpendWiseFont.caption)
                }
                .foregroundStyle(color)
            }

            Spacer()

            Text("\(isUp ? "+" : "-")\(CurrencyFormatter.format(insight.absoluteDelta, currencyCode: currencyCode))")
                .font(SpendWiseFont.amount)
                .foregroundStyle(color)
        }
    }

    // MARK: - Monthly Recap

    private func monthlyRecapSection(_ recap: MonthlyRecap) -> some View {
        VStack(alignment: .leading, spacing: SpendWiseSpacing.md) {
            sectionHeader("Monthly Recap")

            GlassCard(cornerRadius: SpendWiseRadius.lg, padding: SpendWiseSpacing.lg) {
                VStack(alignment: .leading, spacing: SpendWiseSpacing.md) {
                    // FUSION: the recap leads with one sentence. The metric
                    // grid waits behind a tap.
                    Button {
                        HapticFeedback.light()
                        withAnimation(SpendWiseAnimation.snappy) {
                            recapExpanded.toggle()
                        }
                    } label: {
                        HStack(spacing: SpendWiseSpacing.sm) {
                            Text(recapSentence(recap))
                                .font(SpendWiseFont.callout)
                                .foregroundStyle(SpendWiseColors.textPrimary)
                                .multilineTextAlignment(.leading)
                                .fixedSize(horizontal: false, vertical: true)
                            Spacer(minLength: 0)
                            Image(systemName: "chevron.down")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(SpendWiseColors.textTertiary)
                                .rotationEffect(.degrees(recapExpanded ? 180 : 0))
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.spendWiseTappable)
                    .accessibilityHint(recapExpanded ? "Hides recap details" : "Shows recap details")

                    if recapExpanded {
                        // The unfold tells the story BEHIND the sentence —
                        // never repeats it. Proportion is drawn, not spelled
                        // out with dots and percent signs.
                        VStack(alignment: .leading, spacing: SpendWiseSpacing.lg) {
                            if !recap.topCategories.isEmpty {
                                VStack(alignment: .leading, spacing: SpendWiseSpacing.md) {
                                    Text("Where it went")
                                        .font(SpendWiseFont.label)
                                        .foregroundStyle(SpendWiseColors.textTertiary)

                                    ForEach(Array(recap.topCategories.prefix(3).enumerated()), id: \.offset) { _, top in
                                        recapCategoryLeader(top)
                                    }
                                }
                            }

                            if let biggest = recap.biggestOneOffExpense {
                                Divider().overlay(SpendWiseColors.separator)

                                HStack(spacing: SpendWiseSpacing.md) {
                                    CategoryIconView(category: biggest.category, size: 30)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(biggest.cleanedMerchantName)
                                            .font(SpendWiseFont.callout)
                                            .foregroundStyle(SpendWiseColors.textPrimary)
                                            .lineLimit(1)
                                        Text("Biggest one-off")
                                            .font(SpendWiseFont.caption)
                                            .foregroundStyle(SpendWiseColors.textTertiary)
                                    }
                                    Spacer()
                                    Text(CurrencyFormatter.format(biggest.amount, currencyCode: biggest.currency))
                                        .font(SpendWiseFont.moneyCallout)
                                        .foregroundStyle(SpendWiseColors.textPrimary)
                                }
                            }
                        }
                        .padding(.top, SpendWiseSpacing.xs)
                        .transition(.opacity.combined(with: .move(edge: .top)))
                    }
                }
            }
        }
    }

    /// "June: saved 18% · ₹4,200 recurring · under budget" — the recap in
    /// one breath.
    private func recapSentence(_ recap: MonthlyRecap) -> String {
        var parts: [String] = []
        // Savings rate only exists once income does — absence stays silent
        // instead of reading like a broken stat.
        if let rate = recap.savingsRate {
            parts.append("Saved \(Int((rate * 100).rounded()))%")
        }
        parts.append("\(CurrencyFormatter.format(recap.recurringTotal, currencyCode: profile?.currency ?? "USD")) recurring")
        parts.append(budgetResultText(recap).lowercased())
        return parts.joined(separator: " · ")
    }

    /// One category, drawn to scale: name and amount above a thin bar whose
    /// length IS the percentage.
    private func recapCategoryLeader(_ top: MonthlyRecapCategory) -> some View {
        let info = CategoryIcon.info(for: top.category)
        let fraction: Double = viewModel.totalSpent > .zero
            ? min(1, (NSDecimalNumber(decimal: top.amount).doubleValue / NSDecimalNumber(decimal: viewModel.totalSpent).doubleValue))
            : 0

        return VStack(alignment: .leading, spacing: 5) {
            HStack(alignment: .firstTextBaseline, spacing: SpendWiseSpacing.sm) {
                Text(info.label)
                    .font(SpendWiseFont.caption)
                    .foregroundStyle(SpendWiseColors.textSecondary)
                    .lineLimit(1)
                Spacer(minLength: SpendWiseSpacing.md)
                Text(CurrencyFormatter.format(top.amount, currencyCode: profile?.currency ?? "USD"))
                    .font(SpendWiseFont.moneyCaption)
                    .foregroundStyle(SpendWiseColors.textPrimary)
                Text("\(Int((fraction * 100).rounded()))%")
                    .font(SpendWiseFont.label)
                    .foregroundStyle(SpendWiseColors.textTertiary)
                    .frame(minWidth: 32, alignment: .trailing)
            }

            GeometryReader { proxy in
                ZStack(alignment: .leading) {
                    Capsule().fill(SpendWiseColors.progressTrack)
                    Capsule()
                        .fill(info.color.opacity(0.85))
                        .frame(width: max(3, proxy.size.width * fraction.sanitizedFraction))
                }
            }
            .frame(height: 3)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(info.label): \(CurrencyFormatter.format(top.amount, currencyCode: profile?.currency ?? "USD")), \(Int((fraction * 100).rounded())) percent of spending")
    }

    private func budgetResultText(_ recap: MonthlyRecap) -> String {
        guard let delta = recap.budgetDelta else { return "Not set" }
        let amount = CurrencyFormatter.format(abs(delta), currencyCode: profile?.currency ?? "USD")
        if delta == .zero {
            return "On target"
        }
        return delta > .zero ? "\(amount) left" : "\(amount) over"
    }

    // MARK: - Monthly Trends

    private var monthlyTrendsSection: some View {
        GlassCard(cornerRadius: SpendWiseRadius.lg, padding: SpendWiseSpacing.lg) {
            MonthlyTrendChart(
                trends: viewModel.monthlyTrends,
                currencyCode: profile?.currency ?? "USD"
            )
        }
    }

    // MARK: - Category Breakdown

    private var categoryBreakdownSection: some View {
        VStack(alignment: .leading, spacing: SpendWiseSpacing.md) {
            HStack {
                sectionHeader("Spending by Category")
                Spacer()
                if viewModel.categoryBreakdown.count > 5 {
                    Button {
                        HapticFeedback.light()
                        showAllCategories = true
                    } label: {
                        Text("Show More")
                            .font(SpendWiseFont.caption)
                            .foregroundStyle(SpendWiseColors.accentBlue)
                    }
                    .buttonStyle(.spendWiseTappable)
                }
            }

            // De-boxed: rows breathe on the canvas.
            VStack(spacing: SpendWiseSpacing.lg) {
                ForEach(Array(viewModel.categoryBreakdown.prefix(5).enumerated()), id: \.offset) { _, item in
                    categoryRow(category: item.category, amount: item.amount)
                }
            }
            .padding(.horizontal, SpendWiseSpacing.xs)
        }
    }

    private var allCategoriesSheet: some View {
        NavigationStack {
            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: SpendWiseSpacing.md) {
                    GlassCard(cornerRadius: SpendWiseRadius.lg, padding: SpendWiseSpacing.lg) {
                        VStack(spacing: SpendWiseSpacing.md) {
                            ForEach(Array(viewModel.categoryBreakdown.enumerated()), id: \.offset) { _, item in
                                categoryRow(category: item.category, amount: item.amount)
                            }
                        }
                    }
                }
                .padding(.horizontal, SpendWiseSpacing.xl)
                .padding(.top, SpendWiseSpacing.lg)
                .padding(.bottom, SpendWiseSpacing.xxl)
            }
            .spendWiseScreenBackground()
            .navigationTitle("All Categories")
            .toolbar {
                ToolbarItem(placement: .automatic) {
                    Button("Done") {
                        showAllCategories = false
                    }
                    .foregroundStyle(SpendWiseColors.accentBlue)
                }
            }
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.hidden)
    }

    private func categoryRow(category: String, amount: Decimal) -> some View {
        let maxAmount = viewModel.categoryBreakdown.first?.amount ?? 1
        let progress = maxAmount > 0 ? NSDecimalNumber(decimal: amount).doubleValue / NSDecimalNumber(decimal: maxAmount).doubleValue : 0
        let info = CategoryIcon.info(for: category)
        let displayName = viewModel.categoryDisplayName(for: category)
        let totalSpent = viewModel.totalSpent
        let percent = totalSpent > .zero ? Int((NSDecimalNumber(decimal: amount / totalSpent * 100).doubleValue).rounded()) : 0

        return HStack(spacing: SpendWiseSpacing.md) {
            CategoryIconView(category: category, size: 32)

            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text(displayName)
                        .font(SpendWiseFont.callout)
                        .foregroundStyle(SpendWiseColors.textPrimary)
                    Spacer()
                    HStack(spacing: 6) {
                        Text(CurrencyFormatter.format(amount, currencyCode: profile?.currency ?? "USD"))
                            .font(SpendWiseFont.moneyCallout)
                            .foregroundStyle(SpendWiseColors.textPrimary)
                        Text("\(percent)%")
                            .font(SpendWiseFont.caption)
                            .foregroundStyle(info.color)
                    }
                }

                GeometryReader { geometry in
                    ZStack(alignment: .leading) {
                        Capsule().fill(SpendWiseColors.progressTrack)
                        Capsule()
                            .fill(info.color.opacity(0.85))
                            .frame(width: max(3, geometry.size.width * progress.sanitizedFraction))
                    }
                }
                .frame(height: 3)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(displayName): \(CurrencyFormatter.format(amount, currencyCode: profile?.currency ?? "USD")), \(percent) percent of total spending")
    }

    // MARK: - Analysis (Trends + Category Breakdown)

    private var analysisSection: some View {
        VStack(alignment: .leading, spacing: SpendWiseSpacing.md) {
            sectionHeader("Analysis")

            if !viewModel.monthlyTrends.isEmpty {
                monthlyTrendsSection
            }
            if !viewModel.categoryBreakdown.isEmpty {
                categoryBreakdownSection
            }
        }
    }

    // MARK: - Savings Goals

    @ViewBuilder
    private var goalsSection: some View {
        // No goals + promo dismissed → the section disappears entirely.
        // A permanent "set a goal" ad in tier-1 wears out its welcome.
        if viewModel.activeGoals.isEmpty && goalsPromoDismissed {
            EmptyView()
        } else {
            goalsSectionContent
        }
    }

    private var goalsSectionContent: some View {
        VStack(alignment: .leading, spacing: SpendWiseSpacing.md) {
            HStack {
                sectionHeader("Savings Goals")
                Spacer()
                Button {
                    HapticFeedback.light()
                    onGoalsTap?()
                } label: {
                    Text(viewModel.activeGoals.isEmpty ? "Add Goal" : "See All")
                        .font(SpendWiseFont.caption)
                        .foregroundStyle(SpendWiseColors.accentBlue)
                }
                .buttonStyle(.spendWiseTappable)
            }

            if viewModel.activeGoals.isEmpty {
                // ZStack instead of a button-inside-a-button: nested buttons
                // make first taps land unpredictably. The card and the ✕ are
                // now sibling tap targets.
                ZStack(alignment: .topTrailing) {
                    Button {
                        HapticFeedback.medium()
                        onGoalsTap?()
                    } label: {
                        GlassCard(cornerRadius: SpendWiseRadius.lg, padding: SpendWiseSpacing.lg) {
                            HStack(spacing: SpendWiseSpacing.md) {
                                Image(systemName: "target")
                                    .font(SpendWiseFont.scaled(size: 28, weight: .medium))
                                    .foregroundStyle(SpendWiseColors.accentBlue)

                                VStack(alignment: .leading, spacing: 4) {
                                    Text("Set a savings goal")
                                        .font(SpendWiseFont.callout)
                                        .foregroundStyle(SpendWiseColors.textPrimary)
                                    Text("Track progress toward vacations, purchases & more")
                                        .font(SpendWiseFont.caption)
                                        .foregroundStyle(SpendWiseColors.textTertiary)
                                        .lineLimit(2)
                                }

                                Spacer(minLength: 36) // room for the ✕
                            }
                        }
                    }
                    .buttonStyle(.spendWiseTappable)

                    Button {
                        HapticFeedback.light()
                        withAnimation(SpendWiseAnimation.standard) {
                            goalsPromoDismissed = true
                        }
                    } label: {
                        Image(systemName: "xmark")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(SpendWiseColors.textTertiary)
                            .frame(width: 32, height: 32)
                            .background(SpendWiseColors.surfaceHover)
                            .clipShape(Circle())
                            .contentShape(Circle())
                    }
                    .buttonStyle(.spendWiseTappable)
                    .padding(SpendWiseSpacing.md)
                    .accessibilityLabel("Dismiss savings goal suggestion")
                }
            } else {
                Button {
                    HapticFeedback.light()
                    onGoalsTap?()
                } label: {
                    GlassCard(cornerRadius: SpendWiseRadius.lg, padding: SpendWiseSpacing.lg) {
                        VStack(spacing: SpendWiseSpacing.md) {
                            ForEach(Array(viewModel.activeGoals.prefix(2))) { goal in
                                goalRow(goal)
                            }
                        }
                    }
                }
                .buttonStyle(.spendWiseTappable)
            }
        }
    }

    private func goalRow(_ goal: SavingsGoal) -> some View {
        let currencyCode = profile?.currency ?? "USD"
        let progressColor = goal.progress >= 0.75 ? SpendWiseColors.accentGreen : goal.progress >= 0.4 ? SpendWiseColors.accentBlue : SpendWiseColors.accentOrange

        return VStack(alignment: .leading, spacing: SpendWiseSpacing.sm) {
            HStack(spacing: SpendWiseSpacing.sm) {
                Image(systemName: goal.icon)
                    .font(SpendWiseFont.scaled(size: 14, weight: .semibold))
                    .foregroundStyle(progressColor)
                Text(goal.name)
                    .font(SpendWiseFont.callout)
                    .foregroundStyle(SpendWiseColors.textPrimary)
                    .lineLimit(1)
                Spacer()
                Text("\(Int(goal.progress * 100))%")
                    .font(SpendWiseFont.caption)
                    .foregroundStyle(progressColor)
            }

            BudgetProgressBar(progress: goal.progress, height: 6, tint: progressColor)

            HStack {
                Text("\(CurrencyFormatter.format(goal.currentSaved, currencyCode: currencyCode)) saved")
                    .font(SpendWiseFont.caption)
                    .foregroundStyle(SpendWiseColors.textSecondary)
                Spacer()
                Text("of \(CurrencyFormatter.format(goal.targetAmount, currencyCode: currencyCode))")
                    .font(SpendWiseFont.caption)
                    .foregroundStyle(SpendWiseColors.textTertiary)
            }

            if let deadline = goal.deadline {
                let daysLeft = Calendar.current.dateComponents([.day], from: Date(), to: deadline).day ?? 0
                HStack(spacing: SpendWiseSpacing.sm) {
                    if daysLeft > 0 {
                        Text("\(daysLeft) days remaining")
                            .font(SpendWiseFont.label)
                            .foregroundStyle(daysLeft < 30 ? SpendWiseColors.accentOrange : SpendWiseColors.textTertiary)
                    }
                    if let perDay = goal.requiredPerDay {
                        Text("·")
                            .font(SpendWiseFont.label)
                            .foregroundStyle(SpendWiseColors.textTertiary)
                        Text("\(CurrencyFormatter.format(perDay, currencyCode: currencyCode))/day")
                            .font(SpendWiseFont.label)
                            .foregroundStyle(SpendWiseColors.accentOrange)
                    }
                }
            }
        }
    }

    private var isOverBudget: Bool {
        guard let budget = viewModel.monthlyBudget, budget > 0 else { return false }
        return viewModel.budgetSpent > budget
    }

    // MARK: - Off-month pill
    //
    // Browsing the past gets an explicit marker and a one-tap way home,
    // so current-state cards below never read as March's data.

    @ViewBuilder
    private var offMonthPill: some View {
        if !isDisplayingCurrentMonth {
            HStack {
                Spacer()
                Button {
                    HapticFeedback.selection()
                    jumpToMonth(MonthKeyFormatter.monthKey(for: Date()))
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "clock.arrow.circlepath")
                            .font(.caption.weight(.semibold))
                        Text("Browsing \(heroMonthName) · Back to now")
                            .font(SpendWiseFont.caption.weight(.semibold))
                    }
                    .foregroundStyle(SpendWiseColors.accentBlue)
                    .padding(.horizontal, SpendWiseSpacing.lg)
                    .padding(.vertical, 8)
                    .background(SpendWiseColors.blueSelectedSurface)
                    .clipShape(Capsule())
                    .overlay(
                        Capsule().strokeBorder(SpendWiseColors.accentBlue.opacity(0.25), lineWidth: 0.7)
                    )
                }
                .buttonStyle(.spendWiseTappable)
                .accessibilityLabel("Browsing \(heroMonthName). Tap to return to the current month.")
                Spacer()
            }
        }
    }

    // MARK: - First-week momentum
    //
    // A brand-new account's Home is otherwise a ghost town — no notices,
    // no week strip, no diary. This card IS the content until data exists.

    @ViewBuilder
    private var firstWeekMomentumCard: some View {
        if isDisplayingCurrentMonth, viewModel.transactionCount == 0, !viewModel.isLoading {
            EmptyStateView(
                icon: "sparkles",
                title: "Your dashboard builds itself from here",
                message: "Log one expense and SpendWise starts noticing patterns, pacing your budget, and lighting your streak.",
                action: .init(title: "Add your first expense", icon: "plus") {
                    HapticFeedback.medium()
                    onAddExpense?(.expense)
                }
            )
        }
    }

    // MARK: - Today
    //
    // The diary's first page: what happened today, count and total in the
    // header. Empty today = a quiet invitation, not a blank.

    @ViewBuilder
    private var todaySection: some View {
        if isDisplayingCurrentMonth, viewModel.transactionCount > 0 {
            let entries = viewModel.todayExpenses
            let todayTotal = entries.reduce(Decimal.zero) { $0 + $1.amount }

            VStack(alignment: .leading, spacing: SpendWiseSpacing.md) {
                HStack {
                    sectionHeader("Today")
                    Spacer()
                    if !entries.isEmpty {
                        Text("\(entries.count) \(entries.count == 1 ? "entry" : "entries") · \(CurrencyFormatter.format(todayTotal, currencyCode: profile?.currency ?? "USD"))")
                            .font(SpendWiseFont.caption)
                            .foregroundStyle(SpendWiseColors.textSecondary)
                            .contentTransition(.numericText())
                    }
                }

                if entries.isEmpty {
                    GlassCard(cornerRadius: SpendWiseRadius.lg, padding: SpendWiseSpacing.lg) {
                        HStack(spacing: SpendWiseSpacing.md) {
                            Image(systemName: "moon.stars")
                                .font(SpendWiseFont.scaled(size: 17, weight: .medium))
                                .foregroundStyle(SpendWiseColors.textTertiary)
                            Text(streak > 0
                                 ? "Nothing logged yet today — one entry keeps the flame."
                                 : "Nothing logged yet today.")
                                .font(SpendWiseFont.callout)
                                .foregroundStyle(SpendWiseColors.textSecondary)
                            Spacer(minLength: 0)
                        }
                    }
                } else {
                    // Bare rows, diary-style: cards mean "insight", the
                    // ledger sits directly on the canvas — same grammar as
                    // Activity.
                    VStack(spacing: 2) {
                        ForEach(Array(entries.prefix(5).enumerated()), id: \.element.id) { index, expense in
                            if index > 0 {
                                Divider().overlay(SpendWiseColors.separator)
                            }
                            recentExpenseRow(expense)
                        }
                    }
                    .padding(.horizontal, SpendWiseSpacing.xs)
                }
            }
        } else if !isDisplayingCurrentMonth {
            // Past months keep the classic recents peek.
            recentExpensesSection
        }
    }

    private var streak: Int { profile?.currentStreak ?? 0 }

    // MARK: - Bill gating
    //
    // Home only cares about THIS week's bills; the full 30-day list lives
    // in Plan. Anything inside 72 hours is urgent and outranks goals.

    private var homeBills: [UpcomingBill] {
        guard isDisplayingCurrentMonth else { return [] }
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: Date())
        return viewModel.upcomingBills.filter { bill in
            let days = calendar.dateComponents([.day], from: today, to: calendar.startOfDay(for: bill.dueDate)).day ?? 99
            return days >= 0 && days <= 7
        }
    }

    private var hasUrgentBill: Bool {
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: Date())
        return homeBills.contains { bill in
            let days = calendar.dateComponents([.day], from: today, to: calendar.startOfDay(for: bill.dueDate)).day ?? 99
            return days <= 3
        }
    }

    // MARK: - Upcoming Bills

    private var upcomingBillsSection: some View {
        VStack(alignment: .leading, spacing: SpendWiseSpacing.md) {
            HStack {
                sectionHeader("Due This Week")
                Spacer()
                Text(CurrencyFormatter.format(homeBills.reduce(Decimal.zero) { $0 + $1.amount }, currencyCode: profile?.currency ?? "USD"))
                    .font(SpendWiseFont.moneyCaption)
                    .foregroundStyle(SpendWiseColors.textSecondary)
                if onBillsTap != nil {
                    Button {
                        HapticFeedback.light()
                        onBillsTap?()
                    } label: {
                        Text("See All")
                            .font(SpendWiseFont.caption)
                            .foregroundStyle(SpendWiseColors.accentBlue)
                    }
                    .buttonStyle(.spendWiseTappable)
                }
            }

            GlassCard(cornerRadius: SpendWiseRadius.lg, padding: SpendWiseSpacing.lg) {
                VStack(spacing: 2) {
                    ForEach(Array(homeBills.prefix(5).enumerated()), id: \.element.id) { index, bill in
                        if index > 0 {
                            Divider().overlay(SpendWiseColors.separator)
                                .background(SpendWiseColors.separator)
                        }
                        billRow(bill)
                    }
                }
            }
        }
    }

    private func billRow(_ bill: UpcomingBill) -> some View {
        let isDueSoon = Calendar.current.dateComponents([.day], from: Date(), to: bill.dueDate).day ?? 99 < 7

        return HStack(spacing: SpendWiseSpacing.md) {
            MerchantLogoView(merchant: bill.cleanedMerchantName, category: bill.category, size: 34)

            Text(bill.cleanedMerchantName)
                .font(SpendWiseFont.callout)
                .foregroundStyle(SpendWiseColors.textPrimary)
                .lineLimit(1)

            Spacer(minLength: SpendWiseSpacing.md)

            MoneyStatusColumn(
                label: "due \(billDateString(bill.dueDate))",
                amount: bill.amount,
                currencyCode: bill.currency,
                tint: isDueSoon ? SpendWiseColors.accentOrange : SpendWiseColors.textPrimary
            )

            // Bill action buttons. 40pt hit areas (visuals stay 20pt glyphs)
            // so paid/skip aren't fat-finger neighbours.
            HStack(spacing: 2) {
                Button {
                    HapticFeedback.success()
                    Task { await viewModel.markBillPaid(bill: bill) }
                } label: {
                    Image(systemName: "checkmark.circle.fill")
                        .font(SpendWiseFont.scaled(size: 20, weight: .medium))
                        .foregroundStyle(SpendWiseColors.accentGreen)
                        .frame(width: 40, height: 40)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.spendWiseTappable)
                .accessibilityLabel("Mark \(bill.cleanedMerchantName) as paid")

                Button {
                    HapticFeedback.light()
                    Task { await viewModel.skipBill(bill: bill) }
                } label: {
                    Image(systemName: "forward.circle.fill")
                        .font(SpendWiseFont.scaled(size: 20, weight: .medium))
                        .foregroundStyle(SpendWiseColors.accentOrange)
                        .frame(width: 40, height: 40)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.spendWiseTappable)
                .accessibilityLabel("Skip \(bill.cleanedMerchantName)")
            }
            .opacity(viewModel.isProcessingBillAction ? 0.4 : 1)
        }
        .padding(.vertical, SpendWiseSpacing.sm)
        // `.combine` merges the row into one VoiceOver element, which swallows
        // the two buttons — re-expose them as custom actions.
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(bill.cleanedMerchantName), \(CurrencyFormatter.format(bill.amount, currencyCode: bill.currency)), due \(billDateString(bill.dueDate))")
        .accessibilityAction(named: "Mark as paid") {
            Task { await viewModel.markBillPaid(bill: bill) }
        }
        .accessibilityAction(named: "Skip") {
            Task { await viewModel.skipBill(bill: bill) }
        }
    }

    // MARK: - Merchant Intelligence

    private var merchantIntelligenceSection: some View {
        let currencyCode = profile?.currency ?? "USD"

        return VStack(alignment: .leading, spacing: SpendWiseSpacing.md) {
            collapsibleSectionHeader("Top Merchants", isExpanded: $showMerchantIntelligence)

            if showMerchantIntelligence {
                // De-boxed: the merchant list reads as a list.
                VStack(spacing: SpendWiseSpacing.md) {
                    VStack(spacing: SpendWiseSpacing.md) {
                        ForEach(viewModel.merchantInsights) { merchant in
                            Button {
                                HapticFeedback.light()
                                onMerchantTap?(merchant.merchant)
                            } label: {
                                merchantRow(merchant, currencyCode: currencyCode)
                            }
                            .buttonStyle(.spendWiseTappable)
                            .disabled(onMerchantTap == nil)
                            .accessibilityHint(onMerchantTap == nil ? "" : "Shows this merchant's history")
                            if merchant.id != viewModel.merchantInsights.last?.id {
                                Divider().overlay(SpendWiseColors.separator)
                            }
                        }
                    }
                }
                .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
    }

    private func merchantRow(_ merchant: MerchantInsight, currencyCode: String) -> some View {
        let trendColor: Color = switch merchant.trend {
        case .up: SpendWiseColors.accentOrange
        case .down: SpendWiseColors.accentGreen
        case .flat: SpendWiseColors.textTertiary
        case .new: SpendWiseColors.accentBlue
        }

        let trendIcon: String = switch merchant.trend {
        case .up: "arrow.up.right"
        case .down: "arrow.down.right"
        case .flat: "minus"
        case .new: "sparkles"
        }

        return HStack(spacing: SpendWiseSpacing.md) {
            MerchantLogoView(merchant: merchant.merchant, category: merchant.topCategory, size: 30)

            VStack(alignment: .leading, spacing: 2) {
                Text(merchant.merchant)
                    .font(SpendWiseFont.callout)
                    .foregroundStyle(SpendWiseColors.textPrimary)
                    .lineLimit(1)
                HStack(spacing: 4) {
                    Text("\(merchant.transactionCount) txn\(merchant.transactionCount == 1 ? "" : "s")")
                        .font(SpendWiseFont.caption)
                        .foregroundStyle(SpendWiseColors.textTertiary)
                    Text("·")
                        .font(SpendWiseFont.caption)
                        .foregroundStyle(SpendWiseColors.textTertiary)
                    Text("avg \(CurrencyFormatter.format(merchant.averageAmount, currencyCode: currencyCode))")
                        .font(SpendWiseFont.caption)
                        .foregroundStyle(SpendWiseColors.textTertiary)
                }
            }

            Spacer()

            VStack(alignment: .trailing, spacing: 2) {
                Text(CurrencyFormatter.format(merchant.totalSpent, currencyCode: currencyCode))
                    .font(SpendWiseFont.amount)
                    .foregroundStyle(SpendWiseColors.textPrimary)
                HStack(spacing: 2) {
                    Image(systemName: trendIcon)
                        .font(.caption2.weight(.bold))
                    if let pct = merchant.percentChange {
                        Text("\(Int(abs(pct).rounded()))%")
                            .font(SpendWiseFont.caption)
                    } else {
                        Text("New")
                            .font(SpendWiseFont.caption)
                    }
                }
                .foregroundStyle(trendColor)
            }
        }
    }

    // MARK: - Avoidable Spend Summary

    private func avoidableSpendSection(_ summary: AvoidableSpendSummary) -> some View {
        let currencyCode = profile?.currency ?? "USD"
        let trendColor: Color = switch summary.trend {
        case .up: SpendWiseColors.accentOrange
        case .down: SpendWiseColors.accentGreen
        case .flat: SpendWiseColors.textTertiary
        case .new: SpendWiseColors.accentBlue
        }

        return VStack(alignment: .leading, spacing: SpendWiseSpacing.md) {
            collapsibleSectionHeader("Avoidable Spending", isExpanded: $showAvoidableSpend)

            if showAvoidableSpend {
                avoidableSpendCard(summary, currencyCode: currencyCode, trendColor: trendColor)
                    .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
    }

    private func avoidableSpendCard(
        _ summary: AvoidableSpendSummary,
        currencyCode: String,
        trendColor: Color
    ) -> some View {
        GlassCard(cornerRadius: SpendWiseRadius.lg, padding: SpendWiseSpacing.lg) {
            VStack(alignment: .leading, spacing: SpendWiseSpacing.lg) {
                // Header stats
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(CurrencyFormatter.format(summary.totalAvoidable, currencyCode: currencyCode))
                            .font(SpendWiseFont.sectionAmount)
                            .foregroundStyle(SpendWiseColors.accentOrange)
                        Text("\(summary.avoidableCount) avoidable expense\(summary.avoidableCount == 1 ? "" : "s")")
                            .font(SpendWiseFont.caption)
                            .foregroundStyle(SpendWiseColors.textSecondary)
                    }

                    Spacer()

                    VStack(alignment: .trailing, spacing: 4) {
                        Text("\(Int(summary.avoidablePercentage.rounded()))%")
                            .font(SpendWiseFont.sectionAmount)
                            .foregroundStyle(SpendWiseColors.accentOrange)
                        Text("of total spend")
                            .font(SpendWiseFont.caption)
                            .foregroundStyle(SpendWiseColors.textTertiary)
                    }
                }

                // Trend vs last month
                if let pct = summary.percentChange {
                    let isUp = pct > 0
                    HStack(spacing: 4) {
                        Image(systemName: isUp ? "arrow.up.right" : "arrow.down.right")
                            .font(.caption2.weight(.bold))
                        Text("\(isUp ? "Up" : "Down") \(Int(abs(pct).rounded()))% vs last month")
                            .font(SpendWiseFont.caption)
                    }
                    .foregroundStyle(trendColor)
                    .padding(.horizontal, SpendWiseSpacing.md)
                    .padding(.vertical, SpendWiseSpacing.xs)
                    .background(trendColor.opacity(0.1))
                    .clipShape(Capsule())
                }

                // Weekly breakdown bar chart
                if !summary.weeklyBreakdown.isEmpty {
                    VStack(alignment: .leading, spacing: SpendWiseSpacing.sm) {
                        Text("Weekly Breakdown")
                            .font(SpendWiseFont.caption)
                            .foregroundStyle(SpendWiseColors.textSecondary)

                        let maxAmount = summary.weeklyBreakdown.map(\.amount).max() ?? 1
                        HStack(alignment: .bottom, spacing: SpendWiseSpacing.sm) {
                            ForEach(summary.weeklyBreakdown) { week in
                                VStack(spacing: 4) {
                                    let height = maxAmount > 0
                                        ? CGFloat(NSDecimalNumber(decimal: week.amount).doubleValue / NSDecimalNumber(decimal: maxAmount).doubleValue) * 40
                                        : 0
                                    RoundedRectangle(cornerRadius: 3, style: .continuous)
                                        .fill(SpendWiseColors.accentOrange.opacity(week.amount > 0 ? 0.7 : 0.15))
                                        .frame(height: max(4, height))
                                    Text(week.label)
                                        .font(.caption2)
                                        .foregroundStyle(SpendWiseColors.textTertiary)
                                }
                                .frame(maxWidth: .infinity)
                            }
                        }
                        .frame(height: 60)
                    }
                }

                // Top avoidable categories
                if !summary.topAvoidableCategories.isEmpty {
                    VStack(alignment: .leading, spacing: SpendWiseSpacing.sm) {
                        Text("Top Categories")
                            .font(SpendWiseFont.caption)
                            .foregroundStyle(SpendWiseColors.textSecondary)

                        ForEach(summary.topAvoidableCategories, id: \.category) { item in
                            HStack(spacing: SpendWiseSpacing.sm) {
                                CategoryIconView(category: item.category, size: 22)
                                Text(CategoryIcon.info(for: item.category).label)
                                    .font(SpendWiseFont.caption)
                                    .foregroundStyle(SpendWiseColors.textPrimary)
                                Spacer()
                                Text(CurrencyFormatter.format(item.amount, currencyCode: currencyCode))
                                    .font(SpendWiseFont.moneyCaption)
                                    .foregroundStyle(SpendWiseColors.accentOrange)
                            }
                        }
                    }
                }
            }
        }
    }

    // MARK: - SpendWise Noticed
    //
    // One smart sentence instead of an analytics dump. The collapsed
    // Insights group below remains the drill-down; this card is the pitch.
    // Tap cycles through everything the app noticed this month.

    private var currentNotices: [SpendWiseNotice] {
        SpendWiseNoticedCalculator.notices(
            budgetInsights: viewModel.budgetInsights,
            monthOverMonthInsights: viewModel.monthOverMonthInsights,
            upcomingBills: viewModel.upcomingBills,
            avoidableSpendSummary: viewModel.avoidableSpendSummary,
            merchantInsights: viewModel.merchantInsights,
            monthlyRecap: viewModel.monthlyRecap,
            currencyCode: profile?.currency ?? "USD",
            isCurrentMonth: isDisplayingCurrentMonth
        ) + (isDisplayingCurrentMonth ? extraNotices : [])
    }

    /// Urgent kinds always lead, no matter what showed yesterday.
    private static let urgentNoticeKinds: Set<SpendWiseNotice.Kind> = [
        .overBudget, .budgetPressure, .billDue
    ]

    /// Picks the starting notice: the top one if it's urgent or unseen,
    /// otherwise the first notice that ISN'T what the user saw last time —
    /// the card should never greet you with yesterday's sentence.
    private func applyNoticeFreshness() {
        let notices = currentNotices
        guard notices.count > 1 else { return }
        let top = notices[0]
        if !Self.urgentNoticeKinds.contains(top.kind), top.id == lastShownNoticeId,
           let fresh = notices.indices.first(where: { notices[$0].id != lastShownNoticeId }) {
            noticeIndex = fresh
        }
        lastShownNoticeId = notices[min(noticeIndex, notices.count - 1)].id
    }

    /// Resolves a notice destination to an available navigation action.
    /// nil = this build has nowhere to send it, so no door is drawn.
    private func noticeAction(_ destination: SpendWiseNotice.Destination?) -> (() -> Void)? {
        switch destination {
        case .splitTab:
            return onOpenSplit
        case .billsTab:
            return onBillsTap
        case .budgetTab:
            return onBudgetTap
        case .insights:
            return {
                withAnimation(SpendWiseAnimation.standard) {
                    showInsights = true
                }
            }
        case nil:
            return nil
        }
    }

    private func noticeTint(_ kind: SpendWiseNotice.Kind) -> Color {
        switch kind {
        case .overBudget:
            return SpendWiseColors.accentRed
        case .pacing, .categoryDown, .savingsRate, .splitOwedToYou, .splitSettledUp:
            return SpendWiseColors.accentGreen
        case .budgetPressure, .billDue, .categoryUp, .avoidable, .splitYouOwe:
            return SpendWiseColors.accentOrange
        case .renewals:
            return SpendWiseColors.accentCyan
        case .topMerchant:
            return SpendWiseColors.accentBlue
        }
    }

    @ViewBuilder
    private var spendWiseNoticedCard: some View {
        let notices = currentNotices
        if !notices.isEmpty {
            let notice = notices[min(noticeIndex, notices.count - 1)]
            let tint = noticeTint(notice.kind)

            Button {
                guard notices.count > 1 else { return }
                HapticFeedback.selection()
                withAnimation(SpendWiseAnimation.standard) {
                    noticeIndex = (noticeIndex + 1) % notices.count
                }
                lastShownNoticeId = notices[noticeIndex % notices.count].id
            } label: {
                GlassCard(cornerRadius: SpendWiseRadius.lg, padding: SpendWiseSpacing.lg) {
                    HStack(alignment: .top, spacing: SpendWiseSpacing.md) {
                        Image(systemName: notice.icon)
                            .font(SpendWiseFont.scaled(size: 18, weight: .semibold))
                            .foregroundStyle(tint)
                            .frame(width: 38, height: 38)
                            .background(tint.opacity(0.14))
                            .clipShape(Circle())

                        VStack(alignment: .leading, spacing: 5) {
                            HStack(spacing: 4) {
                                Image(systemName: "sparkles")
                                    .font(.caption2.weight(.semibold))
                                Text("SpendWise noticed")
                                    .font(SpendWiseFont.label)
                                    .tracking(0.8)
                                    .textCase(.uppercase)
                            }
                            .foregroundStyle(SpendWiseColors.textTertiary)

                            Text(notice.text)
                                .font(SpendWiseFont.callout)
                                .foregroundStyle(SpendWiseColors.textPrimary)
                                .fixedSize(horizontal: false, vertical: true)
                                .multilineTextAlignment(.leading)
                                .contentTransition(.opacity)

                            if notices.count > 1 {
                                HStack(spacing: 4) {
                                    ForEach(0..<notices.count, id: \.self) { index in
                                        Circle()
                                            .fill(index == noticeIndex % notices.count
                                                  ? SpendWiseColors.textSecondary
                                                  : SpendWiseColors.surfaceActive)
                                            .frame(width: 5, height: 5)
                                    }
                                }
                                .padding(.top, 2)
                            }
                        }

                        Spacer(minLength: 0)

                        // Visual affordance only — the real tap target is an
                        // overlay SIBLING below (nested Buttons swallow taps).
                        if noticeAction(notice.destination) != nil {
                            Image(systemName: "chevron.right.circle.fill")
                                .font(SpendWiseFont.scaled(size: 22, weight: .semibold))
                                .foregroundStyle(SpendWiseColors.textTertiary)
                        }
                    }
                }
            }
            .buttonStyle(.spendWiseTappable)
            // Notices with a destination get a door, not just a sentence —
            // card tap cycles, the trailing edge navigates. Overlay keeps
            // the two buttons siblings, never nested.
            .overlay(alignment: .trailing) {
                if let action = noticeAction(notice.destination) {
                    Button {
                        HapticFeedback.light()
                        action()
                    } label: {
                        Color.clear
                            .frame(width: 56, height: 56)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.spendWiseTappable)
                    .accessibilityLabel("Open related screen")
                }
            }
            // The dots promise paging — deliver it. Swipe left/right moves
            // through the observations, matching the hero's month gesture.
            .simultaneousGesture(
                DragGesture(minimumDistance: 25)
                    .onEnded { value in
                        guard notices.count > 1,
                              abs(value.translation.width) > abs(value.translation.height) else { return }
                        HapticFeedback.selection()
                        withAnimation(SpendWiseAnimation.standard) {
                            if value.translation.width < 0 {
                                noticeIndex = (noticeIndex + 1) % notices.count
                            } else {
                                noticeIndex = (noticeIndex - 1 + notices.count) % notices.count
                            }
                        }
                        lastShownNoticeId = notices[noticeIndex % notices.count].id
                    }
            )
            .id(notice.id)
            .transition(.opacity)
            .onAppear { applyNoticeFreshness() }
            .accessibilityLabel("SpendWise noticed: \(notice.text)")
            .accessibilityHint(notices.count > 1 ? "Tap for the next observation" : "")
        }
    }

    // MARK: - This Week
    //
    // Always-on rhythm strip: the trailing 7 days as bars, today accented.
    // Current month only — "this week" makes no sense while browsing March.

    @ViewBuilder
    private var thisWeekStrip: some View {
        let days = viewModel.lastSevenDays
        let weekTotal = days.reduce(Decimal.zero) { $0 + $1.total }

        if isDisplayingCurrentMonth, !days.isEmpty, viewModel.transactionCount > 0 {
            GlassCard(cornerRadius: SpendWiseRadius.lg, padding: SpendWiseSpacing.lg) {
                VStack(alignment: .leading, spacing: SpendWiseSpacing.md) {
                    // Header swaps to the held day while a bar is pressed,
                    // and springs back to the week total on release.
                    HStack {
                        Text(pressedWeekDay.map(Self.peekDayLabel) ?? "This week")
                            .font(SpendWiseFont.label)
                            .foregroundStyle(pressedWeekDay == nil ? SpendWiseColors.textTertiary : SpendWiseColors.textPrimary)
                            .textCase(.uppercase)
                            .tracking(0.8)
                            .contentTransition(.opacity)
                        Spacer()
                        Text(CurrencyFormatter.format(pressedWeekDay?.total ?? weekTotal, currencyCode: profile?.currency ?? "USD"))
                            .font(SpendWiseFont.amount)
                            .foregroundStyle(SpendWiseColors.textPrimary)
                            .contentTransition(.numericText())
                    }
                    .animation(SpendWiseAnimation.spring, value: pressedWeekDay)

                    let maxTotal = days.map(\.total).max() ?? 1
                    HStack(alignment: .bottom, spacing: SpendWiseSpacing.sm) {
                        ForEach(days) { day in
                            let isToday = Calendar.current.isDateInToday(day.date)
                            let isPressed = pressedWeekDay == day
                            let ratio = maxTotal > 0
                                ? CGFloat(NSDecimalNumber(decimal: day.total / maxTotal).doubleValue)
                                : 0

                            VStack(spacing: 5) {
                                RoundedRectangle(cornerRadius: 3, style: .continuous)
                                    .fill(isPressed
                                          ? SpendWiseColors.accentBlue
                                          : (day.total > 0
                                             ? (isToday ? SpendWiseColors.accentBlue : SpendWiseColors.accentBlue.opacity(0.45))
                                             : SpendWiseColors.progressTrack))
                                    .frame(height: max(4, ratio * 44))
                                    .scaleEffect(isPressed ? 1.08 : 1, anchor: .bottom)

                                Text(Self.weekdayLetterFormatter.string(from: day.date))
                                    .font(.caption2)
                                    .foregroundStyle(isPressed || isToday ? SpendWiseColors.textPrimary : SpendWiseColors.textTertiary)
                            }
                            .frame(maxWidth: .infinity)
                            .contentShape(Rectangle())
                            // simultaneousGesture so vertical scrolling keeps
                            // working; minimumDistance 0 = fires on touch-down.
                            .simultaneousGesture(
                                DragGesture(minimumDistance: 0)
                                    .onChanged { _ in
                                        if pressedWeekDay != day {
                                            HapticFeedback.light()
                                            withAnimation(SpendWiseAnimation.spring) { pressedWeekDay = day }
                                        }
                                    }
                                    .onEnded { _ in
                                        withAnimation(SpendWiseAnimation.spring) { pressedWeekDay = nil }
                                    }
                            )
                            .accessibilityElement(children: .ignore)
                            .accessibilityLabel("\(day.date.formatted(date: .abbreviated, time: .omitted)): \(CurrencyFormatter.format(day.total, currencyCode: profile?.currency ?? "USD"))")
                        }
                    }
                    .frame(height: 64, alignment: .bottom)
                    .animation(SpendWiseAnimation.springSlow, value: days)
                }
            }
        }
    }

    private static let weekdayLetterFormatter: DateFormatter = {
        let f = DateFormatter(); f.dateFormat = "EEEEE"; return f
    }()

    private static let peekDayFormatter: DateFormatter = {
        let f = DateFormatter(); f.dateFormat = "EEEE, MMM d"; return f
    }()

    /// "Today" / "Tuesday, Jun 9" — the label shown while a day bar is held.
    private static func peekDayLabel(_ day: DailySpend) -> String {
        Calendar.current.isDateInToday(day.date) ? "Today" : peekDayFormatter.string(from: day.date)
    }

    // MARK: - Progressive Reveal Groups

    private var hasInsightsContent: Bool {
        viewModel.monthlyRecap != nil
            || !viewModel.monthlyTrends.isEmpty
            || !viewModel.categoryBreakdown.isEmpty
            || !viewModel.monthOverMonthInsights.isEmpty
            || !viewModel.merchantInsights.isEmpty
            || viewModel.avoidableSpendSummary != nil
    }

    /// Tier 2: all analytical sections behind one disclosure. Recap, trends,
    /// month-over-month, merchants, and avoidable spend keep their own
    /// internals (including nested disclosures) — they just no longer fight
    /// the money-state cards for first-glance attention.
    @ViewBuilder
    private var insightsGroup: some View {
        if hasInsightsContent {
            VStack(alignment: .leading, spacing: SpendWiseSpacing.xl) {
                collapsibleSectionHeader("Insights", isExpanded: $showInsights)

                if showInsights {
                    Group {
                        if let recap = viewModel.monthlyRecap {
                            monthlyRecapSection(recap)
                        }
                        if !viewModel.monthlyTrends.isEmpty || !viewModel.categoryBreakdown.isEmpty {
                            analysisSection
                        }
                        if !viewModel.monthOverMonthInsights.isEmpty {
                            insightsSection
                        }
                        if !viewModel.merchantInsights.isEmpty {
                            merchantIntelligenceSection
                        }
                        if let summary = viewModel.avoidableSpendSummary {
                            avoidableSpendSection(summary)
                        }
                    }
                    .transition(.opacity.combined(with: .move(edge: .top)))
                }
            }
        }
    }

    /// Tier 2: latest spends — a quick Activity peek without duplicating the
    /// whole tab. Always visible because recent activity is a primary Home job.
    @ViewBuilder
    private var recentExpensesSection: some View {
        if !viewModel.recentExpenses.isEmpty {
            VStack(alignment: .leading, spacing: SpendWiseSpacing.md) {
                sectionHeader("Recent Expenses")

                GlassCard(cornerRadius: SpendWiseRadius.lg, padding: SpendWiseSpacing.lg) {
                    VStack(spacing: 2) {
                        ForEach(Array(viewModel.recentExpenses.prefix(5).enumerated()), id: \.element.id) { index, expense in
                            if index > 0 {
                                Divider().overlay(SpendWiseColors.separator)
                            }
                            recentExpenseRow(expense)
                        }
                    }
                }
            }
        }
    }

    private func recentExpenseRow(_ expense: Expense) -> some View {
        let isToday = Calendar.current.isDateInToday(expense.date)
        return HStack(spacing: SpendWiseSpacing.md) {
            MerchantLogoView(merchant: expense.cleanedMerchantName, category: expense.category, size: 32)

            VStack(alignment: .leading, spacing: 2) {
                Text(expense.cleanedMerchantName)
                    .font(SpendWiseFont.callout)
                    .foregroundStyle(SpendWiseColors.textPrimary)
                    .lineLimit(1)
                // Today's diary already says "Today" in the header — repeat
                // the category, not the date, on every row.
                Text(isToday
                     ? CategoryIcon.info(for: CategoryResolver.key(for: expense)).label
                     : expense.date.formatted(date: .abbreviated, time: .omitted))
                    .font(SpendWiseFont.caption)
                    .foregroundStyle(SpendWiseColors.textTertiary)
            }

            Spacer()

            Text(CurrencyFormatter.format(expense.amount, currencyCode: expense.currency))
                .font(SpendWiseFont.amount)
                .foregroundStyle(SpendWiseColors.textPrimary)
        }
        .padding(.vertical, SpendWiseSpacing.sm)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(expense.cleanedMerchantName), \(CurrencyFormatter.format(expense.amount, currencyCode: expense.currency))")
    }

    // MARK: - Helpers

    // Section headers delegate to the shared `SectionHeader` component so
    // typography and accessibility stay consistent with the rest of the app.
    private func sectionHeader(_ title: String) -> some View {
        SectionHeader(title)
    }

    /// Tappable section header with a chevron disclosure indicator. Used for
    /// lower-priority Dashboard sections that are collapsed by default so the
    /// scroll isn't overwhelming on first use.
    private func collapsibleSectionHeader(
        _ title: String,
        isExpanded: Binding<Bool>
    ) -> some View {
        SectionHeader(title, trailing: .chevron(isExpanded))
    }

    private func billDateString(_ date: Date) -> String {
        Self.billDateFormatter.string(from: date)
    }

}
#endif
