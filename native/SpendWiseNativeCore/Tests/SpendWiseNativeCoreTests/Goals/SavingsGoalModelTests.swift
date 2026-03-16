import Foundation
import Testing
@testable import SpendWiseNativeCore

@Suite("SavingsGoal Model")
struct SavingsGoalModelTests {

    // MARK: - Progress

    @Test("Progress is 0 when nothing saved")
    func progressZeroWhenNothingSaved() {
        let goal = SavingsGoal(userId: "u1", name: "Test", targetAmount: 1000, currentSaved: 0)
        #expect(goal.progress == 0)
    }

    @Test("Progress is 0.5 when half saved")
    func progressHalfway() {
        let goal = SavingsGoal(userId: "u1", name: "Test", targetAmount: 1000, currentSaved: 500)
        #expect(goal.progress == 0.5)
    }

    @Test("Progress is clamped to 1.0 when over-saved")
    func progressClampedAtOne() {
        let goal = SavingsGoal(userId: "u1", name: "Test", targetAmount: 1000, currentSaved: 1500)
        #expect(goal.progress == 1.0)
    }

    @Test("Progress is 0 when targetAmount is zero")
    func progressZeroWhenTargetZero() {
        let goal = SavingsGoal(userId: "u1", name: "Test", targetAmount: 0, currentSaved: 100)
        #expect(goal.progress == 0)
    }

    @Test("Progress is 0 when targetAmount is negative")
    func progressZeroWhenTargetNegative() {
        let goal = SavingsGoal(userId: "u1", name: "Test", targetAmount: -100, currentSaved: 50)
        #expect(goal.progress == 0)
    }

    @Test("Progress handles small precise decimals")
    func progressPrecision() {
        let goal = SavingsGoal(userId: "u1", name: "Test", targetAmount: Decimal(string: "3.33")!, currentSaved: Decimal(string: "1.11")!)
        let expected = 1.11 / 3.33
        #expect(abs(goal.progress - expected) < 0.001)
    }

    // MARK: - Remaining Amount

    @Test("Remaining amount is target minus saved")
    func remainingAmountBasic() {
        let goal = SavingsGoal(userId: "u1", name: "Test", targetAmount: 1000, currentSaved: 400)
        #expect(goal.remainingAmount == 600)
    }

    @Test("Remaining amount is zero when fully saved")
    func remainingAmountZeroWhenComplete() {
        let goal = SavingsGoal(userId: "u1", name: "Test", targetAmount: 1000, currentSaved: 1000)
        #expect(goal.remainingAmount == .zero)
    }

    @Test("Remaining amount is zero when over-saved, not negative")
    func remainingAmountClampedAtZero() {
        let goal = SavingsGoal(userId: "u1", name: "Test", targetAmount: 1000, currentSaved: 1500)
        #expect(goal.remainingAmount == .zero)
    }

    // MARK: - isCompleted

    @Test("isCompleted is false when under target")
    func notCompletedWhenUnder() {
        let goal = SavingsGoal(userId: "u1", name: "Test", targetAmount: 1000, currentSaved: 999)
        #expect(goal.isCompleted == false)
    }

    @Test("isCompleted is true when exactly at target")
    func completedWhenExact() {
        let goal = SavingsGoal(userId: "u1", name: "Test", targetAmount: 1000, currentSaved: 1000)
        #expect(goal.isCompleted == true)
    }

    @Test("isCompleted is true when over target")
    func completedWhenOver() {
        let goal = SavingsGoal(userId: "u1", name: "Test", targetAmount: 1000, currentSaved: 1200)
        #expect(goal.isCompleted == true)
    }

    // MARK: - Defaults

    @Test("Default values are correct")
    func defaultValues() {
        let goal = SavingsGoal(userId: "u1", name: "Test", targetAmount: 500)
        #expect(goal.currentSaved == .zero)
        #expect(goal.deadline == nil)
        #expect(goal.icon == "star.fill")
        #expect(goal.isActive == true)
        #expect(!goal.id.isEmpty)
    }

    @Test("Equatable compares all fields")
    func equatable() {
        let date = Date(timeIntervalSince1970: 1_000_000)
        let a = SavingsGoal(id: "g1", userId: "u1", name: "Goal", targetAmount: 100, currentSaved: 50, icon: "star.fill", createdAt: date)
        let b = SavingsGoal(id: "g1", userId: "u1", name: "Goal", targetAmount: 100, currentSaved: 50, icon: "star.fill", createdAt: date)
        #expect(a == b)

        let c = SavingsGoal(id: "g1", userId: "u1", name: "Different", targetAmount: 100, currentSaved: 50, icon: "star.fill", createdAt: date)
        #expect(a != c)
    }

    // MARK: - Savings Pace (requiredPerDay / requiredPerMonth)

    @Test("requiredPerDay is nil when no deadline")
    func requiredPerDayNilWithoutDeadline() {
        let goal = SavingsGoal(userId: "u1", name: "Test", targetAmount: 1000, currentSaved: 200, deadline: nil)
        #expect(goal.requiredPerDay == nil)
        #expect(goal.requiredPerMonth == nil)
    }

    @Test("requiredPerDay is nil when goal is completed")
    func requiredPerDayNilWhenCompleted() {
        let deadline = Calendar.current.date(byAdding: .day, value: 30, to: Date())!
        let goal = SavingsGoal(userId: "u1", name: "Test", targetAmount: 1000, currentSaved: 1000, deadline: deadline)
        #expect(goal.requiredPerDay == nil)
    }

    @Test("requiredPerDay is nil when deadline is in the past")
    func requiredPerDayNilWhenPastDeadline() {
        let pastDeadline = Calendar.current.date(byAdding: .day, value: -5, to: Date())!
        let goal = SavingsGoal(userId: "u1", name: "Test", targetAmount: 1000, currentSaved: 200, deadline: pastDeadline)
        #expect(goal.requiredPerDay == nil)
    }

    @Test("requiredPerDay calculates correctly for future deadline")
    func requiredPerDayCalculation() {
        // Use a fixed future date far enough that the day boundary doesn't cause off-by-one
        let deadline = Calendar.current.date(byAdding: .day, value: 100, to: Date())!
        let goal = SavingsGoal(userId: "u1", name: "Test", targetAmount: 1000, currentSaved: 0, deadline: deadline)

        let perDay = goal.requiredPerDay!
        let days = goal.daysRemaining!
        // requiredPerDay = remainingAmount / daysRemaining
        #expect(perDay == Decimal(1000) / Decimal(days))
    }

    @Test("requiredPerMonth is requiredPerDay times 30")
    func requiredPerMonthCalculation() {
        let deadline = Calendar.current.date(byAdding: .day, value: 100, to: Date())!
        let goal = SavingsGoal(userId: "u1", name: "Test", targetAmount: 1000, currentSaved: 0, deadline: deadline)

        let perMonth = goal.requiredPerMonth!
        let perDay = goal.requiredPerDay!
        #expect(perMonth == perDay * 30)
    }

    @Test("requiredPerDay accounts for already saved amount")
    func requiredPerDayAccountsForSaved() {
        let deadline = Calendar.current.date(byAdding: .day, value: 50, to: Date())!
        let goal = SavingsGoal(userId: "u1", name: "Test", targetAmount: 1000, currentSaved: 500, deadline: deadline)

        let perDay = goal.requiredPerDay!
        let days = goal.daysRemaining!
        // remaining = 500, divided by days
        #expect(perDay == Decimal(500) / Decimal(days))
    }

    @Test("daysRemaining returns correct count")
    func daysRemainingCalculation() {
        let deadline = Calendar.current.date(byAdding: .day, value: 45, to: Date())!
        let goal = SavingsGoal(userId: "u1", name: "Test", targetAmount: 1000, deadline: deadline)
        // Could be 44 or 45 depending on time-of-day
        #expect(goal.daysRemaining! >= 44)
        #expect(goal.daysRemaining! <= 45)
    }

    @Test("daysRemaining is nil without deadline")
    func daysRemainingNilWithoutDeadline() {
        let goal = SavingsGoal(userId: "u1", name: "Test", targetAmount: 1000)
        #expect(goal.daysRemaining == nil)
    }

    @Test("daysRemaining is 0 for past deadline")
    func daysRemainingZeroForPastDeadline() {
        let pastDeadline = Calendar.current.date(byAdding: .day, value: -10, to: Date())!
        let goal = SavingsGoal(userId: "u1", name: "Test", targetAmount: 1000, deadline: pastDeadline)
        #expect(goal.daysRemaining == 0)
    }
}
