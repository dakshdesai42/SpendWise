// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "SpendWiseNativeCore",
    platforms: [
        .iOS(.v26),
        .macOS(.v26)
    ],
    products: [
        .library(
            name: "SpendWiseNativeCore",
            targets: ["SpendWiseNativeCore"]
        )
    ],
    targets: [
        .target(
            name: "SpendWiseNativeCore",
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        .testTarget(
            name: "SpendWiseNativeCoreTests",
            dependencies: ["SpendWiseNativeCore"],
            swiftSettings: [.swiftLanguageMode(.v5)]
        )
    ]
)
