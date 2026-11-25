// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "AgentRing",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "AgentRing", targets: ["AgentRing"]),
    ],
    dependencies: [
        .package(path: "AgentRingCore"),
    ],
    targets: [
        .executableTarget(
            name: "AgentRing",
            dependencies: [.product(name: "AgentRingCore", package: "AgentRingCore")],
            path: "Sources/AgentRing"
        ),
    ],
    swiftLanguageModes: [.v6]
)
