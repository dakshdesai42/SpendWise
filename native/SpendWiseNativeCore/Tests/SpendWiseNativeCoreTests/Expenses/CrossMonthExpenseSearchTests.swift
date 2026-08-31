import Foundation
import Testing
@testable import SpendWiseNativeCore

/// Tests for cross-month search: when a parsed date range falls outside the
/// displayed month, the view model should fetch the needed month(s) from the
/// backend, merge them into the search results, keep the month-scoped summary
/// intact, and stay safely bounded for unbounded ranges like "before March".
@MainActor
struct CrossMonthExpenseSearchTests {
    private var calendar: Calendar {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(secondsFromGMT: 0)!
        cal.firstWeekday = 1
        return cal
    }

    private func makeDate(_ year: Int, _ month: Int, _ day: Int) -> Date {
        calendar.date(from: DateComponents(year: year, month: month, day: day))!
    }

    private func expense(
        id: String,
        note: String,
        category: String = "food",
        amount: Decimal,
        date: Date,
        type: EntryType = .expense
    ) -> Expense {
        Expense(
            id: id,
            userId: "u1",
            note: note,
            category: category,
            amount: amount,
            currency: "USD",
            date: date,
            month: MonthKeyFormatter.monthKey(for: date, calendar: calendar),
            type: type
        ).withResolvedMerchantIdentity()
    }

    /// Records every month requested from the backend so tests can assert which
    /// months were (and were not) fetched.
    private actor MonthRequestRecorder {
        private(set) var requests: [String] = []
        private let data: [String: [Expense]]

        init(data: [String: [Expense]]) { self.data = data }

        func fetch(month: String) -> [Expense] {
            requests.append(month)
            return data[month, default: []]
        }

        func count(for month: String) -> Int {
            requests.filter { $0 == month }.count
        }
    }

    private func makeService(_ data: [String: [Expense]]) -> (ExpensesServiceStub, MonthRequestRecorder) {
        let recorder = MonthRequestRecorder(data: data)
        let service = ExpensesServiceStub(expensesHandler: { userId, month in
            await recorder.fetch(month: month).filter { $0.userId == userId }
        })
        return (service, recorder)
    }

    private func makeViewModel(
        month: String,
        service: ExpensesServiceStub,
        lookback: Int = 24,
        lookahead: Int = 12
    ) -> ExpensesFeatureViewModel {
        ExpensesFeatureViewModel(
            month: month,
            expensesService: service,
            recurringService: RecurringServiceStub(recurringRulesHandler: { _ in [] }),
            upcomingBillsCalculator: UpcomingBillsCalculator(calendar: calendar),
            calendar: calendar,
            offlineQueue: OfflineExpenseMutationQueue(
                userDefaults: .standard, storageKey: UUID().uuidString
            ),
            maxCrossMonthLookback: lookback,
            maxCrossMonthLookahead: lookahead)
    }

    /// Lets the scheduled main-actor cross-month fetch run to completion.
    private func drainCrossMonthFetch(_ viewModel: ExpensesFeatureViewModel) async {
        for _ in 0..<1000 {
            if !viewModel.isSearchingOtherMonths { break }
            await Task.yield()
        }
        await Task.yield()
    }

    // MARK: - Fetch + merge

    @Test
    func crossMonthSearchFetchesAndMergesOtherMonth() async {
        let (service, recorder) = makeService([
            "2026-06": [
                expense(id: "jun1", note: "Costco", amount: Decimal(string: "40")!, date: makeDate(2026, 6, 5))
            ],
            "2026-03": [
                expense(id: "mar1", note: "Whole Foods", amount: Decimal(string: "55")!, date: makeDate(2026, 3, 12)),
                expense(id: "mar2", note: "Rent", category: "rent", amount: Decimal(string: "900")!, date: makeDate(2026, 3, 1))
            ]
        ])
        let viewModel = makeViewModel(month: "2026-06", service: service)

        await viewModel.load(userId: "u1", referenceDate: makeDate(2026, 6, 13))
        #expect(viewModel.filteredExpenses.count == 1)
        #expect(!viewModel.searchSpansOtherMonths)

        viewModel.searchQuery = "march 2026"
        #expect(viewModel.searchSpansOtherMonths)

        await drainCrossMonthFetch(viewModel)

        // Both March entries are now merged into the results; the June entry is
        // excluded because it falls outside the March date range.
        #expect(viewModel.filteredExpenses.count == 2)
        #expect(Set(viewModel.filteredExpenses.map(\.id)) == ["mar1", "mar2"])
        #expect(viewModel.otherMonthsInResults == 1)
        #expect(!viewModel.isSearchingOtherMonths)
        #expect(await recorder.count(for: "2026-03") == 1)
    }

    @Test
    func summaryRemainsMonthScopedDuringCrossMonthSearch() async {
        let (service, _) = makeService([
            "2026-06": [
                expense(id: "jun1", note: "Costco", amount: Decimal(string: "40")!, date: makeDate(2026, 6, 5))
            ],
            "2026-03": [
                expense(id: "mar1", note: "Rent", category: "rent", amount: Decimal(string: "900")!, date: makeDate(2026, 3, 1))
            ]
        ])
        let viewModel = makeViewModel(month: "2026-06", service: service)
        await viewModel.load(userId: "u1", referenceDate: makeDate(2026, 6, 13))

        viewModel.searchQuery = "march 2026"
        await drainCrossMonthFetch(viewModel)

        // Results show March, but the hero summary still reflects only the
        // displayed (June) month — it must not absorb the fetched month.
        #expect(viewModel.filteredExpenses.map(\.id) == ["mar1"])
        #expect(viewModel.summary.totalSpent == Decimal(string: "40")!)
        #expect(viewModel.summary.transactionCount == 1)
        #expect(viewModel.expenses.allSatisfy { $0.month == "2026-06" })
    }

    // MARK: - No fetch cases

    @Test
    func currentMonthOnlySearchDoesNotFetchOtherMonths() async {
        let (service, recorder) = makeService([
            "2026-06": [
                expense(id: "jun1", note: "Costco", amount: Decimal(string: "40")!, date: makeDate(2026, 6, 5))
            ]
        ])
        let viewModel = makeViewModel(month: "2026-06", service: service)
        await viewModel.load(userId: "u1", referenceDate: makeDate(2026, 6, 13))

        viewModel.searchQuery = "june 2026"
        await drainCrossMonthFetch(viewModel)

        #expect(!viewModel.searchSpansOtherMonths)
        // Only the initial load touched the backend; no extra months requested.
        #expect(await recorder.requests == ["2026-06"])
    }

    @Test
    func noDateRangeSearchDoesNotFetchOtherMonths() async {
        let (service, recorder) = makeService([
            "2026-06": [
                expense(id: "jun1", note: "Costco", amount: Decimal(string: "40")!, date: makeDate(2026, 6, 5))
            ]
        ])
        let viewModel = makeViewModel(month: "2026-06", service: service)
        await viewModel.load(userId: "u1", referenceDate: makeDate(2026, 6, 13))

        // A plain merchant term carries no date range, so nothing should be fetched
        // beyond the displayed month.
        viewModel.searchQuery = "costco"
        await drainCrossMonthFetch(viewModel)

        #expect(!viewModel.searchSpansOtherMonths)
        #expect(await recorder.requests == ["2026-06"])
    }

    @Test
    func boundsPreventOutOfWindowFetch() async {
        let (service, recorder) = makeService([
            "2026-06": [
                expense(id: "jun1", note: "Costco", amount: Decimal(string: "40")!, date: makeDate(2026, 6, 5))
            ],
            "2026-03": [
                expense(id: "mar1", note: "Rent", category: "rent", amount: Decimal(string: "900")!, date: makeDate(2026, 3, 1))
            ]
        ])
        // Look-back of 1 month means March (3 months back) is out of window.
        let viewModel = makeViewModel(month: "2026-06", service: service, lookback: 1, lookahead: 0)
        await viewModel.load(userId: "u1", referenceDate: makeDate(2026, 6, 13))

        viewModel.searchQuery = "march 2026"
        await drainCrossMonthFetch(viewModel)

        #expect(!viewModel.searchSpansOtherMonths)
        #expect(await recorder.count(for: "2026-03") == 0)
        #expect(viewModel.filteredExpenses.isEmpty)
    }

    // MARK: - Bounded enumeration

    @Test
    func monthsIntersectingClampsUnboundedBeforeRange() async {
        let (service, _) = makeService(["2026-06": []])
        let viewModel = makeViewModel(month: "2026-06", service: service, lookback: 24, lookahead: 12)
        await viewModel.load(userId: "u1", referenceDate: makeDate(2026, 6, 13))

        // "before march 2025" => (.distantPast, 2025-03-01)
        let parsed = NaturalLanguageExpenseSearch.parse(
            "before march 2025",
            calendar: calendar,
            referenceDate: makeDate(2026, 6, 13)
        )
        let range = parsed.dateRange!
        let months = viewModel.monthsIntersecting(range)

        // Clamped to (referenceMonth - 24) = 2024-06 .. up to 2025-02 inclusive.
        #expect(months.first == "2024-06")
        #expect(months.last == "2025-02")
        #expect(months.count == 9)
    }

    @Test
    func monthsIntersectingClampsUnboundedAfterRange() async {
        let (service, _) = makeService(["2026-06": []])
        let viewModel = makeViewModel(month: "2026-06", service: service, lookback: 24, lookahead: 12)
        await viewModel.load(userId: "u1", referenceDate: makeDate(2026, 6, 13))

        // "after january 2026" => (2026-02-01, .distantFuture)
        let parsed = NaturalLanguageExpenseSearch.parse(
            "after january 2026",
            calendar: calendar,
            referenceDate: makeDate(2026, 6, 13)
        )
        let range = parsed.dateRange!
        let months = viewModel.monthsIntersecting(range)

        // Starts the month after January and is clamped to referenceMonth + 12.
        #expect(months.first == "2026-02")
        #expect(months.last == "2027-06")
        #expect(months.allSatisfy { $0 <= "2027-06" })
    }

    // MARK: - Reset behavior

    @Test
    func crossMonthCacheResetsOnMonthChange() async {
        let (service, recorder) = makeService([
            "2026-06": [],
            "2026-05": [],
            "2026-03": [
                expense(id: "mar1", note: "Rent", category: "rent", amount: Decimal(string: "900")!, date: makeDate(2026, 3, 1))
            ]
        ])
        let viewModel = makeViewModel(month: "2026-06", service: service)
        await viewModel.load(userId: "u1", referenceDate: makeDate(2026, 6, 13))

        viewModel.searchQuery = "march 2026"
        await drainCrossMonthFetch(viewModel)
        #expect(await recorder.count(for: "2026-03") == 1)
        #expect(viewModel.filteredExpenses.map(\.id) == ["mar1"])

        // Switching the displayed month must invalidate the cached cross-month
        // results; the still-active query re-fetches March against the new month.
        await viewModel.load(userId: "u1", month: "2026-05", referenceDate: makeDate(2026, 6, 13))
        await drainCrossMonthFetch(viewModel)
        #expect(await recorder.count(for: "2026-03") == 2)
        #expect(viewModel.filteredExpenses.map(\.id) == ["mar1"])
    }

    @Test
    func clearingSearchResetsCrossMonthState() async {
        let (service, _) = makeService([
            "2026-06": [
                expense(id: "jun1", note: "Costco", amount: Decimal(string: "40")!, date: makeDate(2026, 6, 5))
            ],
            "2026-03": [
                expense(id: "mar1", note: "Rent", category: "rent", amount: Decimal(string: "900")!, date: makeDate(2026, 3, 1))
            ]
        ])
        let viewModel = makeViewModel(month: "2026-06", service: service)
        await viewModel.load(userId: "u1", referenceDate: makeDate(2026, 6, 13))

        viewModel.searchQuery = "march 2026"
        await drainCrossMonthFetch(viewModel)
        #expect(viewModel.searchSpansOtherMonths)

        viewModel.clearSearchFilters()
        await drainCrossMonthFetch(viewModel)

        #expect(!viewModel.searchSpansOtherMonths)
        #expect(!viewModel.isSearchingOtherMonths)
        #expect(viewModel.otherMonthsInResults == 0)
        // Back to the displayed month's own entries.
        #expect(viewModel.filteredExpenses.map(\.id) == ["jun1"])
    }
}
