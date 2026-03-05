import Foundation

@MainActor
final class ExpensesViewModel: ObservableObject {
    @Published var expenses: [Expense] = []
    @Published var recurringBills: [RecurringBill] = []
    @Published var isLoading = true
    @Published var selectedTab: ExpenseTab = .transactions
    @Published var filter: ExpenseFilter = .all
    @Published var editingExpense: Expense?
    @Published var showForm = false
    @Published var showAddEntrySheet = false
    @Published var entryType: TransactionType = .expense

    private let expenseService = ExpenseService()
    private let recurringService = RecurringService()

    var currentMonth: String { DateHelpers.currentMonthKey() }

    // MARK: - Tabs

    enum ExpenseTab: String, CaseIterable, Identifiable {
        case transactions = "Transactions"
        case recurring = "Recurring"
        var id: String { rawValue }
    }

    // MARK: - Filters

    enum ExpenseFilter: Equatable, Hashable {
        case all
        case expenses
        case income
        case recurring
        case category(String)

        var label: String {
            switch self {
            case .all: return "All"
            case .expenses: return "Expenses"
            case .income: return "Income"
            case .recurring: return "Recurring"
            case .category(let id):
                return Constants.expenseCategoryMap[id]?.label ?? id
            }
        }
    }

    // MARK: - Computed Properties

    var filteredExpenses: [Expense] {
        switch filter {
        case .all: return expenses
        case .expenses: return expenses.filter { $0.type != .income }
        case .income: return expenses.filter { $0.type == .income }
        case .recurring: return expenses.filter { $0.type != .income && $0.isRecurring }
        case .category(let id): return expenses.filter { $0.type != .income && $0.category == id }
        }
    }

    var filteredTotal: Double {
        filteredExpenses.reduce(0) { $0 + $1.amount }
    }

    var totalLabel: String {
        filter == .income ? "Received" : "Total"
    }

    var expenseCount: Int {
        expenses.filter { $0.type != .income }.count
    }

    var incomeCount: Int {
        expenses.filter { $0.type == .income }.count
    }

    var recurringCount: Int {
        expenses.filter { $0.type != .income && $0.isRecurring }.count
    }

    var categoriesWithCount: [(category: ExpenseCategory, count: Int)] {
        let spending = expenses.filter { $0.type != .income }
        var counts: [String: Int] = [:]
        for e in spending {
            counts[e.category, default: 0] += 1
        }
        return counts
            .sorted { $0.value > $1.value }
            .compactMap { (id, count) in
                guard let cat = Constants.expenseCategoryMap[id] else { return nil }
                return (category: cat, count: count)
            }
    }

    // MARK: - Load Data

    func loadData(userId: String) async {
        isLoading = true
        do {
            async let expensesTask = expenseService.getExpensesByMonth(userId: userId, month: currentMonth)
            async let recurringTask = recurringService.getRecurringExpenses(userId: userId)

            let (expenses, recurring) = try await (expensesTask, recurringTask)
            self.expenses = expenses
            self.recurringBills = recurring

            // Auto-post recurring
            try await recurringService.autoPostRecurringForMonth(userId: userId, month: currentMonth)
        } catch {
            print("Error loading expenses: \(error)")
        }
        isLoading = false
    }

    // MARK: - Add Expense

    func addExpense(userId: String, data: Expense) async throws {
        if data.type != .income && data.isRecurring {
            let bill = RecurringBill(
                amount: data.amount,
                amountHome: data.amountHome,
                exchangeRate: data.exchangeRate,
                category: data.category,
                note: data.note,
                frequency: BillFrequency(rawValue: data.frequency ?? "monthly") ?? .monthly,
                startDate: data.date
            )
            let _ = try await recurringService.addRecurringExpense(userId: userId, bill: bill)
        } else {
            let _ = try await expenseService.addExpense(userId: userId, expense: data)
        }
        await loadData(userId: userId)
    }

    // MARK: - Update Expense

    func updateExpense(userId: String, expense: Expense) async throws {
        try await expenseService.updateExpense(userId: userId, expense: expense)
        await loadData(userId: userId)
    }

    // MARK: - Delete Expense

    func deleteExpense(userId: String, expense: Expense) async throws {
        try await expenseService.deleteExpense(userId: userId, expense: expense)
        await loadData(userId: userId)
    }

    // MARK: - Toggle Recurring

    func toggleRecurring(userId: String, bill: RecurringBill) async throws {
        guard let id = bill.id else { return }
        try await recurringService.toggleRecurringExpense(userId: userId, billId: id, isActive: !bill.isActive)
        await loadData(userId: userId)
    }

    // MARK: - Delete Recurring

    func deleteRecurring(userId: String, bill: RecurringBill) async throws {
        guard let id = bill.id else { return }
        try await recurringService.deleteRecurringExpense(userId: userId, billId: id)
        await loadData(userId: userId)
    }

    // MARK: - Sheet Actions

    func openAddEntrySheet() {
        editingExpense = nil
        showAddEntrySheet = true
    }

    func startAddExpense() {
        entryType = .expense
        showAddEntrySheet = false
        editingExpense = nil
        showForm = true
    }

    func startAddIncome() {
        entryType = .income
        showAddEntrySheet = false
        editingExpense = nil
        showForm = true
    }

    func startEditing(_ expense: Expense) {
        editingExpense = expense
        entryType = expense.type
        showForm = true
    }

    func closeForm() {
        showForm = false
        editingExpense = nil
        entryType = .expense
    }
}
