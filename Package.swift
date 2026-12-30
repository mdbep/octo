// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "Octo",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(name: "Octo", path: "Sources/Octo"),
        .testTarget(name: "OctoTests", dependencies: ["Octo"], path: "Tests/OctoTests"),
    ]
)
