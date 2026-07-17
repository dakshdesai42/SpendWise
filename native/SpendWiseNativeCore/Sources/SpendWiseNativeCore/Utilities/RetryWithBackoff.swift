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
public let isTransientError: @Sendable (Error) -> Bool = { error in
    let nsError = error as NSError

    if nsError.domain == NSURLErrorDomain {
        let retryableCodes: Set<Int> = [
            NSURLErrorNotConnectedToInternet,   // -1009
            NSURLErrorNetworkConnectionLost,     // -1005
            NSURLErrorCannotConnectToHost,       // -1004
            NSURLErrorTimedOut,                  // -1001
            NSURLErrorCannotFindHost,            // -1003
            NSURLErrorDNSLookupFailed,           // -11003
        ]
        return retryableCodes.contains(nsError.code)
    }

    // Firestore unavailable / internal errors
    if nsError.domain == "FIRFirestoreErrorDomain" {
        // 14 = unavailable, 13 = internal
        return nsError.code == 14 || nsError.code == 13
    }

    let message = error.localizedDescription.lowercased()
    return message.contains("offline") || message.contains("unavailable")
}
