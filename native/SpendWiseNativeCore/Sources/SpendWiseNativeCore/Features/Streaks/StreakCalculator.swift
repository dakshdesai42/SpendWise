import Foundation

// MARK: - Logging streak
//
// Consecutive days with at least one logged entry — the habit loop that
// makes the data worth having. Pure math over (currentStreak, longestStreak,
// lastLogDate); the caller persists the result to the user doc (the fields
// have lived in the schema since signup — this brings them to life).
//
// Tone rule: streaks CELEBRATE, they never guilt. A broken streak simply
// reads as 0 — no red, no shame copy.

public struct StreakState: Equatable, Sendable {
    public let currentStreak: Int
    public let longestStreak: Int
    public let lastLogDate: Date?

    public init(currentStreak: Int, longestStreak: Int, lastLogDate: Date?) {
        self.currentStreak = currentStreak
        self.longestStreak = longestStreak
        self.lastLogDate = lastLogDate
    }
}

public enum StreakCalculator {
    /// Advances the streak for "an entry was just logged at `now`".
    /// Same day → unchanged; consecutive day → +1; gap (or first ever) → 1.
    public static func advance(
        _ state: StreakState,
        now: Date = Date(),
        calendar: Calendar = .current
    ) -> StreakState {
        let today = calendar.startOfDay(for: now)

        guard let last = state.lastLogDate.map({ calendar.startOfDay(for: $0) }) else {
            return StreakState(
                currentStreak: 1,
                longestStreak: max(1, state.longestStreak),
                lastLogDate: now
            )
        }

        if last == today {
            // Already counted today — just refresh the timestamp.
            return StreakState(
                currentStreak: max(1, state.currentStreak),
                longestStreak: max(state.longestStreak, max(1, state.currentStreak)),
                lastLogDate: now
            )
        }

        let dayGap = calendar.dateComponents([.day], from: last, to: today).day ?? Int.max
        let next = dayGap == 1 ? state.currentStreak + 1 : 1
        return StreakState(
            currentStreak: next,
            longestStreak: max(state.longestStreak, next),
            lastLogDate: now
        )
    }

    /// What the UI should DISPLAY right now: the stored streak is still
    /// alive if the last log was today or yesterday (yesterday keeps it
    /// alive as "log today to continue"); anything older reads as 0.
    public static func effectiveStreak(
        currentStreak: Int,
        lastLogDate: Date?,
        now: Date = Date(),
        calendar: Calendar = .current
    ) -> Int {
        guard currentStreak > 0, let last = lastLogDate else { return 0 }
        let gap = calendar.dateComponents(
            [.day],
            from: calendar.startOfDay(for: last),
            to: calendar.startOfDay(for: now)
        ).day ?? Int.max
        return gap <= 1 ? currentStreak : 0
    }

    /// True when the streak survives only if the user logs today — the
    /// nudge condition ("don't lose your 12 days").
    public static func isAtRisk(
        currentStreak: Int,
        lastLogDate: Date?,
        now: Date = Date(),
        calendar: Calendar = .current
    ) -> Bool {
        guard currentStreak > 1, let last = lastLogDate else { return false }
        let gap = calendar.dateComponents(
            [.day],
            from: calendar.startOfDay(for: last),
            to: calendar.startOfDay(for: now)
        ).day ?? Int.max
        return gap == 1
    }
}
