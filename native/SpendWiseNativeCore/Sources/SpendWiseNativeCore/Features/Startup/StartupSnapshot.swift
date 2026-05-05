import Foundation

public struct StartupSnapshot: Equatable, Sendable {
    public let userId: String
    public let profile: UserProfile
    public let month: String
    public let expensesCount: Int
    public let recurringCount: Int
    public let activeGoalsCount: Int
    public let monthlyBudget: Decimal?

    public init(
        userId: String,
        profile: UserProfile,
        month: String,
        expensesCount: Int,
        recurringCount: Int,
        activeGoalsCount: Int,
        monthlyBudget: Decimal?
    ) {
        self.userId = userId
        self.profile = profile
        self.month = month
        self.expensesCount = expensesCount
        self.recurringCount = recurringCount
        self.activeGoalsCount = activeGoalsCount
        self.monthlyBudget = monthlyBudget
    }
}
