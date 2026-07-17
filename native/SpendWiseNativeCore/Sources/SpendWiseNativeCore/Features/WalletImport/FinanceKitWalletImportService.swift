import Foundation

#if canImport(FinanceKit)
import FinanceKit

// MARK: - FinanceKitWalletImportService
//
// The only file that touches FinanceKit. Everything FinanceKit-specific is
// translated into `WalletTransaction` here.
//
// Requirements (see FINANCEKIT_SETUP.md at the repo root):
//   - iOS 17.4+, physical device
//   - `com.apple.developer.financekit` managed entitlement granted by Apple
//   - `NSFinancialDataDescription` in Info.plist
//   - User has Apple Card / Apple Cash in Wallet (US)

@available(iOS 17.4, *)
public final class FinanceKitWalletImportService: WalletImportService {
    private let store = FinanceStore.shared
    /// Cap per sync; the inbox is a review surface, not an archive browser.
    private let fetchLimit = 200

    public init() {}

    public func availability() async -> WalletImportAvailability {
        FinanceStore.isDataAvailable(.financialData) ? .available : .unavailable
    }

    public func authorizationStatus() async -> WalletImportAuthorization {
        // An error here usually means the entitlement is missing — treat as
        // not determined; `availability()` is the gate for showing the feature.
        guard let status = try? await store.authorizationStatus() else {
            return .notDetermined
        }
        return Self.map(status)
    }

    public func requestAuthorization() async throws -> WalletImportAuthorization {
        Self.map(try await store.requestAuthorization())
    }

    public func transactions(since: Date?) async throws -> [WalletTransaction] {
        let predicate: Predicate<FinanceKit.Transaction>?
        if let since {
            predicate = #Predicate<FinanceKit.Transaction> { transaction in
                transaction.transactionDate >= since
            }
        } else {
            predicate = nil
        }

        let query = TransactionQuery(
            sortDescriptors: [SortDescriptor(\.transactionDate, order: .reverse)],
            predicate: predicate,
            limit: fetchLimit
        )

        let raw = try await store.transactions(query: query)
        return raw.compactMap(Self.map(_:))
    }

    // MARK: - Mapping

    private static func map(_ status: AuthorizationStatus) -> WalletImportAuthorization {
        switch status {
        case .authorized: return .authorized
        case .denied: return .denied
        default: return .notDetermined
        }
    }

    /// FinanceKit.Transaction → WalletTransaction. Returns nil for
    /// transactions SpendWise shouldn't surface (pending, card payments).
    private static func map(_ transaction: FinanceKit.Transaction) -> WalletTransaction? {
        // Only booked transactions — pending amounts can still change.
        guard transaction.status == .booked else { return nil }

        let kind: WalletTransaction.Kind
        switch transaction.creditDebitIndicator {
        case .debit:
            kind = .purchase
        case .credit:
            // Credits on a card are either refunds (import as income) or
            // statement payments (skip — paying the bill isn't new spending).
            if transaction.transactionType == .refund {
                kind = .refund
            } else if transaction.transactionType == .deposit {
                kind = .deposit
            } else {
                return nil
            }
        @unknown default:
            return nil
        }

        let merchant = transaction.merchantName ?? transaction.transactionDescription

        return WalletTransaction(
            id: transaction.id.uuidString,
            merchant: merchant,
            rawDescription: transaction.transactionDescription,
            amount: transaction.transactionAmount.amount,
            currencyCode: transaction.transactionAmount.currencyCode,
            date: transaction.transactionDate,
            merchantCategoryCode: map(transaction.merchantCategoryCode),
            kind: kind
        )
    }

    private static func map(_ code: MerchantCategoryCode?) -> Int? {
        guard let code else { return nil }
        return Int(code.rawValue)
    }
}
#endif
