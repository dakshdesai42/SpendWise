import Foundation
import Observation

@MainActor
@Observable
public final class StartupCoordinator {
    public private(set) var lastStartedMonth: String?

    private let bootstrapper: AppBootstrapper

    public init(bootstrapper: AppBootstrapper) {
        self.bootstrapper = bootstrapper
    }

    public func start(
        month: String? = nil,
        now: Date = Date(),
        calendar: Calendar = .current
    ) async {
        let resolvedMonth = month ?? MonthKeyFormatter.monthKey(for: now, calendar: calendar)
        lastStartedMonth = resolvedMonth
        await bootstrapper.bootstrap(month: resolvedMonth)
    }
}
