import Testing
import Foundation
@testable import SpendWiseNativeCore

@MainActor
@Suite("Budget smart setup")
struct BudgetSmartSetupTests {
    private func expense(_ amount: Decimal, category: String) -> Expense {
        Expense(
            id: UUID().uuidString, userId: "u1", note: "x",
            category: category, amount: amount, currency: "USD",
            date: Date(timeIntervalSince1970: 0), type: .expense
        )
    }

    private func makeViewModel(previousMonthExpenses: [Expense]) -> BudgetViewModel {
        let budgetStub = BudgetDataServiceStub(
            loadBudgetHandler: { _, _ in nil },
            saveBudgetHandler: { _, _, _ in },
            deleteBudgetHandler: { _, _ in }
        )
        let expensesStub = ExpensesServiceStub(
            // The suggestion asks for the PREVIOUS month ("2025-02").
            expensesHandler: { _, month in month == "2025-02" ? previousMonthExpenses : [] }
        )
        return BudgetViewModel(
            month: "2025-03",
            budgetService: budgetStub,
            expensesService: expensesStub,
            referenceDateProvider: { Date(timeIntervalSince1970: 0) }
        ,
            // Isolated: the default is the process-global bus, so a
            // view model here would receive expense mutations broadcast by
            // every other suite running concurrently.
            eventBus: AppEventBus())
    }

    // MARK: - friendlyCeil

    @Test("Friendly rounding steps by magnitude")
    func friendlyRounding() {
        #expect(BudgetViewModel.friendlyCeil(Decimal(string: "437.23")!) == 440)
        #expect(BudgetViewModel.friendlyCeil(Decimal(string: "4387.23")!) == 4400)
        #expect(BudgetViewModel.friendlyCeil(Decimal(string: "12345")!) == 12400)
        #expect(BudgetViewModel.friendlyCeil(Decimal(string: "50")!) == 50)
    }

    // MARK: - Suggestion flow

    @Test("Builds rounded rows from last month, sorted by spend")
    func buildsFromLastMonth() async {
        let vm = makeViewModel(previousMonthExpenses: [
            expense(4387, category: "food"),
            expense(120, category: "food"),
            expense(1980, category: "transport"),
            expense(240, category: "entertainment"),
        ])

        let built = await vm.startEditingFromLastMonth(userId: "u1")

        #expect(built)
        #expect(vm.isEditing)
        #expect(vm.editCategories.count == 3)
        // Biggest category first, values rounded up to friendly steps.
        #expect(vm.editCategories.first?.name == "food")
        #expect(vm.editCategories.first?.amount == "4550")
        // Overall equals the sum of the rounded rows.
        let expectedOverall = vm.editCategories
            .compactMap { Decimal(string: $0.amount) }
            .reduce(Decimal.zero, +)
        #expect(Decimal(string: vm.editOverall) == expectedOverall)
    }

    @Test("Empty last month refuses politely")
    func emptyLastMonth() async {
        let vm = makeViewModel(previousMonthExpenses: [])

        let built = await vm.startEditingFromLastMonth(userId: "u1")

        #expect(!built)
        #expect(!vm.isEditing)
        #expect(vm.errorMessage != nil)
    }

    @Test("Income does not inflate the suggestion")
    func incomeExcluded() async {
        var income = expense(99999, category: "salary")
        income.type = .income
        let vm = makeViewModel(previousMonthExpenses: [
            income,
            expense(500, category: "food"),
        ])

        let built = await vm.startEditingFromLastMonth(userId: "u1")

        #expect(built)
        #expect(vm.editCategories.count == 1)
        #expect(vm.editCategories.first?.name == "food")
    }
}
