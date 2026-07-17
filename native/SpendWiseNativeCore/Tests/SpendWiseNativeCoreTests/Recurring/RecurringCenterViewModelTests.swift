import Testing
import Foundation
@testable import SpendWiseNativeCore

@MainActor
@Suite("RecurringCenterViewModel")
struct RecurringCenterViewModelTests {

    // MARK: - Helpers

    private static func makeRule(
        id: String = "r1",
        note: String = "Netflix",
        amount: Decimal = 15.99,
        category: String = "subscription",
        frequency: RecurringFrequency = .monthly,
        startDate: Date = Date(),
        isActive: Bool = true
    ) -> RecurringRule {
        RecurringRule(
            id: id,
            userId: "u1",
            note: note,
            amount: amount,
            category: category,
            currency: "USD",
            frequency: frequency,
            startDate: startDate,
            isActive: isActive,
            createdAt: Date()
        )
    }

    private static func makeStub(
        rules: [RecurringRule] = []
    ) -> RecurringServiceWithSkipsStub {
        RecurringServiceWithSkipsStub(
            recurringRulesHandler: { _ in rules }
        )
    }

    // MARK: - Load

    @Test("load populates rules and upcoming bills")
    func testLoadPopulatesRulesAndBills() async {
        let tomorrow = Calendar.current.date(byAdding: .day, value: 1, to: Date())!
        let rule = Self.makeRule(startDate: tomorrow)
        let stub = Self.makeStub(rules: [rule])
        let vm = RecurringCenterViewModel(recurringService: stub)

        await vm.load(userId: "u1")

        #expect(vm.recurringRules.count == 1)
        #expect(vm.recurringRules.first?.id == "r1")
        #expect(!vm.upcomingBills.isEmpty)
    }

    // MARK: - Active / Paused partitioning

    @Test("active and paused rules are partitioned correctly")
    func testActiveAndPausedPartitioning() async {
        let active = Self.makeRule(id: "a1", isActive: true)
        let paused = Self.makeRule(id: "p1", isActive: false)
        let stub = Self.makeStub(rules: [active, paused])
        let vm = RecurringCenterViewModel(recurringService: stub)

        await vm.load(userId: "u1")

        #expect(vm.activeRules.count == 1)
        #expect(vm.activeRules.first?.id == "a1")
        #expect(vm.pausedRules.count == 1)
        #expect(vm.pausedRules.first?.id == "p1")
    }

    // MARK: - Due this week

    @Test("dueThisWeek filters bills within 7 days")
    func testDueThisWeekFiltering() async {
        let tomorrow = Calendar.current.date(byAdding: .day, value: 1, to: Date())!
        let farAway = Calendar.current.date(byAdding: .day, value: 20, to: Date())!
        let soonRule = Self.makeRule(id: "soon", amount: 10, startDate: tomorrow)
        let laterRule = Self.makeRule(id: "later", amount: 20, startDate: farAway)
        let stub = Self.makeStub(rules: [soonRule, laterRule])
        let vm = RecurringCenterViewModel(recurringService: stub)

        await vm.load(userId: "u1")

        #expect(vm.dueThisWeek.contains { $0.recurringRuleId == "soon" })
        #expect(!vm.dueThisWeek.contains { $0.recurringRuleId == "later" })
        #expect(vm.dueThisWeekTotal == 10)
    }

    // MARK: - Monthly recurring total

    @Test("monthlyRecurringTotal normalizes frequencies")
    func testMonthlyRecurringTotal() async {
        let daily = Self.makeRule(id: "d", amount: 1, frequency: .daily)
        let weekly = Self.makeRule(id: "w", amount: 10, frequency: .weekly)
        let monthly = Self.makeRule(id: "m", amount: 100, frequency: .monthly)
        let yearly = Self.makeRule(id: "y", amount: 1200, frequency: .yearly)
        let stub = Self.makeStub(rules: [daily, weekly, monthly, yearly])
        let vm = RecurringCenterViewModel(recurringService: stub)

        await vm.load(userId: "u1")

        // daily×30 = 30, weekly×4.33 = 43.3, monthly = 100, yearly/12 = 100
        let expected: Decimal = 30 + Decimal(string: "43.3")! + 100 + 100
        #expect(vm.monthlyRecurringTotal == expected)
    }

    // MARK: - Create

    @Test("createRule calls service and updates local state")
    func testCreateRuleCallsServiceAndUpdatesLocal() async {
        var createdRule: RecurringRule?
        var stub = Self.makeStub(rules: [])
        stub.createRecurringRuleHandler = { _, rule in
            createdRule = rule
        }
        let vm = RecurringCenterViewModel(recurringService: stub)
        await vm.load(userId: "u1")

        let draft = RecurringRuleDraft(
            note: "Gym",
            amount: 50,
            category: "health",
            currency: "USD",
            frequency: .monthly,
            startDate: Date()
        )
        let success = await vm.createRule(userId: "u1", draft: draft)

        #expect(success)
        #expect(vm.recurringRules.count == 1) // landed immediately
        await Self.settleBackgroundTasks()
        #expect(createdRule != nil) // confirmed in the background
        #expect(vm.recurringRules.count == 1)
        #expect(vm.recurringRules.first?.note == "Gym")
    }

    // MARK: - Update

    @Test("updateRule modifies rule in place")
    func testUpdateRuleModifiesInPlace() async {
        let rule = Self.makeRule(note: "Old Name")
        var stub = Self.makeStub(rules: [rule])
        stub.updateRecurringRuleHandler = { _, _ in }
        let vm = RecurringCenterViewModel(recurringService: stub)
        await vm.load(userId: "u1")

        let draft = RecurringRuleDraft(
            note: "New Name",
            amount: 25,
            category: "subscription",
            currency: "USD",
            frequency: .monthly,
            startDate: Date()
        )
        let success = await vm.updateRule(userId: "u1", ruleId: "r1", draft: draft)

        #expect(success)
        #expect(vm.recurringRules.first?.note == "New Name")
        #expect(vm.recurringRules.first?.amount == 25)
    }

    // MARK: - Delete

    @Test("deleteRule removes from local state")
    func testDeleteRuleRemovesFromLocal() async {
        let rule = Self.makeRule()
        var stub = Self.makeStub(rules: [rule])
        stub.deleteRecurringRuleHandler = { _, _ in }
        let vm = RecurringCenterViewModel(recurringService: stub)
        await vm.load(userId: "u1")

        #expect(vm.recurringRules.count == 1)

        let success = await vm.deleteRule(userId: "u1", ruleId: "r1")

        #expect(success)
        #expect(vm.recurringRules.isEmpty)
    }

    // MARK: - Toggle active

    @Test("toggleRuleActive flips isActive state")
    func testToggleActiveFlipsState() async {
        let rule = Self.makeRule(isActive: true)
        var stub = Self.makeStub(rules: [rule])
        stub.setRecurringRuleActiveHandler = { _, _, _ in }
        let vm = RecurringCenterViewModel(recurringService: stub)
        await vm.load(userId: "u1")

        #expect(vm.recurringRules.first?.isActive == true)

        let success = await vm.toggleRuleActive(userId: "u1", ruleId: "r1")

        #expect(success)
        #expect(vm.recurringRules.first?.isActive == false)
    }

    // MARK: - Mark paid reloads

    @Test("markBillPaid calls service and reloads bills")
    func testMarkBillPaidReloads() async {
        let tomorrow = Calendar.current.date(byAdding: .day, value: 1, to: Date())!
        let rule = Self.makeRule(startDate: tomorrow)
        var markPaidCalled = false
        var stub = Self.makeStub(rules: [rule])
        stub.markOccurrencePaidHandler = { _, _ in markPaidCalled = true }
        let vm = RecurringCenterViewModel(recurringService: stub)
        await vm.load(userId: "u1")

        guard let bill = vm.upcomingBills.first else {
            Issue.record("Expected at least one upcoming bill")
            return
        }

        await vm.markBillPaid(bill: bill)

        // The bill leaves "upcoming" immediately; the service confirms behind.
        await Self.settleBackgroundTasks()
        #expect(markPaidCalled)
    }

    // MARK: - Skip reloads

    @Test("skipBill calls service and reloads bills")
    func testSkipBillReloads() async {
        let tomorrow = Calendar.current.date(byAdding: .day, value: 1, to: Date())!
        let rule = Self.makeRule(startDate: tomorrow)
        var skipCalled = false
        var stub = Self.makeStub(rules: [rule])
        stub.skipOccurrenceHandler = { _, _, _ in skipCalled = true }
        let vm = RecurringCenterViewModel(recurringService: stub)
        await vm.load(userId: "u1")

        guard let bill = vm.upcomingBills.first else {
            Issue.record("Expected at least one upcoming bill")
            return
        }

        await vm.skipBill(bill: bill)

        await Self.settleBackgroundTasks()
        #expect(skipCalled)
    }

    /// Lets fire-and-forget confirm tasks run to completion.
    static func settleBackgroundTasks() async {
        for _ in 0..<20 { await Task.yield() }
        try? await Task.sleep(nanoseconds: 50_000_000)
    }

    @Test("load preserves skipped bills when skipped-state refresh fails")
    func testLoadPreservesSkippedBillsOnSkippedStateFailure() async {
        let tomorrow = Calendar.current.date(byAdding: .day, value: 1, to: Date())!
        let rule = Self.makeRule(startDate: tomorrow)
        let skippedKey = "\(rule.id):\(DayKeyFormatter.dayKey(for: tomorrow))"
        var skippedKeysResult: Result<Set<String>, Error> = .success([skippedKey])
        var stub = Self.makeStub(rules: [rule])
        stub.skippedKeysHandler = { _, _, _ in
            try skippedKeysResult.get()
        }
        let vm = RecurringCenterViewModel(recurringService: stub)

        await vm.load(userId: "u1", referenceDate: Date(), daysAhead: 30)
        #expect(vm.upcomingBills.isEmpty)

        skippedKeysResult = .failure(StubError.forced)
        await vm.load(userId: "u1", referenceDate: Date(), daysAhead: 30)

        #expect(vm.upcomingBills.isEmpty)
        #expect(vm.errorMessage != nil)
    }

    // MARK: - Active bills count

    @Test("activeBillsCount reflects active rules")
    func testActiveBillsCount() async {
        let a1 = Self.makeRule(id: "a1", isActive: true)
        let a2 = Self.makeRule(id: "a2", isActive: true)
        let p1 = Self.makeRule(id: "p1", isActive: false)
        let stub = Self.makeStub(rules: [a1, a2, p1])
        let vm = RecurringCenterViewModel(recurringService: stub)

        await vm.load(userId: "u1")

        #expect(vm.activeBillsCount == 2)
    }
}
