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
            Section {
                VStack(alignment: .leading, spacing: SpendWiseSpacing.lg) {
                    monthSelector
                    searchAndFilterControls
                    filterBar
                    summaryCard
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
                Task { await viewModel.load(userId: userId) }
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
                Task { await viewModel.load(userId: userId) }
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

    // MARK: - Filter Bar

    private var searchAndFilterControls: some View {
        VStack(alignment: .leading, spacing: SpendWiseSpacing.sm) {
            searchField

            HStack(spacing: SpendWiseSpacing.sm) {
                amountField(
                    title: "Min",
                    text: Binding(
                        get: { viewModel.minimumAmountText },
                        set: { viewModel.minimumAmountText = $0 }
                    )
                )
                amountField(
                    title: "Max",
                    text: Binding(
                        get: { viewModel.maximumAmountText },
                        set: { viewModel.maximumAmountText = $0 }
                    )
                )
            }

            if viewModel.hasActiveSearchFilters {
                HStack {
                    Text("\(viewModel.filteredExpenses.count) match\(viewModel.filteredExpenses.count == 1 ? "" : "es")")
                        .font(SpendWiseFont.caption)
                        .foregroundStyle(SpendWiseColors.textTertiary)
                    Spacer()
                    Button("Clear Search") {
                        HapticFeedback.light()
                        viewModel.clearSearchFilters()
                    }
                    .font(SpendWiseFont.caption)
                    .foregroundStyle(SpendWiseColors.accentBlue)
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private var searchField: some View {
        HStack(spacing: SpendWiseSpacing.sm) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(SpendWiseColors.textTertiary)

            TextField(
                "Search merchants, notes, category, or date",
                text: Binding(
                    get: { viewModel.searchQuery },
                    set: { viewModel.searchQuery = $0 }
                )
            )
            .font(SpendWiseFont.callout)
            .foregroundStyle(SpendWiseColors.textPrimary)
            #if os(iOS)
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
            #endif
            .tint(SpendWiseColors.accentBlue)

            if !viewModel.searchQuery.isEmpty {
                Button {
                    HapticFeedback.selection()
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

    private func amountField(title: String, text: Binding<String>) -> some View {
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

    private var filterBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: SpendWiseSpacing.sm) {
                filterPill("All", isActive: viewModel.filter == .all) {
                    viewModel.filter = .all
                }
                filterPill("Recurring", isActive: viewModel.filter == .recurring, icon: "repeat") {
                    viewModel.filter = .recurring
                }

                let categories = uniqueCategories
                ForEach(categories, id: \.self) { category in
                    let info = CategoryIcon.info(for: category)
                    filterPill(
                        info.label,
                        isActive: viewModel.filter == .category(category),
                        icon: info.symbol,
                        color: info.color
                    ) {
                        viewModel.filter = .category(category)
                    }
                }
            }
        }
    }

    private var uniqueCategories: [String] {
        var seen = Set<String>()
        return viewModel.expenses.compactMap { expense in
            let key = expense.category.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
            if seen.contains(key) { return nil }
            seen.insert(key)
            return expense.category
        }
    }

    private func filterPill(_ title: String, isActive: Bool, icon: String? = nil, color: Color = SpendWiseColors.accentBlue, action: @escaping () -> Void) -> some View {
        Button {
            HapticFeedback.selection()
            action()
        } label: {
            HStack(spacing: 5) {
                if let icon {
                    Image(systemName: icon)
                        .font(.system(size: 11, weight: .semibold))
                }
                Text(title)
                    .font(SpendWiseFont.caption)
            }
            .foregroundStyle(isActive ? .white : SpendWiseColors.textSecondary)
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .glassEffect(isActive ? .regular.tint(color) : .regular, in: .capsule)
        }
        .buttonStyle(.plain)
    }

    // MARK: - Summary Card

    private var summaryCard: some View {
        GlassCard(cornerRadius: SpendWiseRadius.lg, padding: SpendWiseSpacing.lg) {
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text("TOTAL SPENT")
                        .font(SpendWiseFont.label)
                        .foregroundStyle(SpendWiseColors.textSecondary)
                        .tracking(1)
                    Text(CurrencyFormatter.format(viewModel.summary.totalSpent, currencyCode: currencyCode))
                        .font(SpendWiseFont.largeTitle(34))
                        .foregroundStyle(SpendWiseColors.textPrimary)
                        .contentTransition(.numericText())
                }
                Spacer()
                VStack(alignment: .trailing, spacing: 4) {
                    Text("\(viewModel.summary.transactionCount)")
                        .font(.system(size: 28, weight: .bold, design: .rounded))
                        .foregroundStyle(SpendWiseColors.accentBlue)
                    Text("entries")
                        .font(SpendWiseFont.caption)
                        .foregroundStyle(SpendWiseColors.textTertiary)
                }
            }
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
                        expenseRow(expense)
                            .contentShape(Rectangle())
                            .onTapGesture {
                                HapticFeedback.light()
                                onEditExpense?(expense)
                            }
                            .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                                Button(role: .destructive) {
                                    expenseToDelete = expense
                                    showDeleteConfirm = true
                                } label: {
                                    Label("Delete", systemImage: "trash.fill")
                                }
                            }
                            .swipeActions(edge: .leading, allowsFullSwipe: true) {
                                Button {
                                    HapticFeedback.light()
                                    onEditExpense?(expense)
                                } label: {
                                    Label("Edit", systemImage: "pencil")
                                }
                                .tint(.red)
                            }
                            .contextMenu {
                                Button {
                                    HapticFeedback.light()
                                    onEditExpense?(expense)
                                } label: {
                                    Label("Edit", systemImage: "pencil")
                                }
                                Button(role: .destructive) {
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

    private var groupedExpenses: [ExpenseGroup] {
        let calendar = Calendar.current
        var groups: [String: [Expense]] = [:]
        var order: [String] = []

        for expense in viewModel.filteredExpenses {
            let key: String
            if calendar.isDateInToday(expense.date) {
                key = "Today"
            } else if calendar.isDateInYesterday(expense.date) {
                key = "Yesterday"
            } else {
                let formatter = DateFormatter()
                formatter.dateFormat = "EEEE, MMM d"
                key = formatter.string(from: expense.date)
            }
            if groups[key] == nil { order.append(key) }
            groups[key, default: []].append(expense)
        }

        return order.map { ExpenseGroup(key: $0, expenses: groups[$0] ?? []) }
    }

    private func dateHeader(_ title: String) -> some View {
        HStack {
            Text(title)
                .font(SpendWiseFont.caption)
                .foregroundStyle(SpendWiseColors.textTertiary)
            Spacer()
        }
        .textCase(nil)
        .padding(.vertical, SpendWiseSpacing.sm)
        .listRowBackground(SpendWiseColors.background)
        .listRowInsets(EdgeInsets(top: 0, leading: SpendWiseSpacing.xl + 2, bottom: 0, trailing: SpendWiseSpacing.xl + 2))
    }

    private func expenseRow(_ expense: Expense) -> some View {
        HStack(spacing: SpendWiseSpacing.md) {
            CategoryIconView(category: expense.category, size: 40)

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(expense.cleanedMerchantName)
                        .font(SpendWiseFont.body)
                        .foregroundStyle(SpendWiseColors.textPrimary)
                        .lineLimit(1)

                    if expense.isRecurring {
                        Image(systemName: "repeat")
                            .font(.system(size: 9, weight: .bold))
                            .foregroundStyle(SpendWiseColors.accentPurple)
                            .padding(.horizontal, 4)
                            .padding(.vertical, 2)
                            .background(SpendWiseColors.accentPurple.opacity(0.12))
                            .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
                    }
                }

                Text(CategoryIcon.info(for: expense.category).label)
                    .font(SpendWiseFont.caption)
                    .foregroundStyle(SpendWiseColors.textTertiary)
            }

            Spacer()

            AmountText(
                amount: expense.amount,
                type: expense.type,
                currencyCode: expense.currency,
                font: SpendWiseFont.amount,
                showSign: expense.type == .income
            )
        }
        .padding(.vertical, SpendWiseSpacing.md)
        .padding(.horizontal, SpendWiseSpacing.lg)
        .background(SpendWiseColors.surface)
        .clipShape(RoundedRectangle(cornerRadius: SpendWiseRadius.md, style: .continuous))
        .padding(.vertical, 2)
    }

    // MARK: - Empty State

    private var emptyState: some View {
        VStack(spacing: SpendWiseSpacing.lg) {
            Image(systemName: "tray")
                .font(.system(size: 48, weight: .light))
                .foregroundStyle(SpendWiseColors.textTertiary)

            Text(viewModel.hasActiveSearchFilters ? "No matches found" : "No entries yet")
                .font(SpendWiseFont.headline)
                .foregroundStyle(SpendWiseColors.textSecondary)

            Text(viewModel.hasActiveSearchFilters ? "Try a broader search or clear the filters." : "Tap + to add your first entry")
                .font(SpendWiseFont.callout)
                .foregroundStyle(SpendWiseColors.textTertiary)

            if viewModel.hasActiveSearchFilters {
                Button {
                    HapticFeedback.light()
                    viewModel.clearSearchFilters()
                } label: {
                    Text("Clear Search")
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
                .glassEffect(.regular.tint(.blue).interactive(), in: .circle)
        }
        .buttonStyle(.plain)
        .padding(.trailing, SpendWiseSpacing.xl)
        .padding(.bottom, SpendWiseSpacing.xxl)
    }
}
#endif
