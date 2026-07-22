import Foundation

// MARK: - Split action contract
//
// THE ONE RULE for every Split button that performs an async, fallible
// mutation: a confirmation is a PROMISE, and a promise may only be shown
// once the write has actually reported back. The inverse is just as strict —
// a failure may never be silent. A tap that resolves with neither a
// confirmation nor an error is the bug that quietly erodes trust (the settle
// that flipped a balance, the "mark paid" that did nothing).
//
// This type is deliberately UI-free so the contract can be unit-tested
// without SwiftUI: given only what the view model reported, it decides the
// exact outcome. The SwiftUI runner (SplitActionRunner) applies that decision
// — haptics, toasts, dismissals — but owns none of the logic.

/// The resolved outcome of a Split mutation, from the user's point of view.
public enum SplitActionResult: Equatable, Sendable {
    /// The write is real — server-confirmed OR parked offline to sync later.
    /// Both are "it's recorded"; the optional toast is the confirmation copy.
    case confirmed(toast: String?)
    /// The write did not happen. ALWAYS carries a non-empty message — the
    /// contract guarantees failure is never wordless.
    case failed(message: String)

    public var didSucceed: Bool {
        if case .confirmed = self { return true }
        return false
    }
}

public enum SplitActionContract {
    /// Default words when the view model reports failure without its own
    /// reason. Callers can override for a warmer, action-specific sentence.
    public static let genericFailure = "That didn't go through — try again."

    /// Maps what the view model reported into the user-facing outcome.
    ///
    /// - `success`: the VM's Bool. TRUE covers both server-confirmed and
    ///   offline-parked writes — the VM treats both as recorded, and so do we.
    /// - `viewModelError`: the VM's own written reason on failure, preferred
    ///   because it's specific ("This trip is closed…"). Whitespace-only or
    ///   nil falls back to `failureFallback`, so `.failed` is never empty.
    public static func resolve(
        success: Bool,
        successToast: String?,
        viewModelError: String?,
        failureFallback: String = genericFailure
    ) -> SplitActionResult {
        if success {
            return .confirmed(toast: successToast)
        }
        let trimmed = viewModelError?.trimmingCharacters(in: .whitespacesAndNewlines)
        let message = (trimmed?.isEmpty == false) ? trimmed! : failureFallback
        return .failed(message: message)
    }
}
