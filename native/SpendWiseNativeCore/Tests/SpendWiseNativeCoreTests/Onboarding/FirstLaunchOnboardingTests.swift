import Foundation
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

    @Test("each goal exposes only its own conditional answers")
    func followUpsStayWithTheirGoal() {
        for goal in OnboardingGoal.allCases {
            #expect(!goal.followUpChoices.isEmpty)
            #expect(goal.followUpChoices.allSatisfy { $0.goal == goal })
        }

        let allVisibleChoices = OnboardingGoal.allCases.flatMap(\.followUpChoices)
        #expect(Set(allVisibleChoices) == Set(OnboardingFollowUpChoice.allCases))
    }

    @Test("changing the main goal clears an incompatible follow-up")
    func changingGoalClearsFollowUp() {
        var personalization = OnboardingPersonalization(
            goal: .stayWithinLimit,
            followUp: .categoryLimits,
            addMethod: .naturalLanguage
        )

        personalization.selectGoal(.splitCosts)

        #expect(personalization.goal == .splitCosts)
        #expect(personalization.followUp == nil)
        #expect(personalization.requiredDecisionCount == 2)
    }

    @Test("the first destination reflects the user's useful next action")
    func destinationUsesPersonalization() {
        let bankFirst = OnboardingPersonalization(
            goal: .stayWithinLimit,
            followUp: .oneMonthlyLimit,
            addMethod: .connectBank
        )
        #expect(bankFirst.recommendedDestination == .bankConnections)

        let splitFirst = OnboardingPersonalization(
            goal: .splitCosts,
            followUp: .friends,
            addMethod: .naturalLanguage
        )
        #expect(splitFirst.recommendedDestination == .split)

        let naturalTracking = OnboardingPersonalization(
            goal: .understandSpending,
            followUp: .dailyInsights,
            addMethod: .naturalLanguage
        )
        #expect(naturalTracking.recommendedDestination == .expenseComposer)

        var currencyChange = splitFirst
        currencyChange.currencyChoice = .change
        #expect(currencyChange.recommendedDestination == .currencySettings)
    }

    @Test("personalization is persisted separately for each signed-in user")
    func persistenceIsUserScoped() throws {
        let suiteName = "FirstLaunchOnboardingTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let store = OnboardingPersonalizationStore(userDefaults: defaults)
        let saved = OnboardingPersonalization(
            goal: .rememberBills,
            followUp: .subscriptionsAndBills,
            addMethod: .appleWallet,
            checkIn: .weekly,
            currencyChoice: .useSuggested
        )

        store.save(saved, userId: "user-a")

        #expect(store.load(userId: "user-a") == saved)
        #expect(store.load(userId: "user-b") == nil)
    }
}
