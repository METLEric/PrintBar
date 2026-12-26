// swift-tools-version:6.0
import PackageDescription

let package = Package(
    name: "PrintBar",
    platforms: [.macOS(.v15)],
    targets: [
        .target(name: "PrintBarCore"),
        .executableTarget(name: "PrintBar", dependencies: ["PrintBarCore"]),
        .testTarget(name: "PrintBarCoreTests", dependencies: ["PrintBarCore"]),
        .testTarget(name: "PrintBarTests", dependencies: ["PrintBar", "PrintBarCore"]),
    ],
    swiftLanguageModes: [.v5]
)
