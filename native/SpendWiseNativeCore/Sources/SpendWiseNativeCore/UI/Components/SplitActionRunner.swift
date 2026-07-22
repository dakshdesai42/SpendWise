#if canImport(SwiftUI)
import SwiftUI

// MARK: - SplitActionRunner
//
// The one entry point every Split button that mutates money should call.
// It makes the hardened contract (SplitActionContract) the path of least
// resistance, so no call site has to remember the four things that used to
// be hand-rolled — and forgotten — at each button:
//
//   1. RE-ENTRY LOCKOUT. A key is "running" from tap until the await
//      returns; a second tap on the same key is dropped. This is the
//      UI-layer half of duplicate-write defense (the data layer has the
//      deterministic id + duplicate guard) — a double-tap can't fire a
//      second settle while the first is still in flight.
//   2. CONFIRM AFTER, NEVER BEFORE. Success haptic + toast + onSuccess
//      (dismiss, receipt) run ONLY after the awaited work reports success.
//   3. FAILURE IS NEVER SILENT. Any failure produces an error haptic and a
//      toast carrying the view model's own reason (or a fallback) — even if
//      the screen has no error banner of its own.
//   4. SPINNER STATE. `isRunning(key)` drives per-control progress so the
//      button can show it's working instead of looking dead.
//
// The runner owns feedback, not logic: the decision lives in the pure,
// unit-tested SplitActionContract.

@MainActor
@Observable
public final class SplitActionRunner {
    /// Keys of actions currently in flight.
    public private(set) var running: Set<String> = []

    public init() {}

    public func isRunning(_ key: String) -> Bool { running.contains(key) }

    /// Runs a fallible Split mutation under the full contract.
    ///
    /// - Parameters:
    ///   - key: stable identity for this action (e.g. "settle-\(uid)"). Guards
    ///     re-entry and drives the spinner. Two different rows use two keys;
    ///     the same row's button uses one.
    ///   - toast: the screen's toast channel. Failures always post here.
    ///   - successToast: confirmation copy, shown only on success. `nil` = a
    ///     silent success (haptic only) for actions whose result is obvious
    ///     on screen (a toggle flipping, a row vanishing).
    ///   - failureFallback: words to show if the VM reported no reason.
    ///   - work: the awaited mutation, returning the VM's success Bool.
    ///   - viewModelError: read AFTER the await for the VM's specific reason.
    ///   - onSuccess: side effects that must happen only on success (dismiss
    ///     a sheet, present a receipt). Never runs on failure.
    public func run(
        key: String,
        toast: ToastManager?,
        successToast: String? = nil,
        failureFallback: String = SplitActionContract.genericFailure,
        work: @escaping () async -> Bool,
        viewModelError: @escaping () -> String? = { nil },
        onSuccess: (@MainActor () -> Void)? = nil
    ) {
        guard !running.contains(key) else { return }
        running.insert(key)
        Task { @MainActor in
            let succeeded = await work()
            running.remove(key)
            let result = SplitActionContract.resolve(
                success: succeeded,
                successToast: successToast,
                viewModelError: viewModelError(),
                failureFallback: failureFallback
            )
            switch result {
            case .confirmed(let toastText):
                HapticFeedback.success()
                if let toastText { toast?.show(toastText, style: .success) }
                onSuccess?()
            case .failed(let message):
                HapticFeedback.error()
                toast?.show(message, style: .error)
            }
        }
    }
}
#endif
