// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "FetherCore",
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: [
        .library(name: "FetherCore", targets: ["FetherCore"]),
        .executable(name: "fether-cli", targets: ["fether-cli"]),
    ],
    targets: [
        .target(name: "FetherCore"),
        .executableTarget(name: "fether-cli", dependencies: ["FetherCore"]),
        .testTarget(name: "FetherCoreTests", dependencies: ["FetherCore"], resources: [.copy("Fixtures")]),
    ]
)
