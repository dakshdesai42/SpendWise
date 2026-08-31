import Foundation
// os(iOS), NOT canImport(ActivityKit).
//
// ActivityKit is IMPORTABLE on macOS — the module ships — but the
// `ActivityAttributes` protocol inside it is `@available(macOS, unavailable)`.
// So `canImport` returned true, this file compiled into the macOS slice, and
// conforming to an unavailable protocol failed the build. Since Package.swift
// declares both .iOS and .macOS platforms, `swift build` on a Mac targets
// macOS by default and hit exactly that.
//
// Live Activities are an iOS feature, so gate on the platform rather than on
// whether the module happens to exist. Every other conditional in this package
// already uses `#if os(iOS)`.
#if os(iOS)
import ActivityKit

// MARK: - Trip Live Activity attributes
//
// Shared between the app (starts/updates the activity) and the widget
// extension (renders it on the Lock Screen / Dynamic Island). Keep this
// tiny and Codable — it crosses the process boundary.
public struct TripActivityAttributes: ActivityAttributes {
    public struct ContentState: Codable, Hashable {
        /// Trip total in the group's settlement currency.
        public var totalSpent: Double
        /// Viewer's net: positive = owed to you, negative = you owe.
        public var yourNet: Double
        public var currencyCode: String
        public var billCount: Int

        public init(totalSpent: Double, yourNet: Double, currencyCode: String, billCount: Int) {
            self.totalSpent = totalSpent
            self.yourNet = yourNet
            self.currencyCode = currencyCode
            self.billCount = billCount
        }
    }

    public var groupId: String
    public var groupName: String
    /// The group's chosen emoji cover, if any — the most personal glyph.
    public var coverEmoji: String?
    /// SF Symbol for the group's kind (airplane, house, two people…) —
    /// the fallback identity when no emoji is set.
    public var kindSymbol: String

    public init(
        groupId: String,
        groupName: String,
        coverEmoji: String? = nil,
        kindSymbol: String = "airplane"
    ) {
        self.groupId = groupId
        self.groupName = groupName
        self.coverEmoji = coverEmoji
        self.kindSymbol = kindSymbol
    }
}
#endif
