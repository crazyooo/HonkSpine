// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "HonkSpine",
    platforms: [.macOS(.v14)],
    products: [.executable(name: "HonkSpine", targets: ["HonkSpineApp"])],
    targets: [
        .target(name: "HonkSpineCore"),
        .executableTarget(name: "HonkSpineApp", dependencies: ["HonkSpineCore"]),
        .testTarget(name: "HonkSpineCoreTests", dependencies: ["HonkSpineCore"])
    ],
    swiftLanguageModes: [.v5]
)
