// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "MiFiBar",
    platforms: [
        .macOS(.v13)
    ],
    products: [
        .library(name: "MiFiBarCore", targets: ["MiFiBarCore"]),
        .executable(name: "MiFiBar", targets: ["MiFiBar"])
    ],
    targets: [
        .target(
            name: "MiFiBarCore",
            path: "Sources/MiFiBarCore"
        ),
        .executableTarget(
            name: "MiFiBar",
            dependencies: ["MiFiBarCore"],
            path: "Sources/MiFiBar"
        ),
        .testTarget(
            name: "MiFiBarCoreTests",
            dependencies: ["MiFiBarCore"],
            path: "Tests/MiFiBarCoreTests"
        )
    ],
    swiftLanguageModes: [.v5]
)
