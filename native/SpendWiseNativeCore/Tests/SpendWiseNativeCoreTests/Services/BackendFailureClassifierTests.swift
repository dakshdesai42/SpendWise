import Foundation
import Testing
@testable import SpendWiseNativeCore

// The regression these lock in: classification used to end by matching English
// words in `localizedDescription`. `localizedDescription` is localized, so the
// same offline failure classified differently depending on the device's
// language — and "permanent" means the user's write is discarded.

@Suite("Backend failure classification")
struct BackendFailureClassifierTests {

    private func firestore(_ code: Int, message: String = "") -> NSError {
        NSError(
            domain: "FIRFirestoreErrorDomain",
            code: code,
            userInfo: message.isEmpty ? nil : [NSLocalizedDescriptionKey: message]
        )
    }

    private func urlError(_ code: Int, message: String = "") -> NSError {
        NSError(
            domain: NSURLErrorDomain,
            code: code,
            userInfo: message.isEmpty ? nil : [NSLocalizedDescriptionKey: message]
        )
    }

    // MARK: The bug

    @Test("An offline failure is transient in every language")
    func offlineIsLanguageIndependent() {
        // The same Firestore `unavailable`, as the SDK localizes it.
        let localized = [
            "The service is currently unavailable.",           // en
            "Le service est actuellement indisponible.",       // fr
            "El servicio no está disponible en este momento.", // es
            "サービスは現在利用できません。",                        // ja
            "सेवा फ़िलहाल उपलब्ध नहीं है।",                          // hi
            "",                                                // no description at all
        ]
        for message in localized {
            #expect(
                BackendFailureClassifier.classify(firestore(14, message: message)) == .transient,
                "unavailable must be transient regardless of description: \(message)"
            )
        }
    }

    @Test("A network drop is transient even with no recognisable text")
    func networkDropIsTransient() {
        let codes = [
            NSURLErrorNotConnectedToInternet,
            NSURLErrorNetworkConnectionLost,
            NSURLErrorCannotFindHost,
            NSURLErrorCannotConnectToHost,
            NSURLErrorDNSLookupFailed,
            NSURLErrorTimedOut,
            NSURLErrorInternationalRoamingOff,
            NSURLErrorDataNotAllowed,
        ]
        for code in codes {
            #expect(
                BackendFailureClassifier.classify(urlError(code, message: "‽")) == .transient,
                "URL error \(code) should be transient"
            )
        }
    }

    // MARK: Permanent rejections stay permanent

    @Test("A server rejection is permanent, so the write rolls back rather than looping")
    func rejectionsArePermanent() {
        // permissionDenied, invalidArgument, notFound, alreadyExists,
        // failedPrecondition, outOfRange, unimplemented, dataLoss,
        // unauthenticated.
        for code in [3, 5, 6, 7, 9, 11, 12, 15, 16] {
            #expect(
                BackendFailureClassifier.classify(firestore(code)) == .permanent,
                "Firestore \(code) should be permanent"
            )
        }
    }

    @Test("Firestore's retryable statuses are transient")
    func firestoreRetryablesAreTransient() {
        // cancelled, unknown, deadlineExceeded, resourceExhausted, aborted,
        // internal, unavailable.
        for code in [1, 2, 4, 8, 10, 13, 14] {
            #expect(
                BackendFailureClassifier.classify(firestore(code)) == .transient,
                "Firestore \(code) should be transient"
            )
        }
    }

    @Test("Every Firestore status lands on the intended side")
    func firestoreStatusesAreSplitCorrectly() {
        let transient: Set<Int> = [1, 2, 4, 8, 10, 13, 14]
        for code in 1...16 {
            let expected: BackendFailure = transient.contains(code) ? .transient : .permanent
            #expect(
                BackendFailureClassifier.classify(firestore(code)) == expected,
                "Firestore status \(code)"
            )
        }
    }

    // MARK: The default

    // Transience is positively identified; anything else keeps the meaning the
    // old per-file helpers had once their word-matching failed to fire. The
    // app depends on `.permanent` to roll optimistic UI back and explain
    // itself — a classifier that never returns it leaves refused writes on
    // screen behind a "will sync" badge forever.
    @Test("An unrecognised error is permanent, so optimistic UI still rolls back")
    func unknownDefaultsToPermanent() {
        struct Mystery: Error {}
        #expect(BackendFailureClassifier.classify(Mystery()) == .permanent)
        #expect(
            BackendFailureClassifier.classify(
                NSError(domain: "SomeVendorSDK", code: 42)
            ) == .permanent
        )
    }

    @Test("A malformed request is permanent — retrying cannot fix a bad URL")
    func malformedRequestsArePermanent() {
        for code in [NSURLErrorBadURL, NSURLErrorUnsupportedURL, NSURLErrorFileDoesNotExist] {
            #expect(BackendFailureClassifier.classify(urlError(code)) == .permanent)
        }
    }

    @Test("POSIX network errno is transient; other POSIX errors are not")
    func posixIsSplitCorrectly() {
        let network = NSError(domain: NSPOSIXErrorDomain, code: Int(ECONNRESET))
        #expect(BackendFailureClassifier.classify(network) == .transient)

        let notNetwork = NSError(domain: NSPOSIXErrorDomain, code: Int(ENOENT))
        #expect(BackendFailureClassifier.classify(notNetwork) == .permanent)
    }

    @Test("An edit conflict is permanent — the caller must merge, not replay")
    func editConflictIsPermanent() {
        let conflict = ExpenseEditConflictError(expectedRevision: 3, currentRevision: 4)
        #expect(BackendFailureClassifier.classify(conflict) == .permanent)
    }

    // MARK: Convenience

    @Test("isTransient agrees with classify")
    func convenienceAgrees() {
        #expect(BackendFailureClassifier.isTransient(firestore(14)))
        #expect(!BackendFailureClassifier.isTransient(firestore(7)))
    }

    @Test("The retry helper's predicate routes through the same classifier")
    func retryPredicateMatches() {
        #expect(isTransientError(firestore(4)))    // deadlineExceeded — was NOT retried before
        #expect(isTransientError(NSError(domain: NSPOSIXErrorDomain, code: Int(ETIMEDOUT))))
        #expect(!isTransientError(firestore(7)))   // permissionDenied
    }
}
