import Foundation

public enum AppPhase: Equatable {
    case authLoading
    case authRequired
    case dataLoading
    case ready
    case error(message: String)
}
