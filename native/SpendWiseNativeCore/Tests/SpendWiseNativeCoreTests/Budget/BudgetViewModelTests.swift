import Testing
import Foundation
@testable import SpendWiseNativeCore

@MainActor
@Suite("BudgetViewModel")
struct BudgetViewModelTests {

    private func makeViewModel(
        budget: BudgetData? = nil,
        expenses: [Expense] = [],
        saveBudgetHandler: @escaping (String, String, BudgetData) async throws -> Void = { _, _, _ in },
        deleteBudgetHandler: @escaping (String, String) async throws -> Void = { _, _ in }
    ) -> BudgetViewModel {
        let budgetStub = BudgetDataServiceStub(
            loadBudgetHandler: { _, _ in budget },
            saveBudgetHandler: saveBudgetHandler,
            deleteBudgetHandler: deleteBudgetHandler
        )
        let expensesStub = ExpensesServiceStub(
            expensesHandler: { _, _ in expenses }
        )
        return BudgetViewModel(
            month: "2025-03",
            budgetService: budgetStub,
            expensesService: expensesStub
        )
    }

    @Test("Load with no budget returns nil")
    func loadNoBudget() async {
        let vm = makeViewModel()
        await vm.load(userId: "u1")

        #expect(vm.budget == nil)
        #expect(vm.isLoading == false)
        #expect(vm.errorMessage == nil)
    }

    @Test("Load with budget populates properties")
    func loadWithBudget() async {
        let budget = BudgetData(
            overall: 1000,
            categories: ["food": 400, "transport": 200, "rent": 400],
            currency: "USD"
        )
        let expenses = [
            Expense(
                id: "e1", userId: "u1", note: "Lunch",
                category: "food", amount: 50, currency: "USD",
                date: Date(), month: "2025-03", type: .expense
            ),
            Expense(
                id: "e2", userId: "u1", note: "Uber",
                category: "transport", amount: 30, currency: "USD",
                date: Date(), month: "2025-03", type: .expense
            ),
        ]
        let vm = makeViewModel(budget: budget, expenses: expenses)
        await vm.load(userId: "u1")

        #expect(vm.budget?.overall == 1000)
        #expect(vm.budget?.categories.count == 3)
        #expect(vm.totalSpent == 80)
        #expect(vm.spentByCategory["food"] == 50)
        #expect(vm.spentByCategory["transport"] == 30)
        #expect(vm.remaining == 920)
    }

    @Test("Income expenses are excluded from spending totals")
    func incomeExcluded() async {
        let budget = BudgetData(overall: 500, categories: ["food": 500])
        let expenses = [
            Expense(
                id: "e1", userId: "u1", note: "Lunch",
                category: "food", amount: 20, currency: "USD",
                date: Date(), month: "2025-03", type: .expense
            ),
            Expense(
                id: "e2", userId: "u1", note: "Paycheck",
                category: "salary", amount: 2000, currency: "USD",
                date: Date(), month: "2025-03", type: .income
            ),
        ]
        let vm = makeViewModel(budget: budget, expenses: expenses)
        await vm.load(userId: "u1")

        #expect(vm.totalSpent == 20)
    }

    @Test("Start editing copies budget into edit fields")
    func startEditing() async {
        let budget = BudgetData(
            overall: 600,
            categories: ["food": 400, "transport": 200]
        )
        let vm = makeViewModel(budget: budget)
        await vm.load(userId: "u1")

        vm.startEditing()

        #expect(vm.isEditing == true)
        #expect(vm.editCategories.count == 2)
    }

    @Test("Cancel editing discards changes")
    func cancelEditing() async {
        let budget = BudgetData(overall: 600, categories: ["food": 600])
        let vm = makeViewModel(budget: budget)
        await vm.load(userId: "u1")

        vm.startEditing()
        vm.addCategory()
        vm.cancelEditing()

        #expect(vm.isEditing == false)
        #expect(vm.editCategories.isEmpty)
    }

    @Test("Add and remove category")
    func addRemoveCategory() async {
        let vm = makeViewModel()
        await vm.load(userId: "u1")
        vm.startEditing()

        vm.addCategory()
        #expect(vm.editCategories.count == 1)

        let id = vm.editCategories[0].id
        vm.removeCategory(id: id)
        #expect(vm.editCategories.isEmpty)
    }

    @Test("Auto-sum updates overall when category amounts change")
    func autoSum() async {
        let vm = makeViewModel()
        await vm.load(userId: "u1")
        vm.startEditing()

        vm.addCategory()
        vm.addCategory()
        let id1 = vm.editCategories[0].id
        let id2 = vm.editCategories[1].id

        vm.setCategoryAmount(id: id1, amount: "300")
        vm.setCategoryAmount(id: id2, amount: "200")

        #expect(vm.editOverall == "500.00")
    }

    @Test("Save calls service and updates local state")
    func save() async {
        var savedBudget: BudgetData?
        let vm = makeViewModel(saveBudgetHandler: { _, _, budget in
            savedBudget = budget
        })
        await vm.load(userId: "u1")
        vm.startEditing()

        vm.addCategory()
        let id = vm.editCategories[0].id
        vm.setCategoryAmount(id: id, amount: "500")

        let success = await vm.save(userId: "u1")
        #expect(success == true)
        #expect(vm.isEditing == false)
        #expect(vm.budget?.overall == 500)
        #expect(savedBudget?.overall == 500)
    }

    @Test("Save with empty categories fails")
    func saveEmpty() async {
        let vm = makeViewModel()
        await vm.load(userId: "u1")
        vm.startEditing()

        let success = await vm.save(userId: "u1")
        #expect(success == false)
        #expect(vm.errorMessage != nil)
    }

    @Test("Month navigation updates month")
    func monthNavigation() async {
        let vm = makeViewModel()

        vm.moveToPreviousMonth()
        #expect(vm.month == "2025-02")

        vm.moveToNextMonth()
        #expect(vm.month == "2025-03")
    }

    @Test("Budget progress calculation")
    func budgetProgress() async {
        let budget = BudgetData(overall: 1000, categories: ["food": 1000])
        let expenses = [
            Expense(
                id: "e1", userId: "u1", note: "Lunch",
                category: "food", amount: 700, currency: "USD",
                date: Date(), month: "2025-03", type: .expense
            ),
        ]
        let vm = makeViewModel(budget: budget, expenses: expenses)
        await vm.load(userId: "u1")

        #expect(vm.budgetProgress == 0.7)
    }

    @Test("Delete budget clears local state")
    func deleteBudget() async {
        var deleteCalled = false
        let budget = BudgetData(
            overall: 1000,
            categories: ["food": 400, "transport": 600],
            currency: "USD"
        )
        let expenses = [
            Expense(
                id: "e1", userId: "u1", note: "Lunch",
                category: "food", amount: 50, currency: "USD",
                date: Date(), month: "2025-03", type: .expense
            ),
        ]
        let vm = makeViewModel(
            budget: budget,
            expenses: expenses,
            deleteBudgetHandler: { _, _ in deleteCalled = true }
        )
        await vm.load(userId: "u1")

        #expect(vm.budget != nil)
        #expect(vm.totalSpent == 50)

        let success = await vm.deleteBudget(userId: "u1")
        #expect(success == true)
        #expect(deleteCalled == true)
        #expect(vm.budget == nil)
        #expect(vm.totalSpent == 0)
        #expect(vm.spentByCategory.isEmpty)
        #expect(vm.isEditing == false)
    }
}
