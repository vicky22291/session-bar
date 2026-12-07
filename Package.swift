// swift-tools-version:6.0
import PackageDescription

let package = Package(
    name: "SessionBar",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "SessionBar", targets: ["SessionBar"]),
    ],
    targets: [
        .target(name: "SessionBarCore"),
        .executableTarget(name: "SessionBar", dependencies: ["SessionBarCore"]),
        .testTarget(name: "SessionBarCoreTests", dependencies: ["SessionBarCore"]),
    ],
    swiftLanguageModes: [.v5]
)
