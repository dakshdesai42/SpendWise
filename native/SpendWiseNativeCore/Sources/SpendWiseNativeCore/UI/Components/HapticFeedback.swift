#if canImport(SwiftUI)
import SwiftUI

#if canImport(UIKit)
import UIKit
#endif

// HAPTIC HIERARCHY — one rule, no exceptions:
//   selection()  browsing/toggling between options (pickers, chips, tabs)
//   light()      opening or navigating (rows, cards, sheets)
//   medium()     committing an action (save, settle, close, pay)
//   success()    money landed (expense saved, settlement recorded, goal fed)
//   warning()/error() the app pushing back
// The same gesture must buzz the same on every screen.
public enum HapticFeedback {
    public static func light() {
        #if canImport(UIKit) && os(iOS)
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        #endif
    }

    public static func medium() {
        #if canImport(UIKit) && os(iOS)
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        #endif
    }

    public static func heavy() {
        #if canImport(UIKit) && os(iOS)
        UIImpactFeedbackGenerator(style: .heavy).impactOccurred()
        #endif
    }

    public static func success() {
        #if canImport(UIKit) && os(iOS)
        UINotificationFeedbackGenerator().notificationOccurred(.success)
        #endif
    }

    public static func error() {
        #if canImport(UIKit) && os(iOS)
        UINotificationFeedbackGenerator().notificationOccurred(.error)
        #endif
    }

    public static func warning() {
        #if canImport(UIKit) && os(iOS)
        UINotificationFeedbackGenerator().notificationOccurred(.warning)
        #endif
    }

    public static func selection() {
        #if canImport(UIKit) && os(iOS)
        UISelectionFeedbackGenerator().selectionChanged()
        #endif
    }
}
#endif
