import UIKit
import SwiftUI
import UserNotifications
#if canImport(SpendWiseNativeCore)
@preconcurrency import SpendWiseNativeCore
#endif

enum SpendWisePublicLinks {
    static var baseURL: URL? {
        if let configured = Bundle.main.object(forInfoDictionaryKey: "SpendWisePublicBaseURL") as? String {
            let trimmed = configured.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty, let url = URL(string: trimmed) {
                return url
            }
        }

        return URL(string: "https://spendwise-5f4ed.web.app")
    }

    static var privacyPolicyURL: URL? {
        baseURL?.appendingPathComponent("privacy")
    }

    static var supportURL: URL? {
        baseURL?.appendingPathComponent("support")
    }
}

// Base URL for the authenticated Cloud Functions API (the Express `api`
// function). Override with the `SpendWiseApiBaseURL` Info.plist key when
// pointing at an emulator or a non-default project/region.
enum SpendWiseBackendAPI {
    static var baseURL: URL? {
        if let configured = Bundle.main.object(forInfoDictionaryKey: "SpendWiseApiBaseURL") as? String {
            let trimmed = configured.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty, let url = URL(string: trimmed) {
                return url
            }
        }
        return URL(string: "https://us-central1-spendwise-5f4ed.cloudfunctions.net/api")
    }
}

struct PendingEntryToast {
    let message: String
    let style: ToastStyle
}

// The Capacitor web host (SpendWiseBridgeViewController + its toast/CSV/
// tab plumbing) was removed — SpendWise is native-only. The backend the
// web app shared lives on in `backend/`.

enum SpendWiseNativeSecuritySettings {
    static let appLockEnabledDefaultsKey = "spendwise.biometric.enabled"
}

enum SpendWiseFirstRunMoments {
    /// The very first logged entry gets a celebratory moment, exactly once
    /// per device (belt to `lastLogDate == nil`'s suspenders).
    static let firstEntryShownKey = "spendwise.firstEntryMoment.shown"
}


/// Identifiable wrapper so `.sheet(item:)` can drive the merchant screen.
struct MerchantDetailTarget: Identifiable {
    let name: String
    var id: String { name }
}

// MARK: - Scene lifecycle
//
// The UIScene adoption: the scene owns the window and everything that
// arrives THROUGH a window (deep links, quick actions, appearance on
