import Testing
@testable import SpendWiseNativeCore

// MARK: - Split action contract
//
// Pins the invariant every Split button now relies on: success shows the
// confirmation and nothing else; failure ALWAYS carries words. The one thing
// that must never happen — a wordless failure — is impossible by construction.

@Suite("Split action contract")
struct SplitActionContractTests {

    @Test("Success yields the confirmation toast, and counts as success")
    func successConfirms() {
        let result = SplitActionContract.resolve(
            success: true, successToast: "Settlement recorded", viewModelError: nil
        )
        #expect(result == .confirmed(toast: "Settlement recorded"))
        #expect(result.didSucceed)
    }

    @Test("Silent success (no toast) is still a confirmation")
    func silentSuccess() {
        let result = SplitActionContract.resolve(
            success: true, successToast: nil, viewModelError: nil
        )
        #expect(result == .confirmed(toast: nil))
        #expect(result.didSucceed)
    }

    @Test("Failure prefers the view model's own specific reason")
    func failureUsesViewModelReason() {
        let result = SplitActionContract.resolve(
            success: false,
            successToast: "Settled",
            viewModelError: "This trip is closed — reopen it to record a payment."
        )
        #expect(result == .failed(message: "This trip is closed — reopen it to record a payment."))
        #expect(!result.didSucceed)
    }

    @Test("Failure with no reason still carries words — never silent")
    func failureNeverSilent() {
        let result = SplitActionContract.resolve(
            success: false, successToast: "Settled", viewModelError: nil
        )
        #expect(result == .failed(message: SplitActionContract.genericFailure))
    }

    @Test("Whitespace-only reason is treated as no reason")
    func blankReasonFallsBack() {
        let result = SplitActionContract.resolve(
            success: false, successToast: nil, viewModelError: "   \n  "
        )
        #expect(result == .failed(message: SplitActionContract.genericFailure))
    }

    @Test("A custom fallback overrides the generic sentence")
    func customFallback() {
        let result = SplitActionContract.resolve(
            success: false,
            successToast: nil,
            viewModelError: nil,
            failureFallback: "Couldn't remove that member."
        )
        #expect(result == .failed(message: "Couldn't remove that member."))
    }

    @Test("A confirmation is never shown for a failed write")
    func failureNeverConfirms() {
        // Even with confirmation copy supplied, failure must not surface it.
        for reason in [nil, "boom", "   "] {
            let result = SplitActionContract.resolve(
                success: false, successToast: "You're all set!", viewModelError: reason
            )
            #expect(!result.didSucceed)
            if case .confirmed = result { Issue.record("failure surfaced a confirmation") }
        }
    }
}
