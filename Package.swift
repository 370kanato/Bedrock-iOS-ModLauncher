// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "BedrockModCore",
    platforms: [.iOS(.v15)],
    products: [.library(name: "BedrockModCore", targets: ["BedrockModCore"])],
    dependencies: [
        .package(url: "https://github.com/weichsel/ZIPFoundation.git", exact: "0.9.21")
    ],
    targets: [
        .target(
            name: "BedrockModCore",
            dependencies: [.product(name: "ZIPFoundation", package: "ZIPFoundation")]
        ),
        .testTarget(
            name: "BedrockModCoreTests",
            dependencies: ["BedrockModCore", .product(name: "ZIPFoundation", package: "ZIPFoundation")]
        )
    ]
)
