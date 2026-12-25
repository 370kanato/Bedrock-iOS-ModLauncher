// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "BedrockModCore",
    platforms: [.iOS(.v15)],
    products: [.library(name: "BedrockModCore", targets: ["BedrockModCore"])],
    targets: [
        .target(name: "BedrockModCore"),
        .testTarget(name: "BedrockModCoreTests", dependencies: ["BedrockModCore"])
    ]
)
