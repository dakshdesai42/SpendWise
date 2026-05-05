import Testing
@testable import SpendWiseNativeCore

@Suite("FirstLaunchOnboarding")
struct FirstLaunchOnboardingTests {
    @Test("nextStep follows the intended setup path")
    func nextStepOrder() {
        let empty = FirstLaunchOnboardingState(
            currencyCode: "",
            hasBudget: false,
            hasExpense: false,
            hasRecurringBill: false
        )

        #expect(empty.nextStep == .currency)

        let currencyReady = FirstLaunchOnboardingState(
            currencyCode: "USD",
            hasBudget: false,
            hasExpense: false,
            hasRecurringBill: false
        )

        #expect(currencyReady.nextStep == .budget)

        let budgetReady = FirstLaunchOnboardingState(
            currencyCode: "USD",
            hasBudget: true,
            hasExpense: false,
            hasRecurringBill: false
        )

        #expect(budgetReady.nextStep == .firstExpense)
    }

    @Test("completion requires all onboarding milestones")
    func completionRequiresAllMilestones() {
        let partial = FirstLaunchOnboardingState(
            currencyCode: "USD",
            hasBudget: true,
            hasExpense: true,
            hasRecurringBill: false
        )

        #expect(partial.completedSteps == 3)
        #expect(!partial.isComplete)

        let complete = FirstLaunchOnboardingState(
            currencyCode: "USD",
            hasBudget: true,
            hasExpense: true,
            hasRecurringBill: true
        )

        #expect(complete.completedSteps == complete.totalSteps)
        #expect(complete.isComplete)
        #expect(complete.nextStep == nil)
    }
}
