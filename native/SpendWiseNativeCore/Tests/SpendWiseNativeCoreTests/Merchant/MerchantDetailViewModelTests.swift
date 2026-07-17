import Foundation
import Testing
@testable import SpendWiseNativeCore

@MainActor
struct MerchantDetailViewModelTests {
    private static let now = Date(timeIntervalSince1970: 1_750_000_000) // mid-2025

    private func makeExpense(
        id: String,
        merchant: String,
        amount: Decimal,
        category: String = "food",
        date: Date = now,
        type: EntryType = .expense,
        recurringId: String? = nil
    ) -> Expense {
        Expense(
            id: id, userId: "u1", note: "", merchant: merchant,
            category: category, amount: amount, currency: "USD",
            date: date, type: type, recurringId: recurringId
        )
    }

    @Test
    func aggregatesMatchingTransactionsAcrossMonths() async {
        let currentMonth = MonthKeyFormatter.monthKey(for: Self.now)
        let previousMonth = MonthKeyNavigator.previousMonth(from: currentMonth)!

        let service = ExpensesServiceStub(expensesHandler: { _, month in
            switch month {
            case currentMonth:
                return [
                    self.makeExpense(id: "a", merchant: "Uber", amount: 20),
                    // Statement-style variant must normalize to the same merchant.
                    self.makeExpense(id: "b", merchant: "POS DEBIT UBER *TRIP HELP.UBER.COM 4582", amount: 30, category: "transport"),
                    self.makeExpense(id: "c", merchant: "Starbucks", amount: 99)
                ]
            case previousMonth:
                return [self.makeExpense(id: "d", merchant: "Uber", amount: 50, category: "transport")]
            default:
                return []
            }
        })

        let vm = MerchantDetailViewModel(expensesService: service)
        await vm.load(userId: "u1", merchant: "Uber", monthsBack: 6, now: Self.now)

        #expect(vm.transactionCount == 3)
        #expect(vm.totalSpent == 100)
        #expect(vm.averageAmount > 33 && vm.averageAmount < 34)
        #expect(vm.primaryCategory == "transport")
        #expect(vm.monthlySpend.count == 6)
        #expect(vm.monthlySpend.last?.total == 50)   // current month: 20 + 30
        // Oldest-first ordering: last entry is the current month.
        #expect(vm.monthlySpend.last?.month == currentMonth)
        #expect(vm.errorMessage == nil)
    }

    @Test
    func excludesIncomeAndOtherMerchants() async {
        let service = ExpensesServiceStub(expensesHandler: { _, _ in
            [
                self.makeExpense(id: "a", merchant: "Uber", amount: 20),
                self.makeExpense(id: "b", merchant: "Uber", amount: 500, type: .income),
                self.makeExpense(id: "c", merchant: "Starbucks", amount: 10)
            ]
        })

        let vm = MerchantDetailViewModel(expensesService: service)
        await vm.load(userId: "u1", merchant: "Uber", monthsBack: 1, now: Self.now)

        #expect(vm.transactionCount == 1)
        #expect(vm.totalSpent == 20)
    }

    @Test
    func flagsRecurringWhenAnyTransactionIsLinked() async {
        let service = ExpensesServiceStub(expensesHandler: { _, _ in
            [self.makeExpense(id: "a", merchant: "Netflix", amount: 15, category: "subscription", recurringId: "rule1")]
        })

        let vm = MerchantDetailViewModel(expensesService: service)
        await vm.load(userId: "u1", merchant: "Netflix", monthsBack: 1, now: Self.now)

        #expect(vm.isRecurring)
    }

    @Test
    func sortsTransactionsNewestFirst() async {
        let older = Self.now.addingTimeInterval(-86_400 * 10)
        let service = ExpensesServiceStub(expensesHandler: { _, _ in
            [
                self.makeExpense(id: "old", merchant: "Uber", amount: 10, date: older),
                self.makeExpense(id: "new", merchant: "Uber", amount: 20, date: Self.now)
            ]
        })

        let vm = MerchantDetailViewModel(expensesService: service)
        await vm.load(userId: "u1", merchant: "Uber", monthsBack: 1, now: Self.now)

        #expect(vm.transactions.first?.id == "new")
    }

    @Test
    func emptyHistoryProducesZeroedStats() async {
        let service = ExpensesServiceStub(expensesHandler: { _, _ in [] })

        let vm = MerchantDetailViewModel(expensesService: service)
        await vm.load(userId: "u1", merchant: "Ghost Shop", monthsBack: 3, now: Self.now)

        #expect(vm.transactionCount == 0)
        #expect(vm.totalSpent == 0)
        #expect(vm.averageAmount == 0)
        #expect(!vm.isRecurring)
        #expect(vm.monthlySpend.allSatisfy { $0.total == 0 })
    }
}
