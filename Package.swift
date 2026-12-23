// swift-tools-version:6.0
import PackageDescription

let package = Package(
    name: "Pigeonhole",
    platforms: [.macOS(.v14)],
    targets: [
        // Git, diffs, patches and syntax coloring, with no views, so all of
        // it can be checked against scratch repos.
        .target(
            name: "PigeonholeDiff",
            path: "Sources/PigeonholeDiff",
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        .target(
            name: "PigeonholeCore",
            dependencies: ["PigeonholeDiff"],
            path: "Sources/PigeonholeCore",
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        .executableTarget(
            name: "Pigeonhole",
            dependencies: ["PigeonholeCore", "PigeonholeDiff"],
            path: "Sources/Pigeonhole",
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        // An executable rather than a test target: the Command Line Tools
        // ship neither XCTest nor swift-testing, and Xcode isn't installed.
        .executableTarget(
            name: "PigeonholeChecks",
            dependencies: ["PigeonholeCore", "PigeonholeDiff"],
            path: "Sources/PigeonholeChecks",
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        // Renders the README screenshots from sample data, so they never
        // show anyone's real PRs.
        .executableTarget(
            name: "PigeonholeSnapshots",
            dependencies: ["PigeonholeCore", "PigeonholeDiff"],
            path: "Sources/PigeonholeSnapshots",
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
    ]
)
