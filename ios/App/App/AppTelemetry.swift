import Foundation
import FirebaseCore
#if canImport(FirebaseAnalytics)
import FirebaseAnalytics
#endif
#if canImport(FirebaseCrashlytics)
import FirebaseCrashlytics
#endif
#if canImport(SpendWiseNativeCore)
@preconcurrency import SpendWiseNativeCore

final class FirebaseTelemetryService: AnalyticsService, CrashReportingService, @unchecked Sendable {
    func track(_ event: AnalyticsEvent) {
        #if canImport(FirebaseAnalytics)
        let parameters = event.parameters.reduce(into: [String: Any]()) { partial, item in
            partial[item.key] = item.value
        }
        Analytics.logEvent(event.name, parameters: parameters)
        #endif
        #if DEBUG
        print("[Analytics] \(event.name) \(event.parameters)")
        #endif
    }

    func setUser(id: String?, email: String?, currency: String?) {
        #if canImport(FirebaseAnalytics)
        Analytics.setUserID(id)
        #endif
        #if canImport(FirebaseCrashlytics)
        let crashlytics = Crashlytics.crashlytics()
        crashlytics.setUserID(id ?? "")
        // Deliberately NOT the email: crash logs need an identifier for
        // support lookups, not PII. The uid is enough to find the account.
        crashlytics.setCustomValue(currency ?? "", forKey: "currency")
        #endif
    }

    func setValue(_ value: String, forKey key: String) {
        #if canImport(FirebaseCrashlytics)
        Crashlytics.crashlytics().setCustomValue(value, forKey: key)
        #endif
    }

    func record(_ error: Error, context: String) {
        #if canImport(FirebaseCrashlytics)
        Crashlytics.crashlytics().record(error: error, userInfo: ["context": context])
        #endif
        #if DEBUG
        print("[CrashReporter] \(context): \(error.localizedDescription)")
        #endif
    }
}

enum SpendWiseBuildInfo {
    static var version: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "2"
    }

    static var build: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "5"
    }

    static var configuration: String {
        #if DEBUG
        return "Debug"
        #else
        return "Release"
        #endif
    }

    static var buildChannel: String {
        Bundle.main.object(forInfoDictionaryKey: "SpendWiseBuildChannel") as? String ?? {
            #if DEBUG
            return "development"
            #else
            return "production"
            #endif
        }()
    }

    static var diagnosticsInfo: SettingsDiagnosticsInfo {
        SettingsDiagnosticsInfo(
            version: version,
            build: build,
            configuration: configuration,
            analyticsStatus: analyticsStatus,
            crashReportingStatus: crashReportingStatus,
            buildChannel: buildChannel
        )
    }

    static var analyticsStatus: String {
        #if canImport(FirebaseAnalytics)
        return "Firebase Analytics"
        #else
        return "Debug print fallback"
        #endif
    }

    static var crashReportingStatus: String {
        #if canImport(FirebaseCrashlytics)
        #if DEBUG
        return "Crashlytics ready, disabled in Debug"
        #else
        return "Crashlytics enabled"
        #endif
        #else
        return "Unavailable in this build"
        #endif
    }
}
#endif
