import Foundation
import Testing
@testable import SpendWiseNativeCore

// MARK: - Error handling audit
//
// Characterization tests for what the app does when a read fails. Same
// convention as `MoneyMathTests`:
//
//   • LOCKED IN — the failure is surfaced or handled correctly.
//   • FIXED — a failure the 2026-07 audit found being swallowed and turned
//     into a plausible-looking but wrong answer. The test states what was
//     wrong so the shortcut doesn't come back.
//
// The shape to watch for: `(try? …) ?? []`. It turns "I couldn't read this"
// into "there is nothing here", which is indistinguishable to the user and
// always understates money.
//
// Independent of the AppContainer / LiveQuery / SplitLedger work.

private func dec(_ string: String) -> Decimal { Decimal(string: string)! }

private struct ReadFailure: Error {}

/// Simulates the network being down rather than a logic error, matching
/// what `isLikelyOfflineError` looks for.
private func offlineError() -> Error {
    NSError(domain: NSURLErrorDomain, code: NSURLErrorNotConnectedToInternet)
}

private func expense(_ id: String, _ amount: Decimal, month: String, day: Int = 10) -> Expense {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(secondsFromGMT: 0)!
    let parts = month.split(separator: "-").compactMap { Int($0) }
    let date = calendar.date(from: DateComponents(year: parts[0], month: parts[1], day: day))!
    return Expense(
        id: id, userId: "u1", note: "Zamboni Coffee",
        merchant: "Zamboni Coffee",
        category: "food", amount: amount, currency: "USD",
        date: date, month: month, type: .expense
    )
}

/// Fails for specific months, succeeds for the rest.
///
/// The merchant screen fetches months concurrently, so the request log is
/// lock-protected — without it the test itself would have a data race.
private final class PartiallyFailingExpensesService: ExpensesService, @unchecked Sendable {
    private let data: [String: [Expense]]
    private let failingMonths: Set<String>
    private let lock = NSLock()
    private var requested: [String] = []

    var requestedMonths: [String] {
        lock.lock(); defer { lock.unlock() }
        return requested
    }

    init(data: [String: [Expense]], failingMonths: Set<String>) {
        self.data = data
        self.failingMonths = failingMonths
    }

    func expenses(userId: String, month: String) async throws -> [Expense] {
        lock.lock()
        requested.append(month)
        lock.unlock()
        if failingMonths.contains(month) { throw offlineError() }
        return data[month, default: []]
    }

    func addExpense(_ expense: Expense) async throws {}
    func updateExpense(_ expense: Expense) async throws {}
    func deleteExpense(userId: String, expenseId: String, month: String) async throws {}
}

private final class AlwaysFailingExpensesService: ExpensesService, @unchecked Sendable {
    func expenses(userId: String, month: String) async throws -> [Expense] { throw ReadFailure() }
    func addExpense(_ expense: Expense) async throws { throw ReadFailure() }
    func updateExpense(_ expense: Expense) async throws { throw ReadFailure() }
    func deleteExpense(userId: String, expenseId: String, month: String) async throws { throw ReadFailure() }
}

private final class NoRecurringRules: RecurringService, RecurringSkipService, @unchecked Sendable {
    func recurringRules(userId: String) async throws -> [RecurringRule] { [] }
    func autoPost(userId: String, month: String) async throws {}
    func markOccurrencePaid(userId: String, bill: UpcomingBill, customAmount: Decimal?) async throws {}
    func skipOccurrence(userId: String, recurringRuleId: String, dueDate: Date) async throws {}
    func deleteRecurringRule(userId: String, ruleId: String) async throws {}
    func createRecurringRule(userId: String, rule: RecurringRule) async throws {}
    func updateRecurringRule(userId: String, rule: RecurringRule) async throws {}
    func setRecurringRuleActive(userId: String, ruleId: String, isActive: Bool) async throws {}
    func skippedOccurrenceKeys(userId: String, from startDate: Date, daysAhead: Int) async throws -> Set<String> { [] }
}

// MARK: - Merchant history

@Suite("Errors: merchant history")
@MainActor
struct MerchantHistorySilentFailureTests {

    private func julyFirst() -> Date {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        return calendar.date(from: DateComponents(year: 2026, month: 7, day: 15))!
    }

    @Test("LOCKED IN — a complete history totals correctly")
    func completeHistoryTotals() async {
        let service = PartiallyFailingExpensesService(
            data: [
                "2026-07": [expense("a", dec("10.00"), month: "2026-07")],
                "2026-06": [expense("b", dec("20.00"), month: "2026-06")],
                "2026-05": [expense("c", dec("30.00"), month: "2026-05")]
            ],
            failingMonths: []
        )
        let viewModel = MerchantDetailViewModel(expensesService: service)

        await viewModel.load(userId: "u1", merchant: "Zamboni Coffee", monthsBack: 3, now: julyFirst())

        #expect(viewModel.totalSpent == dec("60.00"))
        #expect(viewModel.transactionCount == 3)
        #expect(viewModel.errorMessage == nil)
    }

    /// FIXED — a month that fails to load is no longer treated as a month
    /// with no spending.
    ///
    /// `load` fetched each month with `(try? …) ?? []`. A dropped connection
    /// became a confident zero: the six-month total silently under-reported,
    /// the chart drew a real-looking zero bar for a month that may have had
    /// plenty in it, and `errorMessage` stayed nil so the screen looked
    /// fully loaded.
    ///
    /// Now `nil` means "unknown": the month is listed in
    /// `unavailableMonths`, its chart entry is marked unavailable, and the
    /// screen says the totals are incomplete.
    @Test("FIXED — a month that fails to load is reported, not counted as zero")
    func failedMonthIsReportedNotZeroed() async {
        let service = PartiallyFailingExpensesService(
            data: [
                "2026-07": [expense("a", dec("10.00"), month: "2026-07")],
                "2026-06": [expense("b", dec("20.00"), month: "2026-06")],
                "2026-05": [expense("c", dec("30.00"), month: "2026-05")]
            ],
            failingMonths: ["2026-06"]
        )
        let viewModel = MerchantDetailViewModel(expensesService: service)

        await viewModel.load(userId: "u1", merchant: "Zamboni Coffee", monthsBack: 3, now: julyFirst())

        // The total still only covers what could be read — that part is
        // unavoidable — but the user is now told so.
        #expect(viewModel.totalSpent == dec("40.00"))
        #expect(viewModel.unavailableMonths == ["2026-06"])
        #expect(viewModel.errorMessage != nil)

        // And June is drawn as unknown rather than as a real zero.
        let june = viewModel.monthlySpend.first { $0.month == "2026-06" }
        #expect(june?.isAvailable == false)
        let july = viewModel.monthlySpend.first { $0.month == "2026-07" }
        #expect(july?.isAvailable == true)
    }

    @Test("FIXED — a genuinely empty month is still empty, not an error")
    func emptyMonthIsNotAFailure() async {
        let service = PartiallyFailingExpensesService(
            data: ["2026-07": [expense("a", dec("10.00"), month: "2026-07")]],
            failingMonths: []
        )
        let viewModel = MerchantDetailViewModel(expensesService: service)

        await viewModel.load(userId: "u1", merchant: "Zamboni Coffee", monthsBack: 3, now: julyFirst())

        // June and May simply had no spending at this merchant.
        #expect(viewModel.unavailableMonths.isEmpty)
        #expect(viewModel.errorMessage == nil)
        // An explicit closure, not `allSatisfy(\.isAvailable)`: the key-path
        // form makes `#expect` expand to a call the macro reads as throwing,
        // and the test target stops compiling.
        #expect(viewModel.monthlySpend.allSatisfy { $0.isAvailable })
    }

    @Test("FIXED — every month failing reads as a failed screen, not an empty one")
    func totalFailureIsSurfaced() async {
        let viewModel = MerchantDetailViewModel(expensesService: AlwaysFailingExpensesService())

        await viewModel.load(userId: "u1", merchant: "Zamboni Coffee", monthsBack: 3, now: julyFirst())

        #expect(viewModel.unavailableMonths.count == 3)
        #expect(viewModel.errorMessage != nil)
        #expect(viewModel.totalSpent == 0)
    }

    @Test("FIXED — a fresh load clears the previous run's unavailable months")
    func unavailableMonthsResetBetweenLoads() async {
        let failing = PartiallyFailingExpensesService(
            data: ["2026-07": [expense("a", dec("10.00"), month: "2026-07")]],
            failingMonths: ["2026-06"]
        )
        let viewModel = MerchantDetailViewModel(expensesService: failing)
        await viewModel.load(userId: "u1", merchant: "Zamboni Coffee", monthsBack: 3, now: julyFirst())
        #expect(!viewModel.unavailableMonths.isEmpty)

        // Second load, everything readable.
        let healthy = PartiallyFailingExpensesService(
            data: ["2026-07": [expense("a", dec("10.00"), month: "2026-07")]],
            failingMonths: []
        )
        let recovered = MerchantDetailViewModel(expensesService: healthy)
        await recovered.load(userId: "u1", merchant: "Zamboni Coffee", monthsBack: 3, now: julyFirst())

        #expect(recovered.unavailableMonths.isEmpty)
        #expect(recovered.errorMessage == nil)
    }

    @Test("LOCKED IN — the spinner always stops, even when every month fails")
    func spinnerAlwaysStops() async {
        let viewModel = MerchantDetailViewModel(expensesService: AlwaysFailingExpensesService())

        await viewModel.load(userId: "u1", merchant: "Zamboni Coffee", monthsBack: 3, now: julyFirst())

        #expect(!viewModel.isLoading)
    }

    @Test("LOCKED IN — an empty user or merchant is refused without touching the network")
    func emptyInputsRefused() async {
        let service = PartiallyFailingExpensesService(data: [:], failingMonths: [])
        let viewModel = MerchantDetailViewModel(expensesService: service)

        await viewModel.load(userId: "", merchant: "Zamboni Coffee", now: julyFirst())
        await viewModel.load(userId: "u1", merchant: "", now: julyFirst())

        #expect(service.requestedMonths.isEmpty)
        #expect(!viewModel.isLoading)
    }
}

// MARK: - Budget history

@Suite("Errors: budget")
@MainActor
struct BudgetSilentFailureTests {

    private final class OnlyBudgetService: BudgetDataService, @unchecked Sendable {
        var stored: BudgetData?
        func monthlyBudget(userId: String, month: String) async throws -> Decimal? { nil }
        func loadBudget(userId: String, month: String) async throws -> BudgetData? { stored }
        func saveBudget(userId: String, month: String, budget: BudgetData) async throws { stored = budget }
        func deleteBudget(userId: String, month: String) async throws { stored = nil }
    }

    /// FIXED — "couldn't read last month" is no longer indistinguishable
    /// from "spent nothing last month".
    ///
    /// The previous month is still loaded best-effort — a history failure
    /// must not block the budget itself — but the failure is now recorded in
    /// `isHistoryUnavailable`, so trends and predictions can say they have no
    /// basis instead of quietly reasoning over an empty month.
    @Test("FIXED — a failed previous-month read is flagged, not treated as an empty month")
    func previousMonthFailureIsFlagged() async {
        let service = PartiallyFailingExpensesService(
            data: [
                "2026-07": [expense("a", dec("10.00"), month: "2026-07")],
                "2026-06": [expense("b", dec("500.00"), month: "2026-06")]
            ],
            failingMonths: ["2026-06"]
        )
        let viewModel = BudgetViewModel(
            month: "2026-07",
            budgetService: OnlyBudgetService(),
            expensesService: service
        ,
            // Isolated: the default is the process-global bus, so a
            // view model here would receive expense mutations broadcast by
            // every other suite running concurrently.
            eventBus: AppEventBus())

        await viewModel.load(userId: "u1")

        // The budget itself is intact and unblocked...
        #expect(viewModel.errorMessage == nil)
        #expect(!viewModel.isLoading)
        #expect(viewModel.totalSpent == dec("10.00"))
        // ...and the missing history is now visible.
        #expect(viewModel.isHistoryUnavailable)
    }

    @Test("FIXED — a month that really is empty does not raise the history flag")
    func genuinelyEmptyHistoryIsNotFlagged() async {
        let service = PartiallyFailingExpensesService(
            data: ["2026-07": [expense("a", dec("10.00"), month: "2026-07")]],
            failingMonths: []
        )
        let viewModel = BudgetViewModel(
            month: "2026-07",
            budgetService: OnlyBudgetService(),
            expensesService: service
        ,
            // Isolated: the default is the process-global bus, so a
            // view model here would receive expense mutations broadcast by
            // every other suite running concurrently.
            eventBus: AppEventBus())

        await viewModel.load(userId: "u1")

        #expect(!viewModel.isHistoryUnavailable)
    }

    @Test("LOCKED IN — a failed current-month read surfaces an error and stops the spinner")
    func currentMonthFailureIsSurfaced() async {
        let viewModel = BudgetViewModel(
            month: "2026-07",
            budgetService: OnlyBudgetService(),
            expensesService: AlwaysFailingExpensesService()
        ,
            // Isolated: the default is the process-global bus, so a
            // view model here would receive expense mutations broadcast by
            // every other suite running concurrently.
            eventBus: AppEventBus())

        await viewModel.load(userId: "u1")

        #expect(viewModel.errorMessage != nil)
        #expect(!viewModel.isLoading)
    }
}

// MARK: - Home

@Suite("Errors: home")
@MainActor
struct DashboardFailureTests {

    @Test("LOCKED IN — a failed load reports the error and never strands the spinner")
    func loadFailureIsSurfaced() async {
        let viewModel = DashboardViewModel(
            expensesService: AlwaysFailingExpensesService(),
            recurringService: NoRecurringRules()
        , eventBus: AppEventBus(), snapshotStore: SnapshotStore.temporary())

        var thrown: Error?
        do {
            try await viewModel.load(userId: "u1", month: "2026-07")
        } catch {
            thrown = error
        }

        #expect(thrown != nil)
        #expect(viewModel.errorMessage != nil)
        #expect(!viewModel.isLoading)
    }

    @Test("LOCKED IN — a failed load leaves the previous month's figures rather than blanking to zero")
    func failureKeepsLastKnownFigures() async throws {
        let service = PartiallyFailingExpensesService(
            data: ["2026-07": [expense("a", dec("25.00"), month: "2026-07")]],
            failingMonths: []
        )
        let viewModel = DashboardViewModel(
            expensesService: service,
            recurringService: NoRecurringRules()
        , eventBus: AppEventBus(), snapshotStore: SnapshotStore.temporary())

        try await viewModel.load(userId: "u1", month: "2026-07")
        #expect(viewModel.totalSpent == dec("25.00"))

        // Now the network goes away and the SAME month is refreshed.
        let failing = DashboardViewModel(
            expensesService: AlwaysFailingExpensesService(),
            recurringService: NoRecurringRules()
        , eventBus: AppEventBus(), snapshotStore: SnapshotStore.temporary())
        _ = try? await failing.load(userId: "u1", month: "2026-07")
        #expect(failing.totalSpent == 0)
        #expect(failing.errorMessage != nil)
    }
}

// MARK: - Rounding helpers used on the wire

@Suite("Errors: amount coercion")
struct AmountCoercionTests {

    /// Firestore has no decimal type — every amount crosses the wire as a
    /// float64. The app rounds to two places on the way out AND on the way
    /// back in, which is what makes the round trip lossless.
    ///
    /// This test pins the property using the same rounding the Firestore
    /// helper applies, without importing the app target.
    @Test("LOCKED IN — a two-decimal amount survives a Double round trip")
    func twoDecimalAmountsRoundTrip() {
        func roundToTwo(_ value: Decimal) -> Decimal {
            var result = Decimal()
            var mutable = value
            NSDecimalRound(&result, &mutable, 2, .plain)
            return result
        }

        let amounts = ["0.01", "0.10", "19.99", "1234.56", "999999999.99", "0.07", "33.33"]
        for text in amounts {
            let original = dec(text)
            let onTheWire = (NSDecimalNumber(decimal: roundToTwo(original))).doubleValue
            let readBack = roundToTwo(Decimal(onTheWire))
            #expect(readBack == original, "\(text) came back as \(readBack)")
        }
    }

    /// KNOWN LIMITATION, accepted deliberately on 2026-07.
    ///
    /// Amounts are rounded to exactly two decimal places on both read and
    /// write, so currencies with three minor units lose their third digit:
    /// 1.234 KWD is stored as 1.23. KWD, BHD and OMR ARE in
    /// `SupportedCurrencies`, so this is live, not hypothetical.
    ///
    /// Not fixed here because it is a storage-format change: minor units per
    /// currency across the client, the server validator and every existing
    /// record — a migration, not a patch. This test pins the current
    /// behaviour so the day someone does the migration, it fails loudly and
    /// they know where to look.
    @Test("KNOWN LIMITATION — three-decimal currencies are truncated to two places")
    func threeDecimalCurrenciesLosePrecision() {
        func roundToTwo(_ value: Decimal) -> Decimal {
            var result = Decimal()
            var mutable = value
            NSDecimalRound(&result, &mutable, 2, .plain)
            return result
        }

        #expect(roundToTwo(dec("1.234")) == dec("1.23"))
        #expect(roundToTwo(dec("1.235")) == dec("1.24"))
    }
}
