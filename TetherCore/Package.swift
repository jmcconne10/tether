// swift-tools-version: 6.2
// The tools version above picks the manifest API and turns on the Swift 6 language mode
// (strict concurrency checking) for every target in this package.

import PackageDescription

let package = Package(
    name: "TetherCore",
    platforms: [.macOS(.v26)],
    products: [
        // A "product" is what other code can depend on. The Tether app links this library.
        .library(name: "TetherCore", targets: ["TetherCore"]),
    ],
    targets: [
        // Tether's testable logic. Must not import AppKit or SwiftUI, so `swift test` stays fast
        // and runs without launching the app.
        .target(name: "TetherCore"),
        // Fixtures/ holds recorded hook payloads; `.copy` keeps the folder structure (Fixtures/<agent>/…).
        .testTarget(name: "TetherCoreTests", dependencies: ["TetherCore"], resources: [.copy("Fixtures")]),
    ]
)
