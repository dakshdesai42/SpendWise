import Foundation

// MARK: - BackendFailureClassifier
//
// One answer to the question every write path has to ask when a call fails:
// did the server refuse this, or did it never hear it?
//
// The answer decides what happens to the user's money. "Never heard it" means
// park the write and replay it. "Refused it" means roll the optimistic change
// back and say so.
//
// WHY THIS TYPE EXISTS
//
// Four near-identical helpers used to answer it — in SplitViewModel,
// ExpensesFeatureViewModel, NativeAppHostView and RetryWithBackoff. They had
// drifted apart: only the Split one knew Firestore's status codes at all, and
// the four checked five, four, three and two English words respectively. Every
// one of them ended the same way:
//
//     let message = nsError.localizedDescription.lowercased()
//     return message.contains("offline") || message.contains("network") || …
//
// `localizedDescription` is LOCALIZED. On a device set to French, Spanish,
// Hindi or Japanese none of those words appear, so an ordinary "you are
// offline" failure fell through to `false`, was treated as a permanent
// rejection, and the write was rolled back — the user logged a split expense,
// watched it appear, and watched it vanish. The words were load-bearing, too:
// ExpensesFeatureViewModel never checked Firestore's `unavailable` code, so
// for personal expenses that English string was the only thing standing
// between an offline user and a discarded write.
//
// Status codes are not localized. This classifies on codes alone.
//
// WHY UNRECOGNISED ERRORS ARE `.permanent`
//
// The tempting fix is to make anything unrecognised `.transient`, on the
// reasoning that parking a write costs a retry while discarding one costs
// data. That is wrong here, and the Split suite says so out loud: the app
// relies on `.permanent` to roll optimistic UI back and to surface a message.
// If nothing is ever permanent, a genuinely rejected write is never rolled
// back, never explained, and sits behind a "will sync" badge forever — the
// user is shown a record the server has refused.
//
// So transience is positively identified from the transports this app
// actually uses (Firestore, URLSession, POSIX), which between them cover
// every real connectivity failure, and everything else keeps the previous
// meaning. That fixes the localization bug without loosening rollback.

/// What a failed backend call means for the write that caused it.
public enum BackendFailure: Equatable, Sendable {
    /// The server never processed it — no connection, a timeout, a backend
    /// that is briefly unavailable. The write is still valid: park and replay.
    case transient
    /// The server processed it and said no, or the failure is not one this
    /// app knows how to retry. Roll the optimistic change back and tell the
    /// user.
    case permanent
}

public enum BackendFailureClassifier {

    /// Firestore's gRPC status codes that mean "this call did not land."
    /// Named rather than numbered because the numbers are unreadable at a
    /// glance and the SDK's enum is not visible to this package.
    ///
    /// cancelled(1), unknown(2), deadlineExceeded(4), resourceExhausted(8),
    /// aborted(10), internal(13), unavailable(14).
    ///
    /// Everything else — invalidArgument, notFound, alreadyExists,
    /// permissionDenied, failedPrecondition, outOfRange, unimplemented,
    /// dataLoss, unauthenticated — is the server refusing, and replaying it
    /// would fail identically forever.
    private static let firestoreTransient: Set<Int> = [1, 2, 4, 8, 10, 13, 14]

    /// URL loading failures that mean the request never completed. Codes not
    /// listed (bad URL, unsupported URL, certificate rejected, and the rest)
    /// will not succeed on a retry.
    private static let urlTransient: Set<Int> = [
        NSURLErrorNotConnectedToInternet,
        NSURLErrorNetworkConnectionLost,
        NSURLErrorCannotFindHost,
        NSURLErrorCannotConnectToHost,
        NSURLErrorDNSLookupFailed,
        NSURLErrorTimedOut,
        NSURLErrorInternationalRoamingOff,
        NSURLErrorDataNotAllowed,
        NSURLErrorCallIsActive,
        NSURLErrorResourceUnavailable,
        NSURLErrorSecureConnectionFailed,
        NSURLErrorCannotLoadFromNetwork,
        NSURLErrorBackgroundSessionWasDisconnected
    ]

    /// POSIX networking errno, which URLSession and gRPC surface directly in
    /// some failure modes.
    private static let posixTransient: Set<Int32> = [
        ENETDOWN, ENETUNREACH, ENETRESET,
        ECONNABORTED, ECONNRESET, ECONNREFUSED,
        EHOSTDOWN, EHOSTUNREACH, ETIMEDOUT,
        ENOTCONN, EPIPE, EAGAIN
    ]

    /// Classifies a backend error. Transience is positively identified; any
    /// error this does not recognise is `.permanent`, which is what the
    /// previous per-file helpers did once their English word-matching failed
    /// to fire.
    public static func classify(_ error: Error) -> BackendFailure {
        // An edit conflict is a decision this app already made: the caller
        // must reload and merge, never replay.
        if error is ExpenseEditConflictError { return .permanent }

        let nsError = error as NSError

        switch nsError.domain {
        case "FIRFirestoreErrorDomain":
            return firestoreTransient.contains(nsError.code) ? .transient : .permanent
        case NSURLErrorDomain:
            return urlTransient.contains(nsError.code) ? .transient : .permanent
        case NSPOSIXErrorDomain:
            return posixTransient.contains(Int32(truncatingIfNeeded: nsError.code))
                ? .transient : .permanent
        default:
            return .permanent
        }
    }

    /// Convenience for the common call shape: "should this write be parked
    /// and retried rather than rolled back?"
    public static func isTransient(_ error: Error) -> Bool {
        classify(error) == .transient
    }
}
