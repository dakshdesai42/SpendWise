#if canImport(SwiftUI)
import SwiftUI

public struct NativeExpensesView: View {
    @Bindable private var viewModel: ExpensesFeatureViewModel
    private let userId: String
    private let currencyCode: String
    private let onAddExpense: (() -> Void)?
    private let onEditExpense: ((Expense) -> Void)?
    private let toastManager: ToastManager?

    @State private var expenseToDelete: Expense?
    @State private var showDeleteConfirm = false
    @State private var showFilterSheet = false
    @State private var searchText: String = ""
    @State private var searchDebounceTask: Task<Void, Never>?
    @State private var monthLoadTask: Task<Void, Never>?

    public init(
        viewModel: ExpensesFeatureViewModel,
        userId: String = "",
        currencyCode: String = "USD",
        onAddExpense: (() -> Void)? = nil,
        onEditExpense: ((Expense) -> Void)? = nil,
        toastManager: ToastManager? = nil
    ) {
        self.viewModel = viewModel
        self.userId = userId
        self.currencyCode = currencyCode
        self.onAddExpense = onAddExpense
        self.onEditExpense = onEditExpense
        self.toastManager = toastManager
    }

    public var body: some View {
        ZStack(alignment: .bottomTrailing) {
            mainContent
            fabButton
        }
        .background(SpendWiseColors.background.ignoresSafeArea())
        .sheet(isPresented: $showFilterSheet) {
            advancedFilterSheet
                .presentationDetents([.medium])
                .presentationDragIndicator(.visible)
        }
        .confirmationDialog(
            "Delete Expense",
            isPresented: $showDeleteConfirm,
            titleVisibility: .visible
        ) {
            Button("Delete", role: .destructive) {
                guard let expense = expenseToDelete else { return }
                Task {
                    HapticFeedback.medium()
                    let success = await viewModel.deleteExpense(userId: userId, expenseId: expense.id)
                    if success {
                        HapticFeedback.success()
                        toastManager?.show("Expense deleted", style: .success)
                    } else {
                        HapticFeedback.error()
                        toastManager?.show("Failed to delete", style: .error)
                    }
                }
            }
            Button("Cancel", role: .cancel) {
                expenseToDelete = nil
            }
        } message: {
            if let expense = expenseToDelete {
                Text("Delete \"\(expense.cleanedMerchantName)\" for \(CurrencyFormatter.format(expense.amount, currencyCode: expense.currency))?")
            }
        }
    }

    private var mainContent: some View {
        List {
            // Row 1: Month selector
            // Row 2: Search bar
            // Row 3: Type switch + Filters button
            // Row 4 (conditional): Active filter chips
            // Row 5 (conditional): Compact summary
            Section {
                VStack(alignment: .leading, spacing: SpendWiseSpacing.md) {
                    monthSelector
                    searchField
                    typeAndFiltersRow
                    activeFilterChips
                    compactSummary
                }
            }
            .listRowBackground(Color.clear)
            .listRowSeparator(.hidden)
            .listRowInsets(EdgeInsets(top: SpendWiseSpacing.sm, leading: SpendWiseSpacing.xl, bottom: 0, trailing: SpendWiseSpacing.xl))

            if viewModel.isLoading {
                Section {
                    loadingState
                }
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)
                .listRowInsets(EdgeInsets(top: 0, leading: SpendWiseSpacing.xl, bottom: 0, trailing: SpendWiseSpacing.xl))
            } else {
                if let error = viewModel.errorMessage {
                    Section {
                        errorBanner(error)
                    }
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
                    .listRowInsets(EdgeInsets(top: 0, leading: SpendWiseSpacing.xl, bottom: 0, trailing: SpendWiseSpacing.xl))
                }
                if let syncMessage = viewModel.syncMessage {
                    Section {
                        syncBanner(syncMessage, pendingCount: viewModel.pendingOfflineMutations)
                    }
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
                    .listRowInsets(EdgeInsets(top: 0, leading: SpendWiseSpacing.xl, bottom: 0, trailing: SpendWiseSpacing.xl))
                }
                expensesList
            }

            Section {
                Spacer(minLength: 100)
            }
            .listRowBackground(Color.clear)
            .listRowSeparator(.hidden)
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .scrollIndicators(.hidden)
        .refreshable {
            HapticFeedback.light()
            await viewModel.load(userId: userId)
        }
    }

    // MARK: - Month Selector

    private var monthSelector: some View {
        HStack {
            Button {
                HapticFeedback.selection()
                viewModel.moveToPreviousMonth()
                scheduleMonthLoad()
            } label: {
                Image(systemName: "chevron.left")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(SpendWiseColors.textSecondary)
                    .frame(width: 36, height: 36)
                    .glassEffect(.regular.interactive(), in: .circle)
            }
            .buttonStyle(.plain)

            Spacer()

            Text(formattedMonth)
                .font(SpendWiseFont.title2)
                .foregroundStyle(SpendWiseColors.textPrimary)
                .contentTransition(.numericText())
                .animation(.spring(response: 0.3), value: viewModel.month)

            Spacer()

            Button {
                HapticFeedback.selection()
                viewModel.moveToNextMonth()
                scheduleMonthLoad()
            } label: {
                Image(systemName: "chevron.right")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(isCurrentMonth ? SpendWiseColors.textTertiary : SpendWiseColors.textSecondary)
                    .frame(width: 36, height: 36)
                    .glassEffect(.regular.interactive(), in: .circle)
            }
            .buttonStyle(.plain)
            .disabled(isCurrentMonth)
        }
    }

    private var formattedMonth: String {
        guard let date = MonthKeyNavigator.date(from: viewModel.month) else { return viewModel.month }
        let formatter = DateFormatter()
        formatter.dateFormat = "MMMM yyyy"
        return formatter.string(from: date)
    }

    private var isCurrentMonth: Bool {
        viewModel.month == MonthKeyFormatter.monthKey(for: Date())
    }

    private func scheduleMonthLoad() {
        monthLoadTask?.cancel()
        monthLoadTask = Task {
            await viewModel.load(userId: userId)
        }
    }

    // MARK: - Search Field

    private var searchField: some View {
        HStack(spacing: SpendWiseSpacing.sm) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(SpendWiseColors.textTertiary)

            TextField(
                "Search merchants, notes, or dates",
                text: $searchText
            )
            .font(SpendWiseFont.callout)
            .foregroundStyle(SpendWiseColors.textPrimary)
            #if os(iOS)
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
            #endif
            .tint(SpendWiseColors.accentBlue)
            .onChange(of: searchText) { _, newValue in
                searchDebounceTask?.cancel()
                searchDebounceTask = Task {
                    try? await Task.sleep(nanoseconds: 250_000_000) // 250ms
                    guard !Task.isCancelled else { return }
                    viewModel.searchQuery = newValue
                }
            }
            .onAppear { searchText = viewModel.searchQuery }

            if !searchText.isEmpty {
                Button {
                    HapticFeedback.selection()
                    searchText = ""
                    viewModel.searchQuery = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 14))
                        .foregroundStyle(SpendWiseColors.textTertiary)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, SpendWiseSpacing.md)
        .padding(.vertical, 12)
        .background(SpendWiseColors.surface)
        .clipShape(RoundedRectangle(cornerRadius: SpendWiseRadius.md, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: SpendWiseRadius.md, style: .continuous)
                .strokeBorder(SpendWiseColors.surfaceBorder, lineWidth: 1)
        )
    }

    // MARK: - Type Switch + Filters Button

    private var typeAndFiltersRow: some View {
        HStack(spacing: SpendWiseSpacing.sm) {
            typeSwitch
            filtersButton
        }
    }

    private var typeSwitch: some View {
        HStack(spacing: 0) {
            ForEach(ExpensesTypeFilter.allCases, id: \.self) { type in
                Button {
                    HapticFeedback.selection()
                    viewModel.typeFilter = type
                } label: {
                    Text(type.rawValue)
                        .font(SpendWiseFont.caption)
                        .foregroundStyle(viewModel.typeFilter == type ? .white : SpendWiseColors.textSecondary)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 8)
                        .background(
                            viewModel.typeFilter == type
                                ? SpendWiseColors.accentBlue.opacity(0.25)
                                : Color.clear
                        )
                        .clipShape(RoundedRectangle(cornerRadius: SpendWiseRadius.sm, style: .continuous))
                }
                .buttonStyle(.plain)
            }
        }
        .padding(3)
        .background(SpendWiseColors.surface)
        .clipShape(RoundedRectangle(cornerRadius: SpendWiseRadius.md, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: SpendWiseRadius.md, style: .continuous)
                .strokeBorder(SpendWiseColors.surfaceBorder, lineWidth: 0.5)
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
                    .font(.system(size: 13, weight: .semibold))
                if count > 0 {
                    Text("\(count)")
                        .font(.system(size: 11, weight: .bold, design: .rounded))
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
        .buttonStyle(.plain)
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
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(SpendWiseColors.accentBlue)
                }
                .buttonStyle(.plain)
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
                .font(.system(size: 10, weight: .semibold))
            Text(label)
                .font(.system(size: 11, weight: .medium))
            Button {
                HapticFeedback.light()
                onRemove()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 8, weight: .bold))
                    .foregroundStyle(SpendWiseColors.textTertiary)
            }
            .buttonStyle(.plain)
        }
        .foregroundStyle(SpendWiseColors.textPrimary)
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(SpendWiseColors.accentBlue.opacity(0.1))
        .clipShape(Capsule())
        .overlay(Capsule().strokeBorder(SpendWiseColors.accentBlue.opacity(0.2), lineWidth: 0.5))
    }

    // MARK: - Compact Summary

    @ViewBuilder
    private var compactSummary: some View {
        let stats = filteredSummary
        let hasFilters = viewModel.hasActiveFilters

        if hasFilters {
            // Show full summary when filters are active
            fullSummaryCard(stats)
        } else {
            // One-line summary for default browsing
            onLineSummary(stats)
        }
    }

    private func onLineSummary(_ stats: FilteredStats) -> some View {
        HStack(spacing: SpendWiseSpacing.md) {
            HStack(spacing: 4) {
                Text("\(stats.count) expense\(stats.count == 1 ? "" : "s")")
                    .font(SpendWiseFont.caption)
                    .foregroundStyle(SpendWiseColors.textTertiary)
                Text(CurrencyFormatter.format(stats.total, currencyCode: currencyCode))
                    .font(SpendWiseFont.callout)
                    .foregroundStyle(SpendWiseColors.textPrimary)
                    .contentTransition(.numericText())
            }
            if stats.income > .zero {
                Spacer()
                HStack(spacing: 4) {
                    Text("\(stats.incomeCount) income")
                        .font(SpendWiseFont.caption)
                        .foregroundStyle(SpendWiseColors.textTertiary)
                    Text("+\(CurrencyFormatter.format(stats.income, currencyCode: currencyCode))")
                        .font(SpendWiseFont.callout)
                        .foregroundStyle(SpendWiseColors.accentGreen)
                        .contentTransition(.numericText())
                }
            } else {
                Spacer()
            }
        }
        .padding(.horizontal, SpendWiseSpacing.md)
        .padding(.vertical, SpendWiseSpacing.sm)
        .background(SpendWiseColors.surface)
        .clipShape(RoundedRectangle(cornerRadius: SpendWiseRadius.sm, style: .continuous))
        .animation(.spring(response: 0.35, dampingFraction: 0.85), value: viewModel.typeFilter)
    }

    private func fullSummaryCard(_ stats: FilteredStats) -> some View {
        let isIncomeFilter = viewModel.typeFilter == .income
        let displayAmount = isIncomeFilter ? stats.income : stats.total
        let displayCount = isIncomeFilter ? stats.incomeCount : stats.count
        let countLabel = isIncomeFilter ? (displayCount == 1 ? "entry" : "entries") : (displayCount == 1 ? "expense" : "expenses")

        return GlassCard(cornerRadius: SpendWiseRadius.lg, padding: SpendWiseSpacing.lg) {
            VStack(spacing: SpendWiseSpacing.md) {
                HStack {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("\(viewModel.filteredExpenses.count) match\(viewModel.filteredExpenses.count == 1 ? "" : "es")")
                            .font(SpendWiseFont.label)
                            .foregroundStyle(SpendWiseColors.textSecondary)
                            .tracking(1)
                        Text(CurrencyFormatter.format(displayAmount, currencyCode: currencyCode))
                            .font(SpendWiseFont.largeTitle(34))
                            .foregroundStyle(isIncomeFilter ? SpendWiseColors.accentGreen : SpendWiseColors.textPrimary)
                            .contentTransition(.numericText())
                    }
                    Spacer()
                    VStack(alignment: .trailing, spacing: 4) {
                        Text("\(displayCount)")
                            .font(.system(size: 28, weight: .bold, design: .rounded))
                            .foregroundStyle(isIncomeFilter ? SpendWiseColors.accentGreen : SpendWiseColors.accentBlue)
                            .contentTransition(.numericText())
                        Text(countLabel)
                            .font(SpendWiseFont.caption)
                            .foregroundStyle(SpendWiseColors.textTertiary)
                    }
                }

                if !isIncomeFilter && stats.income > .zero {
                    HStack(spacing: SpendWiseSpacing.sm) {
                        Image(systemName: "arrow.down.circle.fill")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(SpendWiseColors.accentGreen)
                        Text("Income")
                            .font(SpendWiseFont.caption)
                            .foregroundStyle(SpendWiseColors.textSecondary)
                        Spacer()
                        Text("+\(CurrencyFormatter.format(stats.income, currencyCode: currencyCode))")
                            .font(SpendWiseFont.callout)
                            .foregroundStyle(SpendWiseColors.accentGreen)
                            .contentTransition(.numericText())
                    }
                    .padding(.horizontal, SpendWiseSpacing.md)
                    .padding(.vertical, SpendWiseSpacing.sm)
                    .background(SpendWiseColors.accentGreen.opacity(0.08))
                    .clipShape(RoundedRectangle(cornerRadius: SpendWiseRadius.sm, style: .continuous))
                }
            }
        }
        .animation(.spring(response: 0.35, dampingFraction: 0.85), value: viewModel.typeFilter)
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
                VStack(alignment: .leading, spacing: SpendWiseSpacing.xl) {
                    // Category picker
                    categorySection

                    // Recurring toggle
                    recurringSection

                    // Amount range
                    amountRangeSection
                }
                .padding(SpendWiseSpacing.xl)
            }
            .background(SpendWiseColors.background.ignoresSafeArea())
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
            .toolbarColorScheme(.dark, for: .navigationBar)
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
                        .font(.system(size: 11, weight: .semibold))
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
        .buttonStyle(.plain)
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
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(viewModel.advancedFilter.recurringOnly ? SpendWiseColors.accentCyan : SpendWiseColors.textTertiary)

                    Text("Recurring only")
                        .font(SpendWiseFont.callout)
                        .foregroundStyle(SpendWiseColors.textPrimary)

                    Spacer()

                    Image(systemName: viewModel.advancedFilter.recurringOnly ? "checkmark.circle.fill" : "circle")
                        .font(.system(size: 20))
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
            .buttonStyle(.plain)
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
        VStack(spacing: SpendWiseSpacing.xl) {
            ForEach(0..<4, id: \.self) { _ in
                shimmerRow
            }
        }
        .padding(.top, SpendWiseSpacing.sm)
    }

    private var shimmerRow: some View {
        HStack(spacing: SpendWiseSpacing.md) {
            Circle()
                .fill(SpendWiseColors.surface)
                .frame(width: 40, height: 40)

            VStack(alignment: .leading, spacing: 6) {
                RoundedRectangle(cornerRadius: 4, style: .continuous)
                    .fill(SpendWiseColors.surface)
                    .frame(width: 120, height: 14)
                RoundedRectangle(cornerRadius: 4, style: .continuous)
                    .fill(SpendWiseColors.surface)
                    .frame(width: 80, height: 11)
            }

            Spacer()

            RoundedRectangle(cornerRadius: 4, style: .continuous)
                .fill(SpendWiseColors.surface)
                .frame(width: 60, height: 16)
        }
        .padding(.vertical, SpendWiseSpacing.md)
        .padding(.horizontal, SpendWiseSpacing.lg)
        .background(SpendWiseColors.surface.opacity(0.5))
        .clipShape(RoundedRectangle(cornerRadius: SpendWiseRadius.md, style: .continuous))
    }

    // MARK: - Error Banner

    private func errorBanner(_ message: String) -> some View {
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

    private func syncBanner(_ message: String, pendingCount: Int) -> some View {
        HStack(spacing: 8) {
            Image(systemName: pendingCount > 0 ? "icloud.slash.fill" : "icloud.fill")
                .font(.system(size: 14))
                .foregroundStyle(pendingCount > 0 ? SpendWiseColors.accentOrange : SpendWiseColors.accentGreen)
            Text(message)
                .font(SpendWiseFont.caption)
                .foregroundStyle(SpendWiseColors.textSecondary)
                .lineLimit(2)
        }
        .padding(SpendWiseSpacing.md)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(SpendWiseColors.surfaceHover)
        .clipShape(RoundedRectangle(cornerRadius: SpendWiseRadius.sm, style: .continuous))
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
                            onEditExpense?(expense)
                        } label: {
                            expenseRow(expense)
                        }
                        .buttonStyle(.plain)
                        .accessibilityHint("Opens this entry for editing.")
                        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                            Button {
                                HapticFeedback.light()
                                onEditExpense?(expense)
                            } label: {
                                Label("Edit", systemImage: "square.and.pencil")
                            }
                            .tint(SpendWiseColors.accentBlue)

                            Button(role: .destructive) {
                                HapticFeedback.light()
                                expenseToDelete = expense
                                showDeleteConfirm = true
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
                            Button(role: .destructive) {
                                HapticFeedback.light()
                                expenseToDelete = expense
                                showDeleteConfirm = true
                            } label: {
                                Label("Delete", systemImage: "trash")
                            }
                        }
                        .listRowBackground(Color.clear)
                        .listRowSeparator(.hidden)
                        .listRowInsets(EdgeInsets(top: 0, leading: SpendWiseSpacing.xl, bottom: 0, trailing: SpendWiseSpacing.xl))
                    }
                } header: {
                    dateHeader(group.key)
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

    private var groupedExpenses: [ExpenseGroup] {
        let calendar = Calendar.current
        let formatter = Self.groupDateFormatter
        var groups: [String: [Expense]] = [:]
        var order: [String] = []

        for expense in viewModel.filteredExpenses {
            let key: String
            if calendar.isDateInToday(expense.date) {
                key = "Today"
            } else if calendar.isDateInYesterday(expense.date) {
                key = "Yesterday"
            } else {
                key = formatter.string(from: expense.date)
            }
            if groups[key] == nil { order.append(key) }
            groups[key, default: []].append(expense)
        }

        return order.map { ExpenseGroup(key: $0, expenses: groups[$0] ?? []) }
    }

    private func dateHeader(_ title: String) -> some View {
        let dayTotal = groupDayTotal(for: title)
        return HStack(alignment: .firstTextBaseline) {
            Text(title)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(SpendWiseColors.textSecondary)
            Spacer()
            if let total = dayTotal {
                Text(CurrencyFormatter.format(total, currencyCode: currencyCode))
                    .font(.system(size: 12, weight: .medium, design: .rounded))
                    .foregroundStyle(SpendWiseColors.textTertiary)
            }
        }
        .textCase(nil)
        .padding(.vertical, SpendWiseSpacing.sm)
        .listRowBackground(SpendWiseColors.background)
        .listRowInsets(EdgeInsets(top: 0, leading: SpendWiseSpacing.xl + 2, bottom: 0, trailing: SpendWiseSpacing.xl + 2))
    }

    private func groupDayTotal(for key: String) -> Decimal? {
        guard let group = groupedExpenses.first(where: { $0.key == key }) else { return nil }
        let total = group.expenses.reduce(Decimal.zero) { sum, e in
            e.type == .income ? sum - e.amount : sum + e.amount
        }
        return total
    }

    private func expenseRow(_ expense: Expense) -> some View {
        let catKey = CategoryResolver.key(for: expense)
        let isIncome = expense.type == .income
        let info = CategoryIcon.info(for: catKey)

        return HStack(spacing: SpendWiseSpacing.md) {
            // Leading type indicator + category icon
            ZStack(alignment: .bottomTrailing) {
                CategoryIconView(category: catKey, size: 42)
                if isIncome {
                    Image(systemName: "arrow.down.circle.fill")
                        .font(.system(size: 14, weight: .bold))
                        .foregroundStyle(SpendWiseColors.accentGreen)
                        .background(Circle().fill(SpendWiseColors.background).frame(width: 16, height: 16))
                        .offset(x: 3, y: 3)
                }
            }

            VStack(alignment: .leading, spacing: 3) {
                // Merchant name — primary emphasis
                Text(expense.cleanedMerchantName)
                    .font(.system(size: 16, weight: .semibold))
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
                                .font(.system(size: 8, weight: .bold))
                            Text("Recurring")
                                .font(.system(size: 9, weight: .semibold))
                        }
                        .foregroundStyle(SpendWiseColors.accentCyan)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 2)
                        .background(SpendWiseColors.accentCyan.opacity(0.1))
                        .clipShape(Capsule())
                    }
                }
            }

            Spacer(minLength: 0)

            // Amount — secondary emphasis, right-aligned
            VStack(alignment: .trailing, spacing: 2) {
                AmountText(
                    amount: expense.amount,
                    type: expense.type,
                    currencyCode: expense.currency,
                    font: .system(size: 16, weight: .bold, design: .rounded),
                    showSign: isIncome
                )
                if expense.currency != currencyCode, let rate = expense.exchangeRate, rate != 1 {
                    Text(expense.currency)
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(SpendWiseColors.textTertiary)
                }
            }
        }
        .padding(.vertical, SpendWiseSpacing.md)
        .padding(.horizontal, SpendWiseSpacing.lg)
        .background(isIncome ? SpendWiseColors.accentGreen.opacity(0.05) : SpendWiseColors.surface)
        .clipShape(RoundedRectangle(cornerRadius: SpendWiseRadius.md, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: SpendWiseRadius.md, style: .continuous)
                .strokeBorder(
                    isIncome ? SpendWiseColors.accentGreen.opacity(0.15) : SpendWiseColors.surfaceBorder.opacity(0.3),
                    lineWidth: isIncome ? 1 : 0.5
                )
        )
        .padding(.vertical, 2)
    }

    // MARK: - Empty State

    private var emptyState: some View {
        VStack(spacing: SpendWiseSpacing.lg) {
            Image(systemName: "tray")
                .font(.system(size: 48, weight: .light))
                .foregroundStyle(SpendWiseColors.textTertiary)

            Text(viewModel.hasActiveFilters ? "No matches found" : "No entries yet")
                .font(SpendWiseFont.headline)
                .foregroundStyle(SpendWiseColors.textSecondary)

            Text(viewModel.hasActiveFilters ? "Try a broader search or clear the filters." : "Tap + to add your first entry")
                .font(SpendWiseFont.callout)
                .foregroundStyle(SpendWiseColors.textTertiary)

            if viewModel.hasActiveFilters {
                Button {
                    HapticFeedback.light()
                    searchText = ""
                    viewModel.searchQuery = ""
                    viewModel.clearAdvancedFilters()
                } label: {
                    Text("Clear Filters")
                        .font(SpendWiseFont.callout)
                        .foregroundStyle(.white)
                        .padding(.horizontal, 24)
                        .padding(.vertical, 12)
                        .background(SpendWiseColors.accentBlue)
                        .clipShape(Capsule())
                }
                .buttonStyle(.plain)
            } else {
                Button {
                    HapticFeedback.light()
                    onAddExpense?()
                } label: {
                    Text("Add Entry")
                        .font(SpendWiseFont.callout)
                        .foregroundStyle(.white)
                        .padding(.horizontal, 24)
                        .padding(.vertical, 12)
                        .background(SpendWiseColors.accentBlue)
                        .clipShape(Capsule())
                }
                .buttonStyle(.plain)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 60)
    }

    // MARK: - FAB

    private var fabButton: some View {
        Button {
            HapticFeedback.medium()
            onAddExpense?()
        } label: {
            Image(systemName: "plus")
                .font(.system(size: 22, weight: .bold))
                .foregroundStyle(.white)
                .frame(width: 56, height: 56)
                .glassEffect(.regular.tint(.blue), in: .circle)
        }
        .contentShape(Circle())
        .buttonStyle(.plain)
        .accessibilityLabel("Add expense")
        .padding(.trailing, SpendWiseSpacing.xl)
        .padding(.bottom, SpendWiseSpacing.xxl)
    }
}
#endif
