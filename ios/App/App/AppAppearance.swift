import UIKit
import SwiftUI
import UserNotifications
#if canImport(SpendWiseNativeCore)
@preconcurrency import SpendWiseNativeCore
#endif

enum SpendWiseUIKitAppearance {
    static func style(for preference: AppAppearancePreference) -> UIUserInterfaceStyle {
        switch preference {
        case .system: return .unspecified
        case .light: return .light
        case .dark: return .dark
        }
    }

    static var storedPreference: AppAppearancePreference {
        let rawValue = UserDefaults.standard.string(forKey: AppAppearancePreference.storageKey)
            ?? AppAppearancePreference.system.rawValue
        return AppAppearancePreference.value(for: rawValue)
    }

    static func apply(_ preference: AppAppearancePreference, window preferredWindow: UIWindow? = nil, presenter: UIViewController? = nil) {
        let style = style(for: preference)
        let windows = uniqueWindows(preferredWindow)

        for window in windows {
            window.overrideUserInterfaceStyle = style
            if let rootViewController = window.rootViewController {
                apply(style, to: rootViewController)
            }
        }

        if let presenter {
            apply(style, to: presenter)
        }
    }

    private static func uniqueWindows(_ preferredWindow: UIWindow?) -> [UIWindow] {
        var windows: [UIWindow] = []
        if let preferredWindow {
            windows.append(preferredWindow)
        }

        let sceneWindows = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .flatMap(\.windows)

        for window in sceneWindows where !windows.contains(where: { $0 === window }) {
            windows.append(window)
        }

        return windows
    }

    private static func apply(_ style: UIUserInterfaceStyle, to viewController: UIViewController) {
        viewController.overrideUserInterfaceStyle = style

        for child in viewController.children {
            apply(style, to: child)
        }

        if let presentedViewController = viewController.presentedViewController {
            apply(style, to: presentedViewController)
        }
    }
}

struct SpendWiseUIKitAppearanceUpdater: UIViewControllerRepresentable {
    let preference: AppAppearancePreference

    func makeUIViewController(context: Context) -> UIViewController {
        UIViewController()
    }

    func updateUIViewController(_ uiViewController: UIViewController, context: Context) {
        SpendWiseUIKitAppearance.apply(preference, presenter: uiViewController)
        DispatchQueue.main.async {
            SpendWiseUIKitAppearance.apply(preference, presenter: uiViewController)
        }
    }
}

