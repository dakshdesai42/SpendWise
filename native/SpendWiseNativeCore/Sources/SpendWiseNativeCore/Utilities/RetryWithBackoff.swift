import Foundation

/// Retries an async throwing operation with exponential backoff.
///
/// Delays: 1s → 2s → 4s (by default). Retries only on transient/offline errors.
/// Non-retryable errors are thrown immediately.
public func retryWithBackoff<T: Sendable>(
    maxAttempts: Int = 3,
    initialDelay: TimeInterval = 1.0,
    multiplier: Double = 2.0,
    shouldRetry: @Sendable (Error) -> Bool = isTransientError,
    operation: @Sendable () async throws -> T
) async throws -> T {
    // Every retried write reports in-flight status to the shared strip —
    // the app-wide "Syncing…" treatment costs callers nothing.
    await SyncStatusCenter.shared.beginWrite()
    do {
        let result = try await retryLoop(
            maxAttempts: maxAttempts,
            initialDelay: initialDelay,
            multiplier: multiplier,
            shouldRetry: shouldRetry,
            operation: operation
        )
        await SyncStatusCenter.shared.endWrite()
        return result
    } catch {
        await SyncStatusCenter.shared.endWrite()
        throw error
    }
}

private func retryLoop<T: Sendable>(
    maxAttempts: Int,
    initialDelay: TimeInterval,
    multiplier: Double,
    shouldRetry: @Sendable (Error) -> Bool,
    operation: @Sendable () async throws -> T
) async throws -> T {
    var lastError: Error?
    var delay = initialDelay

    for attempt in 1...maxAttempts {
        do {
            return try await operation()
        } catch {
            lastError = error
            guard attempt < maxAttempts, shouldRetry(error) else {
                throw error
            }
            try await Task.sleep(for: .seconds(delay))
            delay *= multiplier
        }
    }

    throw lastError!
}

/// Determines whether an error is transient (network-related) and worth retrying.
/// Whether an error is worth another attempt.
///
/// The fourth copy of this logic in the app, and the fourth with the same
/// bug: it ended by matching the English words "offline" and "unavailable" in
/// `localizedDescription`, which is localized, so on a non-English device a
/// retryable failure looked permanent and the operation gave up on the first
/// try. It also missed Firestore's `deadlineExceeded` and every POSIX network
/// errno. `BackendFailureClassifier` decides on status codes alone.
///
/// Retrying here is bounded by `maxAttempts`, so classifying an unrecognised
/// error as transient costs at most a few extra attempts before it throws.
public let isTransientError: @Sendable (Error) -> Bool = { error in
    BackendFailureClassifier.isTransient(error)
}
