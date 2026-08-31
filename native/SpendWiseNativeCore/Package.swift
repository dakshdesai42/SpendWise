// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "SpendWiseNativeCore",
    // iOS ONLY — and this is a correction, not a restriction.
    //
    // `.macOS(.v26)` used to be declared here, which made `swift build` on a
    // Mac target macOS by default. But this package is an iOS app's core: it
    // uses FinanceKit, ActivityKit, `.listStyle(.insetGrouped)`,
    // `.listSectionSpacing`, `.navigationTransition(.zoom:)` — every one of
    // them marked `@available(macOS, unavailable)`. So the macOS build never
    // compiled, and since CI ran plain `swift build && swift test`, CI could
    // not have been passing either.
    //
    // Declaring only iOS makes SwiftPM say so immediately and clearly, instead
    // of failing deep in a wall of unavailability errors. Build and test
    // against a simulator (see .github/workflows/ci.yml):
    //
    //   xcodebuild test -scheme SpendWiseNativeCore \
    //     -destination 'platform=iOS Simulator,name=iPhone 16'
    platforms: [
        .iOS(.v26)
    ],
    products: [
        .library(
            name: "SpendWiseNativeCore",
            targets: ["SpendWiseNativeCore"]
        ),
        .library(
            name: "SpendWiseShared",
            targets: ["SpendWiseShared"]
        )
    ],
    targets: [
        .target(
            name: "SpendWiseShared",
            // SWIFT 6 STARTS HERE.
            //
            // The package declares tools 6.2 and iOS 26 but built every
            // target in Swift 5 mode, so strict concurrency checking never
            // ran on any of it. This target is the place to start: 309 lines,
            // no SwiftUI, no UIKit — just the App Group payloads shared
            // between the app, the widget and the App Intents, which cross
            // process boundaries and are exactly the code that benefits from
            // being checked.
            //
            // SpendWiseNativeCore stays on v5 for now; moving it means
            // resolving the `nonisolated(unsafe)` formatter caches, the
            // static `DateFormatter`s and the non-Sendable observer closures
            // on `ExpensesService`, which is its own piece of work.
            swiftSettings: [.swiftLanguageMode(.v6)]
        ),
        .target(
            name: "SpendWiseNativeCore",
            dependencies: ["SpendWiseShared"],
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        .testTarget(
            name: "SpendWiseNativeCoreTests",
            // SpendWiseShared is a direct dependency so the App Group action
            // queue can be exercised with `@testable` rather than only
            // through whatever SpendWiseNativeCore happens to re-export.
            dependencies: ["SpendWiseNativeCore", "SpendWiseShared"],
            swiftSettings: [.swiftLanguageMode(.v5)]
        )
    ]
)
