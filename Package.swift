// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Sketto",
    defaultLocalization: "en",
    platforms: [.macOS(.v14)],
    products: [.executable(name: "Sketto", targets: ["Sketto"])],
    targets: [
        .executableTarget(name: "Sketto", resources: [.process("Resources")]),
        .testTarget(name: "SkettoTests", dependencies: ["Sketto"])
    ],
    swiftLanguageModes: [.v5]
)
