// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "BedrockModCore",
    platforms: [.iOS(.v15)],
    products: [
        .library(name: "BedrockModCore", targets: ["BedrockModCore"])
    ],
    dependencies: [
        .package(url: "https://github.com/weichsel/ZIPFoundation.git", exact: "0.9.21")
    ],
    targets: [
        // Compiled by SwiftPM only as a test dependency. The distributable iOS
        // Bootstrap is the dynamic Framework target in BedrockBootstrap.xcodeproj.
        .target(
            name: "BedrockBootstrap",
            dependencies: [],
            path: "Sources/BedrockBootstrap",
            publicHeadersPath: "include",
            linkerSettings: [
                .linkedFramework("CoreFoundation", .when(platforms: [.iOS])),
                .linkedFramework("OSLog", .when(platforms: [.iOS]))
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
