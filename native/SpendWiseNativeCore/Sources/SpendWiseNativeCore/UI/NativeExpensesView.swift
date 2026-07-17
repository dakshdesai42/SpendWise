#if canImport(SwiftUI)
import SwiftUI

public struct NativeExpensesView: View {
    @Bindable private var viewModel: ExpensesFeatureViewModel
    private let userId: String
    private let currencyCode: String
    private let onAddExpense: (() -> Void)?
    private let onEditExpense: ((Expense) -> Void)?
    /// "What IS this expense?" thread providers — supplied by the host so
    /// the detail sheet can speak Budget's language.
    private let budgetThread: ((Expense) -> ExpenseDetailSheet.BudgetThread?)?
    private let onOpenSplit: (() -> Void)?
    private let onOpenBills: (() -> Void)?
    /// Opens the merchant detail screen for a cleaned merchant name.
    private let onViewMerchant: ((String) -> Void)?
    /// The personal↔Split bridge: "Split this" on an expense row. nil hides
    /// the action (e.g. when Split isn't configured).
    private let onSplitExpense: ((Expense) -> Void)?
    private let toastManager: ToastManager?

    @State private var showFilterSheet = false
    @State private var searchText: String = ""
    /// FUSION: tap = look (detail), edit lives one tap deeper.
    @State private var detailExpense: Expense?
    @State private var searchDebounceTask: Task<Void, Never>?
    @State private var monthLoadTask: Task<Void, Never>?
    @State private var hasSeededExpenseMotion = false
    @State private var knownExpenseIDs: Set<String> = []
    @State private var landingExpenseID: String?
    @State private var expenseMotionMonth: String = ""

    public init(
        viewModel: ExpensesFeatureViewModel,
        userId: String = "",
        currencyCode: String = "USD",
        onAddExpense: (() -> Void)? = nil,
        onEditExpense: ((Expense) -> Void)? = nil,
        budgetThread: ((Expense) -> ExpenseDetailSheet.BudgetThread?)? = nil,
        onOpenSplit: (() -> Void)? = nil,
        onOpenBills: (() -> Void)? = nil,
        onViewMerchant: ((String) -> Void)? = nil,
        onSplitExpense: ((Expense) -> Void)? = nil,
        toastManager: ToastManager? = nil
    ) {
        self.viewModel = viewModel
        self.userId = userId
        self.currencyCode = currencyCode
        self.onAddExpense = onAddExpense
        self.onEditExpense = onEditExpense
        self.budgetThread = budgetThread
        self.onOpenSplit = onOpenSplit
        self.onOpenBills = onOpenBills
        self.onViewMerchant = onViewMerchant
        self.onSplitExpense = onSplitExpense
        self.toastManager = toastManager
    }

    public var body: some View {
        // Wrapping in a NavigationStack so `.searchable()` renders the system
        // search field in the nav-bar area (sticky, keyboard-integrated) instead
        // of the old inline TextField that pushed content below the fold.
        NavigationStack {
            ZStack(alignment: .bottomTrailing) {
                mainContent
                fabButton
            }
            .spendWiseScreenBackground()
            // PERSISTENT OBJECT → PUSH: an expense is a page in the ledger.
            .navigationDestination(item: $detailExpense) { expense in
                ExpenseDetailSheet(
                    expense: expense,
                    linkedRule: expense.recurringId.flatMap { id in
                        viewModel.recurringRules.first { $0.id == id }
                    },
                    budgetThread: budgetThread?(expense),
                    onEdit: { onEditExpense?(expense) },
                    onOpenSplit: expense.splitExpenseId != nil ? onOpenSplit : nil,
                    onOpenBills: expense.recurringId != nil ? onOpenBills : nil
                )
            }
            .spendWiseLargeNavigationTitle("Activity")
            #if os(iOS)
            .searchable(
                text: $searchText,
                placement: .navigationBarDrawer(displayMode: .always),
                prompt: Strings.Expenses.searchPlaceholder
            )
            #else
            .searchable(
                text: $searchText,
                placement: .automatic,
                prompt: Strings.Expenses.searchPlaceholder
            )
            #endif
            .onChange(of: searchText) { oldValue, newValue in
                // Funnel: one search_used per typing session (empty -> text).
                // Privacy contract: the QUERY itself is never sent.
                if oldValue.trimmingCharacters(in: .whitespaces).isEmpty,
                   !newValue.trimmingCharacters(in: .whitespaces).isEmpty {
                    AnalyticsTracker.shared.track(.searchUsed(scope: "activity"))
                }
                searchDebounceTask?.cancel()
                searchDebounceTask = Task {
                    try? await Task.sleep(nanoseconds: 250_000_000)
                    guard !Task.isCancelled else { return }
                    viewModel.searchQuery = newValue
                }
            }
            .onAppear { searchText = viewModel.searchQuery }
            .onAppear { seedExpenseMotionStateIfNeeded() }
            .onChange(of: filteredExpenseIDs) { _, ids in
                handleExpenseIDsChanged(ids)
            }
        }
        .tint(SpendWiseColors.accentBlue)
        .sheet(isPresented: $showFilterSheet) {
            advancedFilterSheet
                .presentationDetents([.medium])
                .presentationDragIndicator(.hidden)
        }
    }

    private var mainContent: some View {
        List {
            // The page reads as a DIARY: one centered month statement (the
            // hero), one quiet control row, then each day as a single card.
            // Inset-grouped styling merges a day's rows into one surface —
            // no per-row borders shouting over the content.
            Section {
                VStack(alignment: .leading, spacing: SpendWiseSpacing.md) {
                    // `searchField` removed — the system `.searchable()` modifier
                    // on the NavigationStack now owns this.
                    monthHero
                    typeAndFiltersRow
                    activeFilterChips
                }
            }
            .listRowBackground(Color.clear)
            .listRowSeparator(.hidden)
            .listRowInsets(EdgeInsets(top: SpendWiseSpacing.sm, leading: 0, bottom: 0, trailing: 0))

            if viewModel.isLoading && viewModel.expenses.isEmpty {
                Section {
                    loadingState
                }
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)
                .listRowInsets(EdgeInsets())
            } else {
                // ONE status line, highest priority wins — the old screen
                // could stack four banners between the controls and the
                // first transaction.
                if let status = primaryStatus {
                    Section {
                        ScreenStatusBanner(
                            status.message,
                            detail: status.detail,
                            style: status.style,
                            isLoading: status.isLoading
                        )
                    }
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
                    .listRowInsets(EdgeInsets())
                }
                expensesList
            }

            Section {
                Spacer(minLength: 100)
            }
            .listRowBackground(Color.clear)
            .listRowSeparator(.hidden)
        }
        .listStyle(.insetGrouped)
        .listSectionSpacing(SpendWiseSpacing.lg)
        .scrollContentBackground(.hidden)
        .scrollIndicators(.hidden)
        // Get the search keyboard out of the way on first scroll so row
        // buttons are immediately tappable.
        .scrollDismissesKeyboard(.immediately)
        .refreshable {
            HapticFeedback.light()
            await viewModel.load(userId: userId)
        }
    }

    // MARK: - Month Selector

    // MARK: - Month Hero
    //
    // The page's one statement: which month, and what it cost. Centered,
    // calm, with the chevrons at the edges and the month title opening the
    // jump-to-month grid. Replaces the old toolbar-like selector row plus a
    // separate summary line.
    private static let monthTitleFormatter: DateFormatter = {
        let f = DateFormatter(); f.dateFormat = "MMMM yyyy"; return f
    }()

    private var monthTitle: String {
        guard let date = MonthKeyNavigator.date(from: viewModel.month, calendar: Calendar.current) else {
            return viewModel.month
        }
        return Self.monthTitleFormatter.string(from: date)
    }

    private var monthHero: some View {
        let stats = filteredSummary
        let isIncomeFilter = viewModel.typeFilter == .income
        let hasFilters = viewModel.hasActiveFilters
        let primaryAmount = isIncomeFilter ? stats.income : stats.total
        let primaryCount = isIncomeFilter ? stats.incomeCount : stats.count
        let verb = isIncomeFilter ? "earned" : "spent"
        let countLabel = isIncomeFilter
            ? (primaryCount == 1 ? "entry" : "entries")
            : (primaryCount == 1 ? "expense" : "expenses")

        return VStack(spacing: 5) {
            MonthNavigator(
                monthKey: viewModel.month,
                isAtCurrentMonth: isCurrentMonth,
                onPrevious: {
                    viewModel.moveToPreviousMonth()
                    scheduleMonthLoad()
                },
                onNext: {
                    viewModel.moveToNextMonth()
                    scheduleMonthLoad()
                },
                onSelectMonth: { month in
                    selectMonth(month)
                }
            )

            Text(CurrencyFormatter.format(primaryAmount, currencyCode: currencyCode))
                .font(SpendWiseFont.heroAmountCompact)
                .foregroundStyle(isIncomeFilter ? SpendWiseColors.accentGreen : SpendWiseColors.textPrimary)
                .contentTransition(.numericText())
                .lineLimit(1)
                .minimumScaleFactor(0.6)

            HStack(spacing: 4) {
                Text("\(hasFilters ? "filtered" : verb) · \(primaryCount) \(countLabel)")
                    .foregroundStyle(SpendWiseColors.textTertiary)
                if !isIncomeFilter && stats.income > .zero {
                    Text("·")
                        .foregroundStyle(SpendWiseColors.textTertiary)
                    Text("+\(CurrencyFormatter.format(stats.income, currencyCode: currencyCode))")
                        .foregroundStyle(SpendWiseColors.accentGreen)
                }
            }
            .font(SpendWiseFont.caption)
            .lineLimit(1)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, SpendWiseSpacing.md)
        .animation(SpendWiseAnimation.spring, value: viewModel.typeFilter)
        // Motion grammar: month change = MORPH — the amount's digits slide
        // softly (numericText) instead of cutting.
        .animation(SpendWiseMotionGrammar.morph, value: viewModel.month)
        .accessibilityElement(children: .combine)
    }

    private var isCurrentMonth: Bool {
        viewModel.month == MonthKeyFormatter.monthKey(for: Date())
    }

    /// Jump straight to a month key. The view model only exposes single-step
    /// moves; walk to the target (bounded — 20 years of months), load once.
    private func selectMonth(_ month: String) {
        var steps = 0
        while viewModel.month != month, steps < 240 {
            if month < viewModel.month {
                viewModel.moveToPreviousMonth()
            } else {
                viewModel.moveToNextMonth()
            }
            steps += 1
        }
        scheduleMonthLoad()
    }

    private func scheduleMonthLoad() {
        monthLoadTask?.cancel()
        monthLoadTask = Task {
            await viewModel.load(userId: userId)
        }
    }

    // Inline search field removed — replaced by the system `.searchable()`
    // modifier attached to the NavigationStack in `body`.

    // MARK: - Type Switch + Filters Button

    private var typeAndFiltersRow: some View {
        HStack(spacing: SpendWiseSpacing.sm) {
            typeSwitch
            filtersButton
        }
    }

    private var typeSwitch: some View {
        SegmentedControl(
            selection: expenseTypeSelection,
            segments: ExpensesTypeFilter.allCases.map { .init(id: $0, label: $0.rawValue) }
        )
    }

    private var expenseTypeSelection: Binding<ExpensesTypeFilter> {
        Binding(
            get: { viewModel.typeFilter },
            set: { viewModel.typeFilter = $0 }
        )
    }

    private var filtersButton: some View {
        let count = viewModel.advancedFilter.activeCount

        return Button {
            HapticFeedback.selection()
            showFilterSheet = true
        } label: {
            HStack(spacing: 4) {
                Image(systemName: "line.3.horizontal.decrease")
                    .font(SpendWiseFont.scaled(size: 13, weight: .semibold))
                if count > 0 {
                    Text("\(count)")
                        .font(SpendWiseFont.scaled(size: 11, weight: .bold, design: .rounded))
                        .foregroundStyle(.white)
                        .frame(width: 18, height: 18)
                        .background(SpendWiseColors.accentBlue)
                        .clipShape(Circle())
                }
            }
            .foregroundStyle(count > 0 ? SpendWiseColors.accentBlue : SpendWiseColors.textSecondary)
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(SpendWiseColors.surface)
            .clipShape(RoundedRectangle(cornerRadius: SpendWiseRadius.md, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: SpendWiseRadius.md, style: .continuous)
                    .strokeBorder(count > 0 ? SpendWiseColors.accentBlue.opacity(0.4) : SpendWiseColors.surfaceBorder, lineWidth: count > 0 ? 1.5 : 0.5)
            )
        }
        .buttonStyle(.spendWiseTappable)
        .accessibilityLabel(count > 0 ? "Filters, \(count) active" : "Filters")
        .accessibilityHint("Opens advanced filter options")
    }

    // MARK: - Active Filter Chips

    @ViewBuilder
    private var activeFilterChips: some View {
        let labels = viewModel.advancedFilter.activeLabels
        let showSearch = !searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        if !labels.isEmpty || showSearch {
            HStack(spacing: SpendWiseSpacing.sm) {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        if showSearch {
                            chipView(label: "\"\(searchText)\"", icon: "magnifyingglass") {
                                searchText = ""
                                viewModel.searchQuery = ""
                            }
                        }
                        ForEach(labels, id: \.id) { item in
                            chipView(label: item.label, icon: chipIcon(for: item.id)) {
                                viewModel.removeAdvancedFilter(id: item.id)
                            }
                        }
                    }
                }

                Button {
                    HapticFeedback.light()
                    searchText = ""
                    viewModel.searchQuery = ""
                    viewModel.clearAdvancedFilters()
                } label: {
                    Text("Clear all")
                        .font(SpendWiseFont.scaled(size: 11, weight: .semibold))
                        .foregroundStyle(SpendWiseColors.accentBlue)
                }
                .buttonStyle(.spendWiseTappable)
            }
        }
    }

    private func chipIcon(for id: String) -> String {
        switch id {
        case "category": return "tag"
        case "recurring": return "repeat"
        case "min": return "arrow.up"
        case "max": return "arrow.down"
        default: return "line.3.horizontal.decrease"
        }
    }

    private func chipView(label: String, icon: String, onRemove: @escaping () -> Void) -> some View {
        HStack(spacing: 4) {
            Image(systemName: icon)
                .font(SpendWiseFont.scaled(size: 10, weight: .semibold))
            Text(label)
                .font(SpendWiseFont.scaled(size: 11, weight: .medium))
            Button {
                HapticFeedback.light()
                onRemove()
            } label: {
                Image(systemName: "xmark")
                    .font(SpendWiseFont.scaled(size: 8, weight: .bold))
                    .foregroundStyle(SpendWiseColors.textTertiary)
            }
            .buttonStyle(.spendWiseTappable)
        }
        .foregroundStyle(SpendWiseColors.textPrimary)
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(SpendWiseColors.blueSelectedSurface)
        .clipShape(Capsule())
        .overlay(Capsule().strokeBorder(SpendWiseColors.accentBlue.opacity(0.2), lineWidth: 0.5))
    }

    // MARK: - Summary Hero
    //
    // A single SummaryBand shared with Dashboard / Bills / Heatmap so every
    // screen establishes its hero the same way. Primary metric switches
    // between spending and income based on the type filter; secondary slots
    // show count + the opposite side (income-when-viewing-expenses, etc.).

    /// The single most important status right now, or nil when calm.
    /// Priority: error > cross-month search note > background refresh.
    /// Offline/sync state is NOT narrated here — the shared SyncStatusStrip
    /// at the app root is the one voice for that, in every tab.
    private var primaryStatus: (message: String, detail: String?, style: ScreenStatusStyle, isLoading: Bool)? {
        if let error = viewModel.errorMessage {
            return (error, nil, .warning, false)
        }
        if let crossMonth = crossMonthStatus {
            return (crossMonth.message, nil, .info, crossMonth.isLoading)
        }
        if viewModel.isLoading {
            return ("Refreshing Activity", nil, .info, true)
        }
        return nil
    }

    private struct FilteredStats {
        let total: Decimal
        let count: Int
        let income: Decimal
        let incomeCount: Int
    }

    private var filteredSummary: FilteredStats {
        let items = viewModel.filteredExpenses
        var total: Decimal = .zero
        var count = 0
        var income: Decimal = .zero
        var incomeCount = 0
        for item in items {
            if item.type == .income {
                income += item.amount
                incomeCount += 1
            } else {
                total += item.amount
                count += 1
            }
        }
        return FilteredStats(total: total, count: count, income: income, incomeCount: incomeCount)
    }

    // MARK: - Advanced Filter Sheet

    private var advancedFilterSheet: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: SpendWiseLayout.sectionGap) {
                    // Category picker
                    categorySection

                    // Recurring toggle
                    recurringSection

                    // Amount range
                    amountRangeSection
                }
                .padding(SpendWiseSpacing.xl)
            }
            .spendWiseScreenBackground()
            .navigationTitle("Filters")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Reset") {
                        HapticFeedback.light()
                        viewModel.clearAdvancedFilters()
                    }
                    .foregroundStyle(viewModel.advancedFilter.isActive ? SpendWiseColors.accentBlue : SpendWiseColors.textTertiary)
                    .disabled(!viewModel.advancedFilter.isActive)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") {
                        showFilterSheet = false
                    }
                    .foregroundStyle(SpendWiseColors.accentBlue)
                }
            }
            #if os(iOS)
            .toolbarBackground(.visible, for: .navigationBar)
            .toolbarBackground(SpendWiseColors.background, for: .navigationBar)
            #endif
        }
    }

    private var categorySection: some View {
        VStack(alignment: .leading, spacing: SpendWiseSpacing.md) {
            Text("CATEGORY")
                .font(SpendWiseFont.label)
                .foregroundStyle(SpendWiseColors.textSecondary)
                .tracking(1)

            let categories = uniqueCategories
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: SpendWiseSpacing.sm), count: 3), spacing: SpendWiseSpacing.sm) {
                sheetCategoryPill("Any", isActive: viewModel.advancedFilter.category == nil) {
                    viewModel.advancedFilter.category = nil
                }
                ForEach(categories, id: \.self) { category in
                    let info = CategoryIcon.info(for: category)
                    sheetCategoryPill(info.label, icon: info.symbol, color: info.color, isActive: viewModel.advancedFilter.category == category) {
                        viewModel.advancedFilter.category = category
                    }
                }
            }
        }
    }

    private func sheetCategoryPill(_ title: String, icon: String? = nil, color: Color = SpendWiseColors.accentBlue, isActive: Bool, action: @escaping () -> Void) -> some View {
        Button {
            HapticFeedback.selection()
            action()
        } label: {
            HStack(spacing: 5) {
                if let icon {
                    Image(systemName: icon)
                        .font(SpendWiseFont.scaled(size: 11, weight: .semibold))
                        .foregroundStyle(isActive ? color : SpendWiseColors.textTertiary)
                }
                Text(title)
                    .font(SpendWiseFont.caption)
                    .lineLimit(1)
            }
            .foregroundStyle(isActive ? .white : SpendWiseColors.textSecondary)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 10)
            .background(isActive ? color.opacity(0.2) : SpendWiseColors.surface)
            .clipShape(RoundedRectangle(cornerRadius: SpendWiseRadius.sm, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: SpendWiseRadius.sm, style: .continuous)
                    .strokeBorder(isActive ? color.opacity(0.4) : SpendWiseColors.surfaceBorder, lineWidth: isActive ? 1.5 : 0.5)
            )
        }
        .buttonStyle(.spendWiseTappable)
    }

    private var recurringSection: some View {
        VStack(alignment: .leading, spacing: SpendWiseSpacing.md) {
            Text("TYPE")
                .font(SpendWiseFont.label)
                .foregroundStyle(SpendWiseColors.textSecondary)
                .tracking(1)

            Button {
                HapticFeedback.selection()
                viewModel.advancedFilter.recurringOnly.toggle()
            } label: {
                HStack(spacing: SpendWiseSpacing.md) {
                    Image(systemName: "repeat")
                        .font(SpendWiseFont.scaled(size: 14, weight: .semibold))
                        .foregroundStyle(viewModel.advancedFilter.recurringOnly ? SpendWiseColors.accentCyan : SpendWiseColors.textTertiary)

                    Text("Recurring only")
                        .font(SpendWiseFont.callout)
                        .foregroundStyle(SpendWiseColors.textPrimary)

                    Spacer()

                    Image(systemName: viewModel.advancedFilter.recurringOnly ? "checkmark.circle.fill" : "circle")
                        .font(SpendWiseFont.scaled(size: 20))
                        .foregroundStyle(viewModel.advancedFilter.recurringOnly ? SpendWiseColors.accentCyan : SpendWiseColors.textTertiary)
                }
                .padding(.horizontal, SpendWiseSpacing.lg)
                .padding(.vertical, SpendWiseSpacing.md)
                .background(SpendWiseColors.surface)
                .clipShape(RoundedRectangle(cornerRadius: SpendWiseRadius.md, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: SpendWiseRadius.md, style: .continuous)
                        .strokeBorder(viewModel.advancedFilter.recurringOnly ? SpendWiseColors.accentCyan.opacity(0.4) : SpendWiseColors.surfaceBorder, lineWidth: viewModel.advancedFilter.recurringOnly ? 1.5 : 0.5)
                )
            }
            .buttonStyle(.spendWiseTappable)
        }
    }

    private var amountRangeSection: some View {
        VStack(alignment: .leading, spacing: SpendWiseSpacing.md) {
            Text("AMOUNT RANGE")
                .font(SpendWiseFont.label)
                .foregroundStyle(SpendWiseColors.textSecondary)
                .tracking(1)

            HStack(spacing: SpendWiseSpacing.sm) {
                sheetAmountField(
                    title: "Min",
                    text: Binding(
                        get: { viewModel.advancedFilter.minimumAmountText },
                        set: { viewModel.advancedFilter.minimumAmountText = $0 }
                    )
                )
                sheetAmountField(
                    title: "Max",
                    text: Binding(
                        get: { viewModel.advancedFilter.maximumAmountText },
                        set: { viewModel.advancedFilter.maximumAmountText = $0 }
                    )
                )
            }
        }
    }

    private func sheetAmountField(title: String, text: Binding<String>) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(SpendWiseFont.label)
                .foregroundStyle(SpendWiseColors.textTertiary)
                .tracking(0.8)

            TextField("0", text: text)
                .font(SpendWiseFont.callout)
                .foregroundStyle(SpendWiseColors.textPrimary)
                #if os(iOS)
                .keyboardType(.decimalPad)
                #endif
                .tint(SpendWiseColors.accentBlue)
        }
        .padding(.horizontal, SpendWiseSpacing.md)
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(SpendWiseColors.surface)
        .clipShape(RoundedRectangle(cornerRadius: SpendWiseRadius.md, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: SpendWiseRadius.md, style: .continuous)
                .strokeBorder(SpendWiseColors.surfaceBorder, lineWidth: 1)
        )
    }

    private var uniqueCategories: [String] {
        var seen = Set<String>()
        return viewModel.expenses.compactMap { expense in
            let key = CategoryResolver.key(for: expense)
            if seen.contains(key) { return nil }
            seen.insert(key)
            return key
        }
    }

    // MARK: - Loading State

    private var loadingState: some View {
        VStack(alignment: .leading, spacing: SpendWiseSpacing.lg) {
            // Summary card skeleton
            SkeletonView.Card(height: 56, cornerRadius: SpendWiseRadius.md)

            // Date group header skeleton
            HStack {
                SkeletonView.Bar(width: 80, height: 12)
                Spacer()
                SkeletonView.Bar(width: 50, height: 12)
            }
            .padding(.top, SpendWiseSpacing.sm)

            // Expense rows skeleton (mimics grouped-by-day layout)
            ForEach(0..<3, id: \.self) { _ in
                SkeletonView.ExpenseRow()
            }

            // Second date group
            HStack {
                SkeletonView.Bar(width: 90, height: 12)
                Spacer()
                SkeletonView.Bar(width: 50, height: 12)
            }
            .padding(.top, SpendWiseSpacing.sm)

            ForEach(3..<5, id: \.self) { _ in
                SkeletonView.ExpenseRow()
            }
        }
        .padding(.top, SpendWiseSpacing.sm)
    }

    // MARK: - Error Banner

    // MARK: - Cross-Month Search Status

    /// Status line shown when a search reaches beyond the displayed month: a
    /// spinner while extra months load, then a note that results span months.
    private var crossMonthStatus: (message: String, isLoading: Bool)? {
        if viewModel.isSearchingOtherMonths {
            return ("Searching other months…", true)
        }
        if viewModel.searchSpansOtherMonths && viewModel.otherMonthsInResults > 0 {
            let count = viewModel.otherMonthsInResults
            let noun = count == 1 ? "month" : "months"
            return ("Including \(count) other \(noun) in results", false)
        }
        return nil
    }

    // MARK: - Expenses List

    @ViewBuilder
    private var expensesList: some View {
        if viewModel.filteredExpenses.isEmpty {
            Section {
                emptyState
            }
            .listRowBackground(Color.clear)
            .listRowSeparator(.hidden)
            .listRowInsets(EdgeInsets(top: 0, leading: SpendWiseSpacing.xl, bottom: 0, trailing: SpendWiseSpacing.xl))
        } else {
            ForEach(groupedExpenses, id: \.key) { group in
                Section {
                    ForEach(group.expenses) { expense in
                        Button {
                            HapticFeedback.light()
                            detailExpense = expense
                        } label: {
                            expenseRow(expense, isLanding: landingExpenseID == expense.id)
                        }
                        .buttonStyle(.spendWiseTappable)
                        .accessibilityHint("Shows this entry's details and connections.")
                        // Motion grammar: expense added = DROP into the timeline.
                        .transition(SpendWiseMotionGrammar.drop)
                        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                            Button {
                                HapticFeedback.light()
                                onEditExpense?(expense)
                            } label: {
                                Label("Edit", systemImage: "square.and.pencil")
                            }
                            .tint(SpendWiseColors.accentBlue)

                            // The bridge: send a personal expense into Split.
                            if let onSplitExpense, expense.type == .expense, !expense.isSplitLinked {
                                Button {
                                    HapticFeedback.light()
                                    onSplitExpense(expense)
                                } label: {
                                    Label("Split", systemImage: "person.2")
                                }
                                .tint(SpendWiseColors.accentCyan)
                            }

                            Button(role: .destructive) {
                                performDelete(expense)
                            } label: {
                                Label("Delete", systemImage: "trash")
                            }
                        }
                        .contextMenu {
                            Button {
                                HapticFeedback.light()
                                onEditExpense?(expense)
                            } label: {
                                Label("Edit", systemImage: "square.and.pencil")
                            }
                            if let onSplitExpense, expense.type == .expense, !expense.isSplitLinked {
                                Button {
                                    HapticFeedback.light()
                                    onSplitExpense(expense)
                                } label: {
                                    Label("Split with Friends", systemImage: "person.2")
                                }
                            }
                            if let onViewMerchant {
                                Button {
                                    HapticFeedback.light()
                                    onViewMerchant(expense.cleanedMerchantName)
                                } label: {
                                    Label("View Merchant", systemImage: "storefront")
                                }
                            }
                            Button(role: .destructive) {
                                performDelete(expense)
                            } label: {
                                Label("Delete", systemImage: "trash")
                            }
                        }
                        // Rows live INSIDE the day's card: solid surface,
                        // hairline separators, a soft blue wash while a new
                        // entry lands. The inset-grouped list rounds each
                        // day as one unit.
                        .listRowBackground(
                            landingExpenseID == expense.id
                                ? AnyView(SpendWiseColors.accentBlue.opacity(0.10).background(SpendWiseColors.surface))
                                : AnyView(SpendWiseColors.surface)
                        )
                        .listRowSeparatorTint(SpendWiseColors.separator)
                    }
                } header: {
                    dateHeader(group)
                }
            }
            .animation(SpendWiseAnimation.spring, value: filteredExpenseIDs)
        }
    }

    /// Modern delete: no interrogation dialog — the row leaves immediately
    /// and the toast holds the door open. Undo restores the SAME document
    /// (links and all) via `restoreExpense`.
    private func performDelete(_ expense: Expense) {
        HapticFeedback.medium()
        Task {
            let success = await viewModel.deleteExpense(userId: userId, expenseId: expense.id)
            guard success else {
                HapticFeedback.error()
                toastManager?.show(Strings.Expenses.failedToDelete, style: .error)
                return
            }
            toastManager?.show(
                "Deleted \(expense.cleanedMerchantName) · \(CurrencyFormatter.format(expense.amount, currencyCode: expense.currency))",
                style: .info,
                action: ToastAction(title: "Undo") {
                    Task {
                        let restored = await viewModel.restoreExpense(userId: userId, expense: expense)
                        if restored {
                            HapticFeedback.success()
                        } else {
                            toastManager?.show("Couldn't restore — pull to refresh and try again.", style: .error)
                        }
                    }
                }
            )
        }
    }

    private var filteredExpenseIDs: [String] {
        viewModel.filteredExpenses.map(\.id)
    }

    private func seedExpenseMotionStateIfNeeded() {
        guard !hasSeededExpenseMotion, !filteredExpenseIDs.isEmpty else { return }
        expenseMotionMonth = viewModel.month
        knownExpenseIDs = Set(filteredExpenseIDs)
        hasSeededExpenseMotion = true
    }

    private func handleExpenseIDsChanged(_ ids: [String]) {
        if expenseMotionMonth != viewModel.month {
            expenseMotionMonth = viewModel.month
            knownExpenseIDs = Set(ids)
            landingExpenseID = nil
            hasSeededExpenseMotion = true
            return
        }

        guard !ids.isEmpty else {
            landingExpenseID = nil
            return
        }

        guard hasSeededExpenseMotion else {
            expenseMotionMonth = viewModel.month
            knownExpenseIDs = Set(ids)
            hasSeededExpenseMotion = true
            return
        }

        let incoming = ids.filter { !knownExpenseIDs.contains($0) }
        knownExpenseIDs = Set(ids)
        guard let newest = incoming.first else { return }

        withAnimation(SpendWiseAnimation.spring) {
            landingExpenseID = newest
        }

        Task {
            try? await Task.sleep(nanoseconds: 1_100_000_000)
            await MainActor.run {
                guard landingExpenseID == newest else { return }
                withAnimation(SpendWiseAnimation.standard) {
                    landingExpenseID = nil
                }
            }
        }
    }

    private struct ExpenseGroup {
        let key: String
        let expenses: [Expense]
    }

    private static let groupDateFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "EEEE, MMM d"
        return f
    }()

    // Used for dates outside the current year — cross-month search can surface
    // entries from prior years, where a year-less header would be ambiguous.
    private static let groupDateWithYearFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "EEEE, MMM d, yyyy"
        return f
    }()

    private var groupedExpenses: [ExpenseGroup] {
        let calendar = Calendar.current
        let currentYear = calendar.component(.year, from: Date())
        var groups: [String: [Expense]] = [:]
        var order: [String] = []

        for expense in viewModel.filteredExpenses {
            let key: String
            if calendar.isDateInToday(expense.date) {
                key = "Today"
            } else if calendar.isDateInYesterday(expense.date) {
                key = "Yesterday"
            } else if calendar.component(.year, from: expense.date) == currentYear {
                key = Self.groupDateFormatter.string(from: expense.date)
            } else {
                key = Self.groupDateWithYearFormatter.string(from: expense.date)
            }
            if groups[key] == nil { order.append(key) }
            groups[key, default: []].append(expense)
        }

        return order.map { ExpenseGroup(key: $0, expenses: groups[$0] ?? []) }
    }

    // Takes the already-built group so the header doesn't re-run the whole
    // grouping pass per section (previously: full sort/group × section count
    // on every render).
    /// The diary's date line: "TODAY" leading, the day's net trailing —
    /// negative days (more income than spend) show as a green "+".
    private func dateHeader(_ group: ExpenseGroup) -> some View {
        let dayTotal = group.expenses.reduce(Decimal.zero) { sum, e in
            e.type == .income ? sum - e.amount : sum + e.amount
        }
        let isNetPositiveDay = dayTotal < 0

        return HStack(alignment: .firstTextBaseline) {
            Text(group.key.uppercased())
                .font(SpendWiseFont.label)
                .tracking(0.8)
                .foregroundStyle(SpendWiseColors.textSecondary)
            Spacer()
            Text(isNetPositiveDay
                 ? "+\(CurrencyFormatter.format(-dayTotal, currencyCode: currencyCode))"
                 : CurrencyFormatter.format(dayTotal, currencyCode: currencyCode))
                .font(SpendWiseFont.label.monospacedDigit().weight(.semibold))
                .foregroundStyle(isNetPositiveDay ? SpendWiseColors.accentGreen : SpendWiseColors.textTertiary)
        }
        .textCase(nil)
        .accessibilityElement(children: .combine)
    }

    private func expenseRow(_ expense: Expense, isLanding: Bool = false) -> some View {
        let catKey = CategoryResolver.key(for: expense)
        let isIncome = expense.type == .income
        let info = CategoryIcon.info(for: catKey)

        return HStack(spacing: SpendWiseSpacing.md) {
            // Leading: brand logo when known, category icon otherwise
            ZStack(alignment: .bottomTrailing) {
                MerchantLogoView(merchant: expense.cleanedMerchantName, category: catKey, size: 42)
                if isIncome {
                    Image(systemName: "arrow.down.circle.fill")
                        .font(SpendWiseFont.scaled(size: 14, weight: .bold))
                        .foregroundStyle(SpendWiseColors.accentGreen)
                        .background(Circle().fill(SpendWiseColors.background).frame(width: 16, height: 16))
                        .offset(x: 3, y: 3)
                }
            }

            VStack(alignment: .leading, spacing: 3) {
                // Merchant name — primary emphasis
                Text(expense.cleanedMerchantName)
                    .font(SpendWiseFont.callout)
                    .foregroundStyle(SpendWiseColors.textPrimary)
                    .lineLimit(1)

                // Metadata line: category + badges
                HStack(spacing: 6) {
                    Text(info.label)
                        .font(SpendWiseFont.caption)
                        .foregroundStyle(SpendWiseColors.textTertiary)

                    if expense.isRecurring {
                        HStack(spacing: 2) {
                            Image(systemName: "repeat")
                                .font(SpendWiseFont.scaled(size: 8, weight: .bold))
                            Text("Recurring")
                                .font(SpendWiseFont.scaled(size: 9, weight: .semibold))
                        }
                        .foregroundStyle(SpendWiseColors.accentCyan)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 2)
                        .background(SpendWiseColors.accentCyan.opacity(0.1))
                        .clipShape(Capsule())
                    }

                    if expense.isSplitLinked {
                        HStack(spacing: 2) {
                            Image(systemName: "person.2.fill")
                                .font(SpendWiseFont.scaled(size: 8, weight: .bold))
                            Text("Split")
                                .font(SpendWiseFont.scaled(size: 9, weight: .semibold))
                        }
                        .foregroundStyle(SpendWiseColors.accentBlue)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 2)
                        .background(SpendWiseColors.blueSelectedSurface)
                        .clipShape(Capsule())
                    }
                }
            }

            Spacer(minLength: 0)

            // Amount — secondary emphasis, right-aligned. Split-linked rows
            // lead with YOUR share (what it cost you); the fronted total
            // becomes the caption.
            VStack(alignment: .trailing, spacing: 2) {
                AmountText(
                    amount: expense.budgetAmount,
                    type: expense.type,
                    currencyCode: expense.currency,
                    font: .system(size: 16, weight: .bold, design: .rounded),
                    showSign: isIncome
                )
                if expense.isSplitLinked, expense.budgetAmount != expense.amount {
                    Text("of \(CurrencyFormatter.format(expense.amount, currencyCode: expense.currency))")
                        .font(SpendWiseFont.scaled(size: 10, weight: .medium))
                        .foregroundStyle(SpendWiseColors.textTertiary)
                } else if expense.currency != currencyCode, let rate = expense.exchangeRate, rate != 1 {
                    Text(expense.currency)
                        .font(SpendWiseFont.scaled(size: 10, weight: .medium))
                        .foregroundStyle(SpendWiseColors.textTertiary)
                }
            }
        }
        // No per-row card chrome anymore — the DAY is the card (inset-grouped
        // list provides fill, corners, separators). Forty bordered tiles per
        // screen was the "functional, not beautiful" feeling. Income keeps a
        // leading green accent bar as its identity instead of a tinted card.
        .padding(.vertical, 6)
        .overlay(alignment: .leading) {
            if isIncome {
                RoundedRectangle(cornerRadius: 1.5)
                    .fill(SpendWiseColors.accentGreen.opacity(0.8))
                    .frame(width: 3)
                    .padding(.vertical, 8)
                    .offset(x: -SpendWiseSpacing.lg + 5)
            }
        }
        .animation(SpendWiseAnimation.spring, value: isLanding)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(expense.cleanedMerchantName), \(info.label), \(CurrencyFormatter.format(expense.amount, currencyCode: expense.currency))\(isIncome ? " income" : "")\(expense.isRecurring ? ", recurring" : "")")
    }

    // MARK: - Empty State

    @ViewBuilder
    private var emptyState: some View {
        if viewModel.isSearchingOtherMonths {
            // Still fetching the months the date range needs — avoid flashing a
            // misleading "no matches" before the cross-month results arrive.
            VStack(spacing: SpendWiseSpacing.md) {
                ProgressView()
                    .controlSize(.large)
                    .tint(SpendWiseColors.accentBlue)
                Text("Searching other months…")
                    .font(SpendWiseFont.callout)
                    .foregroundStyle(SpendWiseColors.textTertiary)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 60)
        } else {
            noMatchesState
        }
    }

    @ViewBuilder
    private var noMatchesState: some View {
        if viewModel.hasActiveFilters {
            EmptyStateView(
                icon: "magnifyingglass",
                title: "No matches found",
                message: "Try a broader search or clear the filters.",
                action: .init(title: "Clear Filters", icon: "xmark.circle") {
                    searchText = ""
                    viewModel.searchQuery = ""
                    viewModel.clearAdvancedFilters()
                }
            )
        } else {
            EmptyStateView(
                icon: "sparkles",
                title: "Your diary starts here",
                message: "Log the first thing you spent today — one line is enough.",
                action: .init(title: "Add Entry", icon: "plus") {
                    onAddExpense?()
                }
            )
        }
    }

    // MARK: - FAB

    private var fabButton: some View {
        IconButton("plus", size: .large, tint: .accent) {
            HapticFeedback.medium()
            onAddExpense?()
        }
        .accessibilityLabel("Add expense")
        .padding(.trailing, SpendWiseSpacing.xl)
        .padding(.bottom, SpendWiseSpacing.xxl)
    }
}
#endif
