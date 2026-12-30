// swift-tools-version: 5.9
import Foundation
import PackageDescription

let wasmRuntimeXCFrameworkPath = "Runtime/BeModWasmRuntime/dist/BeModWasmRuntime.xcframework"
let hasWasmRuntimeXCFramework = FileManager.default.fileExists(atPath: wasmRuntimeXCFrameworkPath)
let requireWasmRuntime = ProcessInfo.processInfo.environment["BEMOD_REQUIRE_WASM_RUNTIME"] == "1"

if requireWasmRuntime && !hasWasmRuntimeXCFramework {
    fatalError("BEMOD_REQUIRE_WASM_RUNTIME=1 but Runtime/BeModWasmRuntime/dist/BeModWasmRuntime.xcframework is missing. Refusing to produce a host build without the WASM engine.")
}

var coreDependencies: [Target.Dependency] = [
    .product(name: "ZIPFoundation", package: "ZIPFoundation")
]
var coreSwiftSettings: [SwiftSetting] = []
var optionalRuntimeTargets: [Target] = []

if hasWasmRuntimeXCFramework {
    optionalRuntimeTargets.append(
        .binaryTarget(name: "BeModWasmRuntime", path: wasmRuntimeXCFrameworkPath)
    )
    coreDependencies.append(
        .target(name: "BeModWasmRuntime", condition: .when(platforms: [.iOS]))
    )
    coreSwiftSettings.append(
        .define("BEMOD_WASM_RUNTIME_LINKED", .when(platforms: [.iOS]))
    )
}

let package = Package(
    name: "BedrockModCore",
    platforms: [.iOS(.v15), .macOS(.v12)],
    products: [
        .library(name: "BedrockModCore", targets: ["BedrockModCore"]),
        .library(name: "BedrockBootstrap", type: .static, targets: ["BedrockBootstrap"]),
        .library(name: "BedrockModMenu", targets: ["BedrockModMenu"]),
        .executable(name: "bedrock-ipa-inspect", targets: ["BedrockIPAInspect"]),
        .executable(name: "bemod-package", targets: ["BeModPackageCLI"])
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
            name: "BedrockModMenu",
            dependencies: ["BedrockBootstrap", "BedrockModCore"],
            path: "Sources/BedrockModMenu"
        ),
        .target(
            name: "BedrockModCore",
            dependencies: coreDependencies,
            path: "Sources/BedrockModCore",
            swiftSettings: coreSwiftSettings
        ),
        .executableTarget(
            name: "BedrockIPAInspect",
            dependencies: ["BedrockModCore"],
            path: "Sources/BedrockIPAInspect"
        ),
        .executableTarget(
            name: "BeModPackageCLI",
            dependencies: ["BedrockModCore"],
            path: "Sources/BeModPackageCLI",
            resources: [.copy("Resources/wasm-v1")]
        ),
        .testTarget(
            name: "BedrockModCoreTests",
            dependencies: ["BedrockModCore", "BedrockBootstrap", "BedrockModMenu", .product(name: "ZIPFoundation", package: "ZIPFoundation")]
        ),
        .testTarget(
            name: "BedrockModMenuTests",
            dependencies: ["BedrockModMenu", "BedrockModCore"]
        )
    ] + optionalRuntimeTargets
)
