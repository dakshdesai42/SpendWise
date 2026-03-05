import SwiftUI

struct ExpensesView: View {
    @EnvironmentObject private var authService: AuthService
    @EnvironmentObject private var currencyService: CurrencyService
    @StateObject private var viewModel = ExpensesViewModel()

    @State private var confirmDeleteExpense: Expense?
    @State private var confirmDeleteBill: RecurringBill?

    var body: some View {
        VStack(spacing: 0) {
            headerSection
            tabPicker
            content
        }
        .background(Color.surfacePrimary)
        .task {
            guard let uid = authService.userId else { return }
            await viewModel.loadData(userId: uid)
            // Index for Spotlight search
            await SpotlightService.shared.indexExpenses(viewModel.expenses)
            await SpotlightService.shared.indexRecurringBills(viewModel.recurringBills)
        }
        .sheet(isPresented: $viewModel.showForm) {
            ExpenseFormView(
                entryType: viewModel.entryType,
                initialData: viewModel.editingExpense,
                onSubmit: { expense in
                    guard let uid = authService.userId else { return }
                    if viewModel.editingExpense != nil {
                        try await ExpenseService().updateExpense(userId: uid, expense: expense)
                    } else {
                        try await viewModel.addExpense(userId: uid, data: expense)
                    }
                    await viewModel.loadData(userId: uid)
                    viewModel.closeForm()
                }
            )
        }
        .sheet(isPresented: $viewModel.showAddEntrySheet) {
            AddEntrySheet(
                onAddExpense: { viewModel.startAddExpense() },
                onAddIncome: { viewModel.startAddIncome() }
            )
            .presentationDetents([.height(280)])
            .presentationDragIndicator(.visible)
        }
        .alert("Delete Expense?", isPresented: .init(
            get: { confirmDeleteExpense != nil },
            set: { if !$0 { confirmDeleteExpense = nil } }
        )) {
            Button("Cancel", role: .cancel) {}
            Button("Delete", role: .destructive) {
                if let expense = confirmDeleteExpense {
                    deleteExpense(expense)
                }
            }
        } message: {
            Text("This action cannot be undone.")
        }
    }

    // MARK: - Header

    private var headerSection: some View {
        HStack {
            Text("Transactions")
                .font(.system(size: 34, weight: .bold))
                .foregroundColor(.textPrimary)
            Spacer()
            Button {
                viewModel.openAddEntrySheet()
                HapticManager.light()
            } label: {
                Image(systemName: "plus")
                    .font(.system(size: 16, weight: .semibold))
                    .frame(width: 36, height: 36)
                    .background(Color.accentPrimary)
                    .foregroundColor(.white)
                    .clipShape(Circle())
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 8)
        .padding(.bottom, 8)
    }

    // MARK: - Tab Picker

    private var tabPicker: some View {
        HStack(spacing: 0) {
            ForEach(ExpensesViewModel.ExpenseTab.allCases) { tab in
                Button {
                    viewModel.selectedTab = tab
                    HapticManager.selection()
                } label: {
                    VStack(spacing: 8) {
                        Text(tab.rawValue)
                            .font(.system(size: 15, weight: viewModel.selectedTab == tab ? .semibold : .regular))
                            .foregroundColor(viewModel.selectedTab == tab ? .textPrimary : .textTertiary)
                        Rectangle()
                            .fill(viewModel.selectedTab == tab ? Color.accentPrimary : Color.clear)
                            .frame(height: 2)
                    }
                }
                .frame(maxWidth: .infinity)
            }
        }
        .padding(.horizontal, 16)
    }

    // MARK: - Content

    @ViewBuilder
    private var content: some View {
        if viewModel.isLoading {
            SkeletonCardList(count: 6)
        } else {
            switch viewModel.selectedTab {
            case .transactions:
                transactionsContent
            case .recurring:
                recurringContent
            }
        }
    }

    // MARK: - Transactions Tab

    private var transactionsContent: some View {
        ScrollView {
            VStack(spacing: 16) {
                // Summary bar
                HStack {
                    Text("Showing \(viewModel.filteredExpenses.count) entries")
                        .font(.caption)
                        .foregroundColor(.textSecondary)
                    Text("•")
                        .foregroundColor(.textTertiary)
                    Text("\(viewModel.totalLabel) \(Formatters.currency(viewModel.filteredTotal, code: currencyService.hostCurrency))")
                        .font(.caption)
                        .foregroundColor(.textSecondary)
                    Spacer()
                }
                .padding(.horizontal, 16)
                .padding(.top, 8)

                // Filter chips
                filterChips

                // Expense list
                if viewModel.filteredExpenses.isEmpty {
                    EmptyState(
                        icon: "📝",
                        title: viewModel.filter == .income ? "No income entries" : "No expenses found",
                        buttonTitle: "Add Entry",
                        action: { viewModel.openAddEntrySheet() }
                    )
                    .glassCard()
                    .padding(.horizontal, 16)
                } else {
                    LazyVStack(spacing: 0) {
                        ForEach(Array(viewModel.filteredExpenses.enumerated()), id: \.element.id) { index, expense in
                            ExpenseCardView(
                                expense: expense,
                                onEdit: { viewModel.startEditing($0) },
                                onDelete: { confirmDeleteExpense = $0 }
                            )
                            .staggeredAppear(index: index)
                            Divider()
                                .background(Color.borderSubtle)
                        }
                    }
                }
            }
            .padding(.bottom, 100)
        }
        .refreshable {
            guard let uid = authService.userId else { return }
            await viewModel.loadData(userId: uid)
        }
    }

    // MARK: - Filter Chips

    private var filterChips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                FilterChip(label: "All (\(viewModel.expenses.count))", isSelected: viewModel.filter == .all) {
                    viewModel.filter = .all
                }
                FilterChip(label: "Expenses (\(viewModel.expenseCount))", isSelected: viewModel.filter == .expenses) {
                    viewModel.filter = .expenses
                }
                FilterChip(label: "Income (\(viewModel.incomeCount))", isSelected: viewModel.filter == .income, selectedColor: .success) {
                    viewModel.filter = .income
                }
                if viewModel.recurringCount > 0 {
                    FilterChip(label: "Recurring (\(viewModel.recurringCount))", isSelected: viewModel.filter == .recurring) {
                        viewModel.filter = .recurring
                    }
                }
                ForEach(viewModel.categoriesWithCount.prefix(6), id: \.category.id) { item in
                    FilterChip(
                        label: "\(item.category.icon) \(item.count)",
                        isSelected: viewModel.filter == .category(item.category.id)
                    ) {
                        viewModel.filter = .category(item.category.id)
                    }
                }
            }
            .padding(.horizontal, 16)
        }
    }

    // MARK: - Recurring Tab

    private var recurringContent: some View {
        ScrollView {
            VStack(spacing: 12) {
                if viewModel.recurringBills.isEmpty {
                    EmptyState(
                        icon: "🔁",
                        title: "No recurring expenses yet",
                        message: "Add an expense and toggle \"Recurring\" to get started",
                        buttonTitle: "Add Recurring",
                        action: { viewModel.startAddExpense() }
                    )
                    .glassCard()
                    .padding(.horizontal, 16)
                } else {
                    ForEach(viewModel.recurringBills) { bill in
                        recurringBillCard(bill)
                            .padding(.horizontal, 16)
                    }
                }
            }
            .padding(.top, 16)
            .padding(.bottom, 100)
        }
    }

    private func recurringBillCard(_ bill: RecurringBill) -> some View {
        let cat = Constants.expenseCategoryMap[bill.category] ?? Constants.expenseCategories.last!
        return GlassCard(padding: 14) {
            HStack(spacing: 12) {
                ZStack {
                    Circle()
                        .fill(Color.surfaceTertiary)
                        .frame(width: 44, height: 44)
                    Text(cat.icon).font(.title3)
                }
                VStack(alignment: .leading, spacing: 4) {
                    Text(bill.note ?? cat.label)
                        .font(.system(size: 15, weight: .medium))
                        .foregroundColor(.textPrimary)
                    HStack(spacing: 6) {
                        Text(bill.frequency.label)
                            .font(.caption)
                            .foregroundColor(.accentPrimary)
                        if !bill.isActive {
                            Text("Paused")
                                .font(.caption)
                                .foregroundColor(.warning)
                        }
                    }
                }
                Spacer()
                VStack(alignment: .trailing, spacing: 4) {
                    CurrencyDisplay(amount: bill.amount, code: currencyService.hostCurrency)
                        .foregroundColor(.textPrimary)
                    HStack(spacing: 12) {
                        Button {
                            toggleBill(bill)
                        } label: {
                            Image(systemName: bill.isActive ? "pause.circle" : "play.circle")
                                .foregroundColor(bill.isActive ? .warning : .success)
                        }
                        Button {
                            deleteBill(bill)
                        } label: {
                            Image(systemName: "trash")
                                .foregroundColor(.danger)
                                .font(.caption)
                        }
                    }
                }
            }
        }
    }

    // MARK: - Actions

    private func deleteExpense(_ expense: Expense) {
        guard let uid = authService.userId else { return }
        Task {
            try? await viewModel.deleteExpense(userId: uid, expense: expense)
        }
    }

    private func toggleBill(_ bill: RecurringBill) {
        guard let uid = authService.userId else { return }
        Task {
            try? await viewModel.toggleRecurring(userId: uid, bill: bill)
        }
    }

    private func deleteBill(_ bill: RecurringBill) {
        guard let uid = authService.userId else { return }
        Task {
            try? await viewModel.deleteRecurring(userId: uid, bill: bill)
        }
    }
}

// MARK: - Filter Chip

struct FilterChip: View {
    let label: String
    let isSelected: Bool
    var selectedColor: Color = .accentPrimary
    let action: () -> Void

    var body: some View {
        Button(action: {
            action()
            HapticManager.selection()
        }) {
            Text(label)
        }
        .buttonStyle(PillButtonStyle(isSelected: isSelected, selectedColor: selectedColor))
    }
}
