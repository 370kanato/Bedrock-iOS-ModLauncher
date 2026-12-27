// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "BedrockModCore",
    platforms: [.iOS(.v15)],
    products: [
        .library(name: "BedrockModCore", targets: ["BedrockModCore"]),
        .library(name: "BedrockBootstrap", type: .static, targets: ["BedrockBootstrap"])
    ],
    dependencies: [
        .package(url: "https://github.com/weichsel/ZIPFoundation.git", exact: "0.9.21")
    ],
    targets: [
        .target(
            name: "BedrockBootstrap",
            dependencies: [],
            path: "Sources/BedrockBootstrap",
            publicHeadersPath: "include",
            linkerSettings: [
                .linkedFramework("CoreFoundation", .when(platforms: [.iOS, .macOS])),
                .linkedFramework("OSLog", .when(platforms: [.iOS, .macOS]))
            ]
        ),
        .target(
            name: "BedrockModCore",
            dependencies: [.product(name: "ZIPFoundation", package: "ZIPFoundation")]
        ),
        .testTarget(
            name: "BedrockModCoreTests",
            dependencies: ["BedrockModCore", "BedrockBootstrap", .product(name: "ZIPFoundation", package: "ZIPFoundation")]
        )
    ]
)
