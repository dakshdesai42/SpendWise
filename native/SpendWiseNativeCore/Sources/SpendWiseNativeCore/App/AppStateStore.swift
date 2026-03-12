import Foundation
import Observation

@MainActor
@Observable
public final class AppStateStore {
    public private(set) var phase: AppPhase

    public init(initialPhase: AppPhase = .authLoading) {
        self.phase = initialPhase
    }

    public func setPhase(_ next: AppPhase) {
        phase = next
    }

    public func fail(_ message: String) {
        phase = .error(message: message)
    }
}
