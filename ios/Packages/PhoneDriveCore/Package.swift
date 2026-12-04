// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "PhoneDriveCore",
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: [
        .library(name: "PhoneDriveCore", targets: ["PhoneDriveCore"]),
        .executable(name: "phonedrive-cli", targets: ["phonedrive-cli"]),
    ],
    targets: [
        .target(name: "PhoneDriveCore"),
        .executableTarget(name: "phonedrive-cli", dependencies: ["PhoneDriveCore"]),
        .testTarget(name: "PhoneDriveCoreTests", dependencies: ["PhoneDriveCore"]),
    ]
)
