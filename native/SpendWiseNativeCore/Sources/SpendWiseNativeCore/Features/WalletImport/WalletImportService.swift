import Foundation

// MARK: - WalletImportService
//
// Abstraction over FinanceKit so the review-inbox feature can be exercised in
// tests and degrades cleanly when Apple Wallet data is unavailable (non-US
// regions, simulator, entitlement not yet granted by Apple).

public enum WalletImportAvailability: Equatable, Sendable {
    /// FinanceKit reports financial data is available on this device.
    case available
    /// Device/region/OS cannot provide wallet data (or the FinanceKit
    /// entitlement is missing). The feature should hide or explain itself.
    case unavailable
}

public enum WalletImportAuthorization: Equatable, Sendable {
    case notDetermined
    case authorized
    case denied
}

public protocol WalletImportService: Sendable {
    func availability() async -> WalletImportAvailability
    func authorizationStatus() async -> WalletImportAuthorization
    /// Presents the system consent UI when status is `.notDetermined`.
    func requestAuthorization() async throws -> WalletImportAuthorization
    /// Returns booked wallet transactions on/after `since` (all available
    /// when nil), newest first. Pending transactions are excluded so amounts
    /// don't change after import.
    func transactions(since: Date?) async throws -> [WalletTransaction]
}
