import Foundation

public struct SavingsGoal: Identifiable, Equatable, Codable, Sendable {
    public let id: String
    public var userId: String
    public var name: String
    public var targetAmount: Decimal
    public var currentSaved: Decimal
    public var deadline: Date?
    public var icon: String
    public var isActive: Bool
    public var createdAt: Date

    public var progress: Double {
        guard targetAmount > .zero else { return 0 }
        return min(1, NSDecimalNumber(decimal: currentSaved).doubleValue / NSDecimalNumber(decimal: targetAmount).doubleValue)
    }

    public var remainingAmount: Decimal {
        max(.zero, targetAmount - currentSaved)
    }

    public var isCompleted: Bool {
        currentSaved >= targetAmount
    }

    /// Days remaining until deadline, nil if no deadline set.
    public var daysRemaining: Int? {
        guard let deadline else { return nil }
        return max(0, Calendar.current.dateComponents([.day], from: Date(), to: deadline).day ?? 0)
    }

    /// Amount to save per day to hit the deadline, nil if no deadline or already complete.
    public var requiredPerDay: Decimal? {
        guard let days = daysRemaining, days > 0, remainingAmount > .zero else { return nil }
        return remainingAmount / Decimal(days)
    }

    /// Amount to save per month (30-day periods) to hit the deadline, nil if no deadline or already complete.
    public var requiredPerMonth: Decimal? {
        guard let daily = requiredPerDay else { return nil }
        return daily * 30
    }

    public init(
        id: String = UUID().uuidString,
        userId: String,
        name: String,
        targetAmount: Decimal,
        currentSaved: Decimal = .zero,
        deadline: Date? = nil,
        icon: String = "star.fill",
        isActive: Bool = true,
        createdAt: Date = Date()
    ) {
        self.id = id
        self.userId = userId
        self.name = name
        self.targetAmount = targetAmount
        self.currentSaved = currentSaved
        self.deadline = deadline
        self.icon = icon
        self.isActive = isActive
        self.createdAt = createdAt
    }
}
