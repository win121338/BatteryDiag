// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "BatteryDiag",
    platforms: [
        .macOS(.v13)
    ],
    products: [
        .library(name: "BatteryDiagCore", targets: ["BatteryDiagCore"]),
        .executable(name: "battery-diag", targets: ["BatteryDiagCLI"]),
        .executable(name: "BatteryDiag", targets: ["BatteryDiagApp"])
    ],
    targets: [
        .target(
            name: "BatteryDiagCore",
            path: "Sources/BatteryDiagCore"
        ),
        .executableTarget(
            name: "BatteryDiagCLI",
            dependencies: ["BatteryDiagCore"],
            path: "Sources/BatteryDiagCLI"
        ),
        .executableTarget(
            name: "BatteryDiagApp",
            dependencies: ["BatteryDiagCore"],
            path: "Sources/MacBatteryDiagApp"
        ),
        .executableTarget(
            name: "BatteryDiagSelfTest",
            dependencies: ["BatteryDiagCore"],
            path: "Tests/BatteryDiagSelfTest"
        ),
        .testTarget(
            name: "BatteryDiagCoreTests",
            dependencies: ["BatteryDiagCore"],
            path: "Tests/BatteryDiagCoreTests"
        )
    ]
)
