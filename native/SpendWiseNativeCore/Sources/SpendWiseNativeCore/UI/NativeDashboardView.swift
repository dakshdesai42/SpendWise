#if canImport(SwiftUI)
import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

public struct NativeDashboardView: View {
    // MARK: - Cached Formatters (avoid repeated allocation)
    private static let monthYearFormatter: DateFormatter = {
        let f = DateFormatter(); f.dateFormat = "MMMM yyyy"; return f
    }()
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

    @State private var showAllCategories = false
    @State private var displayMonth: String
    @State private var monthLoadTask: Task<Void, Never>?
    // Progressive-disclosure: heavy / lower-priority sections default to collapsed
    // so the scroll doesn't fatigue users who only want the top-line summary.
    @AppStorage("dashboard.showMerchantIntelligence") private var showMerchantIntelligence: Bool = false
    @AppStorage("dashboard.showAvoidableSpend") private var showAvoidableSpend: Bool = false

    private let profileAvatarSize: CGFloat = 48

    public init(
        viewModel: DashboardViewModel,
        profile: UserProfile? = nil,
        localAvatarData: Data? = nil,
        userId: String = "",
        month: String = "",
        onAddExpense: ((EntryType) -> Void)? = nil,
        onProfileTap: (() -> Void)? = nil,
        onGoalsTap: (() -> Void)? = nil,
        onBillsTap: (() -> Void)? = nil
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
        self._displayMonth = State(initialValue: month.isEmpty ? MonthKeyFormatter.monthKey(for: Date()) : month)
    }

    public var body: some View {
        ZStack(alignment: .bottomTrailing) {
            ScrollView(.vertical, showsIndicators: false) {
                VStack(spacing: 0) {
                    heroSection
                        .padding(.bottom, SpendWiseSpacing.xxxl)

                    VStack(alignment: .leading, spacing: SpendWiseSpacing.xl) {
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

                            priorityCard
                            if let budget = viewModel.monthlyBudget {
                                budgetProgressCard(budget: budget)
                            }
                            goalsSection
                            if !viewModel.upcomingBills.isEmpty {
                                upcomingBillsSection
                            }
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
                        Spacer(minLength: 100)
                    }
                    .padding(.horizontal, SpendWiseSpacing.xl)
                }
                .padding(.top, SpendWiseSpacing.sm)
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
        .background(SpendWiseColors.background.ignoresSafeArea())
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
        // The full skeleton scaffold that used to live here made "preparing your
        // dashboard" feel slow — a wall of placeholders tricks the eye into
        // thinking the app is still working long after the hero has resolved.
        // A tiny centered indicator keeps the screen honest: it shows something
        // is happening without painting a fake page.
        VStack(spacing: SpendWiseSpacing.sm) {
            ProgressView()
                .controlSize(.regular)
                .tint(SpendWiseColors.accentBlue)
            Text("Loading…")
                .font(SpendWiseFont.caption)
                .foregroundStyle(SpendWiseColors.textTertiary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, SpendWiseSpacing.xxxl)
    }

    private var dashboardLoadingBanner: some View {
        HStack(spacing: SpendWiseSpacing.sm) {
            ProgressView()
                .controlSize(.small)
                .tint(SpendWiseColors.accentBlue)
            Text("Refreshing dashboard…")
                .font(SpendWiseFont.caption)
                .foregroundStyle(SpendWiseColors.textSecondary)
        }
        .padding(.horizontal, SpendWiseSpacing.md)
        .padding(.vertical, SpendWiseSpacing.sm)
        .background(SpendWiseColors.surfaceHover)
        .clipShape(RoundedRectangle(cornerRadius: SpendWiseRadius.sm, style: .continuous))
    }

    private func dashboardErrorBanner(_ message: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 14))
                .foregroundStyle(SpendWiseColors.accentOrange)
            Text(message)
                .font(SpendWiseFont.caption)
                .foregroundStyle(SpendWiseColors.accentOrange)
        }
        .padding(SpendWiseSpacing.md)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(SpendWiseColors.accentOrange.opacity(0.1))
        .clipShape(RoundedRectangle(cornerRadius: SpendWiseRadius.sm, style: .continuous))
    }

    private func dashboardErrorState(_ message: String) -> some View {
        VStack(spacing: SpendWiseSpacing.md) {
            Image(systemName: "wifi.exclamationmark")
                .font(.system(size: 34, weight: .medium))
                .foregroundStyle(SpendWiseColors.accentOrange)
            Text("Couldn't refresh Home")
                .font(SpendWiseFont.headline)
                .foregroundStyle(SpendWiseColors.textPrimary)
            Text(message)
                .font(SpendWiseFont.callout)
                .foregroundStyle(SpendWiseColors.textSecondary)
                .multilineTextAlignment(.center)
            Button("Try Again") {
                HapticFeedback.light()
                guard !userId.isEmpty else { return }
                scheduleDashboardLoad(for: displayMonth)
            }
            .font(SpendWiseFont.callout)
            .foregroundStyle(.white)
            .padding(.horizontal, SpendWiseSpacing.lg)
            .padding(.vertical, SpendWiseSpacing.sm)
            .background(SpendWiseColors.accentBlue)
            .clipShape(Capsule())
            .buttonStyle(.plain)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, SpendWiseSpacing.xxxl)
    }

    // MARK: - Hero Section

    private var heroSection: some View {
        VStack(spacing: 0) {
            // Top bar: greeting + profile avatar
            HStack(alignment: .center, spacing: SpendWiseSpacing.md) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(greeting)
                        .font(SpendWiseFont.title)
                        .foregroundStyle(SpendWiseColors.textPrimary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                }
                .frame(height: profileAvatarSize, alignment: .center)
                .layoutPriority(1)
                Spacer(minLength: 0)
                Button {
                    HapticFeedback.light()
                    onProfileTap?()
                } label: {
                    profileAvatar
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Profile settings")
                .accessibilityHint("Opens your profile and account settings")
            }
            .padding(.horizontal, SpendWiseSpacing.xl)

            monthNavigator
                .frame(maxWidth: .infinity)
                .padding(.top, SpendWiseSpacing.sm)
                .padding(.bottom, 8)

            // Big centered amount — generous breathing room
            VStack(spacing: SpendWiseSpacing.md) {
                Text("Spent this month")
                    .font(SpendWiseFont.caption)
                    .foregroundStyle(SpendWiseColors.textTertiary)
                    .textCase(.uppercase)
                    .tracking(1)

                Text(CurrencyFormatter.format(viewModel.totalSpent, currencyCode: profile?.currency ?? "USD"))
                    .font(SpendWiseFont.heroAmount)
                    .foregroundStyle(SpendWiseColors.textPrimary)
                    .contentTransition(.numericText())
                    .minimumScaleFactor(0.5)
                    .lineLimit(1)
                    .padding(.vertical, SpendWiseSpacing.sm)
            }
            .frame(maxWidth: .infinity)
            .padding(.bottom, 28)
            .accessibilityElement(children: .combine)
            .accessibilityLabel("Total spent this month: \(CurrencyFormatter.format(viewModel.totalSpent, currencyCode: profile?.currency ?? "USD"))")

            // Subtle metadata row
            VStack(spacing: SpendWiseSpacing.sm) {
                if viewModel.totalIncome > .zero {
                    let netBalance = viewModel.totalIncome - viewModel.totalSpent
                    HStack(spacing: SpendWiseSpacing.lg) {
                        HStack(spacing: 4) {
                            Image(systemName: "arrow.down.circle.fill")
                                .font(.system(size: 10, weight: .semibold))
                            Text("+\(CurrencyFormatter.format(viewModel.totalIncome, currencyCode: profile?.currency ?? "USD")) income")
                                .font(SpendWiseFont.caption)
                        }
                        .foregroundStyle(SpendWiseColors.accentGreen)

                        HStack(spacing: 4) {
                            Image(systemName: netBalance >= .zero ? "arrow.up.right" : "arrow.down.right")
                                .font(.system(size: 10, weight: .semibold))
                            Text("Net \(netBalance >= .zero ? "+" : "-")\(CurrencyFormatter.format(netBalance >= .zero ? netBalance : -netBalance, currencyCode: profile?.currency ?? "USD"))")
                                .font(SpendWiseFont.caption)
                        }
                        .foregroundStyle(netBalance >= .zero ? SpendWiseColors.accentGreen : SpendWiseColors.accentRed)
                    }
                }

                HStack(spacing: SpendWiseSpacing.md) {
                    HStack(spacing: 4) {
                        Image(systemName: "arrow.up.arrow.down")
                            .font(.system(size: 10, weight: .semibold))
                        Text("\(viewModel.transactionCount) transactions")
                            .font(SpendWiseFont.caption)
                    }
                    .foregroundStyle(SpendWiseColors.textTertiary)

                    if !viewModel.upcomingBills.isEmpty {
                        HStack(spacing: 4) {
                            Image(systemName: "calendar.badge.clock")
                                .font(.system(size: 10, weight: .semibold))
                            Text("\(CurrencyFormatter.format(viewModel.upcomingBillsTotal, currencyCode: profile?.currency ?? "USD")) upcoming")
                                .font(SpendWiseFont.caption)
                        }
                        .foregroundStyle(SpendWiseColors.textTertiary)
                    }
                }
            }
            .frame(maxWidth: .infinity)
        }
    }

    // MARK: - Floating Add Button

    private var addFAB: some View {
        // Using a SwiftUI `Menu` instead of `.confirmationDialog` — dialog is for
        // destructive / confirming choices; this is "pick an action" which should
        // feel like a native popover anchored to the FAB.
        Menu {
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
            Image(systemName: "plus")
                .font(.system(size: 22, weight: .bold))
                .foregroundStyle(.white)
                .frame(width: 56, height: 56)
                .glassEffect(.regular.tint(.blue), in: .circle)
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
                AsyncImage(url: url) { phase in
                    switch phase {
                    case .success(let image):
                        image
                            .resizable()
                            .scaledToFill()
                            .frame(width: profileAvatarSize, height: profileAvatarSize)
                            .clipShape(Circle())
                    default:
                        avatarFallback
                    }
                }
            } else {
                avatarFallback
            }
        }
    }

    #if canImport(UIKit)
    private var localAvatarImage: Image? {
        guard let localAvatarData, let uiImage = UIImage(data: localAvatarData) else {
            return nil
        }
        return Image(uiImage: uiImage)
    }
    #else
    private var localAvatarImage: Image? { nil }
    #endif

    private var avatarFallback: some View {
        Image(systemName: "person.fill")
            .font(.system(size: 18, weight: .medium))
            .foregroundStyle(SpendWiseColors.textSecondary)
            .frame(width: profileAvatarSize, height: profileAvatarSize)
            .glassEffect(.regular.interactive(), in: .circle)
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

    private var monthNavigator: some View {
        HStack(spacing: SpendWiseSpacing.sm) {
            IconButton("chevron.left", size: .small) {
                HapticFeedback.selection()
                navigateMonth(by: -1)
            }
            .accessibilityLabel("Previous month")
            .accessibilityHint("Shows spending for the previous month")

            Text(displayMonthLabel)
                .font(SpendWiseFont.headline)
                .foregroundStyle(SpendWiseColors.textPrimary)
                .contentTransition(.numericText())
                .frame(minWidth: 148)
                .accessibilityLabel("Currently viewing \(displayMonthLabel)")

            IconButton(
                "chevron.right",
                size: .small,
                isEnabled: !isDisplayingCurrentMonth
            ) {
                HapticFeedback.selection()
                navigateMonth(by: 1)
            }
            .accessibilityLabel("Next month")
            .accessibilityHint(isDisplayingCurrentMonth ? "Already showing the current month" : "Shows spending for the next month")
        }
        .padding(.horizontal, SpendWiseSpacing.sm)
        .padding(.vertical, 2)
        .background(SpendWiseColors.background)
        .clipShape(Capsule())
    }

    private var displayMonthLabel: String {
        guard let date = MonthKeyNavigator.date(from: displayMonth) else {
            return Self.monthYearFormatter.string(from: Date())
        }
        return Self.monthYearFormatter.string(from: date)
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
        withAnimation(SpendWiseAnimation.quick) {
            displayMonth = newMonth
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

    // MARK: - Priority Card

    @ViewBuilder
    private var priorityCard: some View {
        let currencyCode = profile?.currency ?? "USD"

        if let budget = viewModel.monthlyBudget, viewModel.budgetProgress >= 1.0 {
            // Over budget — urgent
            let over = viewModel.budgetSpent - budget
            priorityBanner(
                icon: "exclamationmark.triangle.fill",
                tint: SpendWiseColors.accentRed,
                headline: "Over budget by \(CurrencyFormatter.format(over, currencyCode: currencyCode))",
                subline: "Review your spending to get back on track."
            )
        } else if let budget = viewModel.monthlyBudget, viewModel.budgetProgress >= 0.85 {
            // Approaching budget limit
            let remaining = budget - viewModel.budgetSpent
            priorityBanner(
                icon: "gauge.open.with.lines.needle.67percent.and.arrowtriangle",
                tint: SpendWiseColors.accentOrange,
                headline: "\(CurrencyFormatter.format(remaining, currencyCode: currencyCode)) left in budget",
                subline: "\(Int(viewModel.budgetProgress * 100))% used — tread carefully."
            )
        } else if let nextBill = viewModel.upcomingBills.first,
                  (Calendar.current.dateComponents([.day], from: Date(), to: nextBill.dueDate).day ?? 99) <= 2 {
            // Bill due very soon
            priorityBanner(
                icon: "clock.badge.exclamationmark.fill",
                tint: SpendWiseColors.accentOrange,
                headline: "\(nextBill.cleanedMerchantName) due \(Calendar.current.isDateInToday(nextBill.dueDate) ? "today" : "tomorrow")",
                subline: "\(CurrencyFormatter.format(nextBill.amount, currencyCode: nextBill.currency)) — mark paid or skip."
            )
        }
        // else: nothing urgent → card doesn't appear
    }

    private func priorityBanner(icon: String, tint: Color, headline: String, subline: String) -> some View {
        HStack(spacing: SpendWiseSpacing.md) {
            Image(systemName: icon)
                .font(.system(size: 22, weight: .semibold))
                .foregroundStyle(tint)

            VStack(alignment: .leading, spacing: 2) {
                Text(headline)
                    .font(SpendWiseFont.callout)
                    .foregroundStyle(SpendWiseColors.textPrimary)
                    .lineLimit(2)
                Text(subline)
                    .font(SpendWiseFont.caption)
                    .foregroundStyle(SpendWiseColors.textSecondary)
                    .lineLimit(2)
            }
            Spacer(minLength: 0)
        }
        .padding(SpendWiseSpacing.lg)
        .background(tint.opacity(0.08))
        .clipShape(RoundedRectangle(cornerRadius: SpendWiseRadius.lg, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: SpendWiseRadius.lg, style: .continuous)
                .strokeBorder(tint.opacity(0.2), lineWidth: 1)
        )
    }

    // MARK: - Budget Progress

    private func budgetProgressCard(budget: Decimal) -> some View {
        GlassCard(cornerRadius: SpendWiseRadius.lg, padding: SpendWiseSpacing.lg) {
            VStack(alignment: .leading, spacing: SpendWiseSpacing.md) {
                HStack {
                    Text("Budget")
                        .font(SpendWiseFont.callout)
                        .foregroundStyle(SpendWiseColors.textPrimary)
                    Spacer()
                    Text("\(CurrencyFormatter.format(viewModel.budgetSpent, currencyCode: profile?.currency ?? "USD")) / \(CurrencyFormatter.format(budget, currencyCode: profile?.currency ?? "USD"))")
                        .font(SpendWiseFont.caption)
                        .foregroundStyle(SpendWiseColors.textSecondary)
                }
                BudgetProgressBar(progress: viewModel.budgetProgress, height: 6, showLabel: false)

                let remaining = budget - viewModel.budgetSpent
                HStack {
                    Text(remaining >= .zero ? "\(CurrencyFormatter.format(remaining, currencyCode: profile?.currency ?? "USD")) remaining" : "\(CurrencyFormatter.format(-remaining, currencyCode: profile?.currency ?? "USD")) over budget")
                        .font(SpendWiseFont.amount)
                        .foregroundStyle(remaining >= .zero ? SpendWiseColors.accentGreen : SpendWiseColors.accentRed)
                    Spacer()
                }

                HStack(spacing: SpendWiseSpacing.md) {
                    budgetInsightMetric(
                        title: "Safe Today",
                        value: viewModel.budgetInsights.map {
                            CurrencyFormatter.format($0.safeToSpendToday, currencyCode: profile?.currency ?? "USD")
                        } ?? "No data yet",
                        accent: SpendWiseColors.accentGreen
                    )
                    budgetInsightMetric(
                        title: "Projected",
                        value: viewModel.budgetInsights.map {
                            CurrencyFormatter.format($0.projectedMonthEndSpend, currencyCode: profile?.currency ?? "USD")
                        } ?? "No data yet",
                        accent: viewModel.budgetInsights?.isProjectedToOverspend == true ? SpendWiseColors.accentOrange : SpendWiseColors.accentBlue
                    )
                }
            }
        }
    }

    private func budgetInsightMetric(title: String, value: String, accent: Color) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(SpendWiseFont.label)
                .foregroundStyle(SpendWiseColors.textTertiary)
                .tracking(1)
            Text(value)
                .font(SpendWiseFont.callout)
                .foregroundStyle(accent)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, SpendWiseSpacing.md)
        .padding(.vertical, SpendWiseSpacing.sm)
        .background(SpendWiseColors.surfaceHover)
        .clipShape(RoundedRectangle(cornerRadius: SpendWiseRadius.sm, style: .continuous))
    }

    // MARK: - Month-over-Month Insights

    private var insightsSection: some View {
        VStack(alignment: .leading, spacing: SpendWiseSpacing.md) {
            sectionHeader("Insights")

            GlassCard(cornerRadius: SpendWiseRadius.lg, padding: SpendWiseSpacing.lg) {
                VStack(spacing: SpendWiseSpacing.md) {
                    ForEach(viewModel.monthOverMonthInsights) { insight in
                        insightRow(insight)
                    }
                }
            }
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
                        .font(.system(size: 10, weight: .bold))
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
                    HStack(spacing: SpendWiseSpacing.md) {
                        recapMetricCard(
                            title: "Savings Rate",
                            value: savingsRateText(recap),
                            accent: savingsRateColor(recap)
                        )
                        recapMetricCard(
                            title: "Recurring",
                            value: CurrencyFormatter.format(recap.recurringTotal, currencyCode: profile?.currency ?? "USD"),
                            accent: SpendWiseColors.accentCyan
                        )
                        recapMetricCard(
                            title: "Budget",
                            value: budgetResultText(recap),
                            accent: budgetResultColor(recap)
                        )
                    }

                    if let biggest = recap.biggestOneOffExpense {
                        HStack(spacing: SpendWiseSpacing.md) {
                            CategoryIconView(category: biggest.category, size: 30)
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Biggest one-off")
                                    .font(SpendWiseFont.caption)
                                    .foregroundStyle(SpendWiseColors.textTertiary)
                                Text(biggest.cleanedMerchantName)
                                    .font(SpendWiseFont.callout)
                                    .foregroundStyle(SpendWiseColors.textPrimary)
                                    .lineLimit(1)
                            }
                            Spacer()
                            Text(CurrencyFormatter.format(biggest.amount, currencyCode: biggest.currency))
                                .font(SpendWiseFont.amount)
                                .foregroundStyle(SpendWiseColors.textPrimary)
                        }
                        .padding(.horizontal, SpendWiseSpacing.md)
                        .padding(.vertical, SpendWiseSpacing.sm)
                        .background(SpendWiseColors.surfaceHover)
                        .clipShape(RoundedRectangle(cornerRadius: SpendWiseRadius.sm, style: .continuous))
                    }

                    if !recap.topCategories.isEmpty {
                        VStack(spacing: SpendWiseSpacing.sm) {
                            ForEach(Array(recap.topCategories.prefix(3).enumerated()), id: \.offset) { _, top in
                                let topPercent = viewModel.totalSpent > .zero ? Int((NSDecimalNumber(decimal: top.amount / viewModel.totalSpent * 100).doubleValue).rounded()) : 0
                                HStack(spacing: SpendWiseSpacing.md) {
                                    Text(CategoryIcon.info(for: top.category).label)
                                        .font(SpendWiseFont.caption)
                                        .foregroundStyle(SpendWiseColors.textSecondary)
                                    Spacer()
                                    HStack(spacing: 4) {
                                        Text(CurrencyFormatter.format(top.amount, currencyCode: profile?.currency ?? "USD"))
                                            .font(SpendWiseFont.caption)
                                            .foregroundStyle(SpendWiseColors.textPrimary)
                                        Text("· \(topPercent)%")
                                            .font(SpendWiseFont.caption)
                                            .foregroundStyle(SpendWiseColors.textTertiary)
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    private func recapMetricCard(title: String, value: String, accent: Color) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title)
                .font(SpendWiseFont.label)
                .foregroundStyle(SpendWiseColors.textTertiary)
                .tracking(0.8)
            Text(value)
                .font(SpendWiseFont.caption)
                .foregroundStyle(accent)
                .lineLimit(1)
                .minimumScaleFactor(0.75)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, SpendWiseSpacing.sm)
        .padding(.vertical, SpendWiseSpacing.sm)
        .background(SpendWiseColors.surfaceHover)
        .clipShape(RoundedRectangle(cornerRadius: SpendWiseRadius.sm, style: .continuous))
    }

    private func savingsRateText(_ recap: MonthlyRecap) -> String {
        guard let savingsRate = recap.savingsRate else { return "No income" }
        let percent = Int((savingsRate * 100).rounded())
        return "\(percent)%"
    }

    private func savingsRateColor(_ recap: MonthlyRecap) -> Color {
        guard let savingsRate = recap.savingsRate else { return SpendWiseColors.textTertiary }
        if savingsRate >= 0.2 { return SpendWiseColors.accentGreen }
        if savingsRate >= 0 { return SpendWiseColors.accentOrange }
        return SpendWiseColors.accentRed
    }

    private func budgetResultText(_ recap: MonthlyRecap) -> String {
        guard let delta = recap.budgetDelta else { return "Not set" }
        let amount = CurrencyFormatter.format(abs(delta), currencyCode: profile?.currency ?? "USD")
        if delta == .zero {
            return "On target"
        }
        return delta > .zero ? "\(amount) left" : "\(amount) over"
    }

    private func budgetResultColor(_ recap: MonthlyRecap) -> Color {
        switch recap.budgetResultState {
        case .notSet:
            return SpendWiseColors.textTertiary
        case .underBudget:
            return SpendWiseColors.accentGreen
        case .onBudget:
            return SpendWiseColors.accentBlue
        case .overBudget:
            return SpendWiseColors.accentRed
        }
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
                    .buttonStyle(.plain)
                }
            }

            GlassCard(cornerRadius: SpendWiseRadius.lg, padding: SpendWiseSpacing.lg) {
                VStack(spacing: SpendWiseSpacing.md) {
                    ForEach(Array(viewModel.categoryBreakdown.prefix(5).enumerated()), id: \.offset) { _, item in
                        categoryRow(category: item.category, amount: item.amount)
                    }
                }
            }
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
            .background(SpendWiseColors.background.ignoresSafeArea())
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
        .presentationDragIndicator(.visible)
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
                            .font(SpendWiseFont.callout)
                            .foregroundStyle(SpendWiseColors.textPrimary)
                        Text("\(percent)%")
                            .font(SpendWiseFont.caption)
                            .foregroundStyle(info.color)
                    }
                }

                GeometryReader { geometry in
                    RoundedRectangle(cornerRadius: 2, style: .continuous)
                        .fill(info.color.opacity(0.7))
                        .frame(width: geometry.size.width * progress, height: 4)
                }
                .frame(height: 4)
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

    private var goalsSection: some View {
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
                .buttonStyle(.plain)
            }

            if viewModel.activeGoals.isEmpty {
                Button {
                    HapticFeedback.medium()
                    onGoalsTap?()
                } label: {
                    GlassCard(cornerRadius: SpendWiseRadius.lg, padding: SpendWiseSpacing.lg) {
                        HStack(spacing: SpendWiseSpacing.md) {
                            Image(systemName: "target")
                                .font(.system(size: 28, weight: .medium))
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

                            Spacer(minLength: 0)

                            Image(systemName: "plus.circle.fill")
                                .font(.system(size: 22, weight: .medium))
                                .foregroundStyle(SpendWiseColors.accentBlue)
                        }
                    }
                }
                .buttonStyle(.plain)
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
                .buttonStyle(.plain)
            }
        }
    }

    private func goalRow(_ goal: SavingsGoal) -> some View {
        let currencyCode = profile?.currency ?? "USD"
        let progressColor = goal.progress >= 0.75 ? SpendWiseColors.accentGreen : goal.progress >= 0.4 ? SpendWiseColors.accentBlue : SpendWiseColors.accentOrange

        return VStack(alignment: .leading, spacing: SpendWiseSpacing.sm) {
            HStack(spacing: SpendWiseSpacing.sm) {
                Image(systemName: goal.icon)
                    .font(.system(size: 14, weight: .semibold))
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

            GeometryReader { geometry in
                ZStack(alignment: .leading) {
                    RoundedRectangle(cornerRadius: 3, style: .continuous)
                        .fill(Color.white.opacity(0.08))
                    RoundedRectangle(cornerRadius: 3, style: .continuous)
                        .fill(progressColor)
                        .frame(width: geometry.size.width * goal.progress)
                }
            }
            .frame(height: 6)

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

    // MARK: - Upcoming Bills

    private var upcomingBillsSection: some View {
        VStack(alignment: .leading, spacing: SpendWiseSpacing.md) {
            HStack {
                sectionHeader("Upcoming Bills")
                Spacer()
                Text(CurrencyFormatter.format(viewModel.upcomingBillsTotal, currencyCode: profile?.currency ?? "USD"))
                    .font(SpendWiseFont.caption)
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
                    .buttonStyle(.plain)
                }
            }

            GlassCard(cornerRadius: SpendWiseRadius.lg, padding: SpendWiseSpacing.lg) {
                VStack(spacing: 2) {
                    ForEach(Array(viewModel.upcomingBills.prefix(5).enumerated()), id: \.element.id) { index, bill in
                        if index > 0 {
                            Divider()
                                .background(Color.white.opacity(0.06))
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
            CategoryIconView(category: bill.category, size: 34)

            VStack(alignment: .leading, spacing: 2) {
                Text(bill.cleanedMerchantName)
                    .font(SpendWiseFont.callout)
                    .foregroundStyle(SpendWiseColors.textPrimary)
                HStack(spacing: 4) {
                    Text(billDateString(bill.dueDate))
                        .font(SpendWiseFont.caption)
                        .foregroundStyle(isDueSoon ? SpendWiseColors.accentOrange : SpendWiseColors.textTertiary)
                    if isDueSoon {
                        Text("Soon")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(SpendWiseColors.accentOrange)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1)
                            .background(SpendWiseColors.accentOrange.opacity(0.15))
                            .clipShape(Capsule())
                    }
                }
            }

            Spacer()

            Text(CurrencyFormatter.format(bill.amount, currencyCode: bill.currency))
                .font(SpendWiseFont.amount)
                .foregroundStyle(SpendWiseColors.textPrimary)

            // Bill action buttons
            HStack(spacing: 6) {
                Button {
                    HapticFeedback.success()
                    Task { await viewModel.markBillPaid(bill: bill) }
                } label: {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 20, weight: .medium))
                        .foregroundStyle(SpendWiseColors.accentGreen)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Mark \(bill.cleanedMerchantName) as paid")

                Button {
                    HapticFeedback.light()
                    Task { await viewModel.skipBill(bill: bill) }
                } label: {
                    Image(systemName: "forward.circle.fill")
                        .font(.system(size: 20, weight: .medium))
                        .foregroundStyle(SpendWiseColors.accentOrange)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Skip \(bill.cleanedMerchantName)")
            }
            .opacity(viewModel.isProcessingBillAction ? 0.4 : 1)
        }
        .padding(.vertical, SpendWiseSpacing.sm)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(bill.cleanedMerchantName), \(CurrencyFormatter.format(bill.amount, currencyCode: bill.currency)), due \(billDateString(bill.dueDate))")
    }

    // MARK: - Merchant Intelligence

    private var merchantIntelligenceSection: some View {
        let currencyCode = profile?.currency ?? "USD"

        return VStack(alignment: .leading, spacing: SpendWiseSpacing.md) {
            collapsibleSectionHeader("Top Merchants", isExpanded: $showMerchantIntelligence)

            if showMerchantIntelligence {
                GlassCard(cornerRadius: SpendWiseRadius.lg, padding: SpendWiseSpacing.lg) {
                    VStack(spacing: SpendWiseSpacing.md) {
                        ForEach(viewModel.merchantInsights) { merchant in
                            merchantRow(merchant, currencyCode: currencyCode)
                            if merchant.id != viewModel.merchantInsights.last?.id {
                                Divider().overlay(Color.white.opacity(0.06))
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
            CategoryIconView(category: merchant.topCategory, size: 30)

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
                        .font(.system(size: 9, weight: .bold))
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
                                .font(.system(size: 20, weight: .bold, design: .rounded))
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
                                .font(.system(size: 10, weight: .bold))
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
                                            .font(.system(size: 10))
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
                                        .font(SpendWiseFont.caption)
                                        .foregroundStyle(SpendWiseColors.accentOrange)
                                }
                            }
                        }
                    }
                }
            }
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
