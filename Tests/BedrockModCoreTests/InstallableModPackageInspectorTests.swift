import XCTest
@testable import BedrockModCore

final class InstallableModPackageInspectorTests: XCTestCase {
    func testInspectsWasmPackageWithoutExecutingIt() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: root.appendingPathComponent("Modules"), withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let manifest = """
        {
          "schemaVersion": 2,
          "id": "org.example.f3debug",
          "name": "F3 Debug",
          "version": "1.0.0",
          "target": { "platform": "ios", "game": "minecraft-bedrock", "minecraftVersions": ["1.26.71"] },
          "runtime": { "kind": "wasm", "entry": "Modules/main.wasm" },
          "apiRequirements": [{ "id": "core.logging", "version": "1.0", "optional": false }],
          "permissions": []
        }
        """
        try Data(manifest.utf8).write(to: root.appendingPathComponent("mod.json"))
        try Data([0x00, 0x61, 0x73, 0x6D, 0x01, 0x00, 0x00, 0x00]).write(to: root.appendingPathComponent("Modules/main.wasm"))

        let result = try InstallableModPackageInspector.inspect(extractedPackageAt: root)
        XCTAssertEqual(result.manifest.id, "org.example.f3debug")
        XCTAssertEqual(result.manifest.runtime.kind, .wasm)
        XCTAssertEqual(result.payloadURL.lastPathComponent, "main.wasm")
    }


    func testInspectsResourceOnlyPackage() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let resources = root.appendingPathComponent("Resources", isDirectory: true)
        try FileManager.default.createDirectory(at: resources, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let manifest = """
        {
          "schemaVersion": 2,
          "id": "org.example.resourcepack",
          "name": "Resource Pack",
          "version": "1.0.0",
          "target": { "platform": "ios", "game": "minecraft-bedrock", "minecraftVersions": ["1.26.71"] },
          "runtime": { "kind": "resources", "entry": "Resources" }
        }
        """
        try Data(manifest.utf8).write(to: root.appendingPathComponent("mod.json"))
        try Data([1, 2, 3]).write(to: resources.appendingPathComponent("metadata.bin"))
        let result = try InstallableModPackageInspector.inspect(extractedPackageAt: root)
        XCTAssertEqual(result.manifest.runtime.kind, .resources)
        XCTAssertEqual(result.payloadURL.lastPathComponent, "Resources")
    }

    func testRejectsInvalidWasmHeader() throws {
        let root = try makePackage()
        defer { try? FileManager.default.removeItem(at: root) }
        try Data([0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00]).write(to: root.appendingPathComponent("Modules/main.wasm"))
        XCTAssertThrowsError(try InstallableModPackageInspector.inspect(extractedPackageAt: root)) { error in
            XCTAssertEqual(error as? InstallableModPackageError, .invalidWasmHeader)
        }
    }

    func testRejectsNativeFrameworkPayload() throws {
        let root = try makePackage()
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root.appendingPathComponent("Frameworks/Evil.framework"), withIntermediateDirectories: true)
        XCTAssertThrowsError(try InstallableModPackageInspector.inspect(extractedPackageAt: root)) { error in
            guard case InstallableModPackageError.nativeCodeNotAllowed = error else {
                return XCTFail("Unexpected error: \(error)")
            }
        }
    }

    func testRejectsMachOExecutableWithUnrecognizedExtension() throws {
        let root = try makePackage()
        defer { try? FileManager.default.removeItem(at: root) }
        try Data([0xFE, 0xED, 0xFA, 0xCE, 0x00, 0x00, 0x00, 0x00])
            .write(to: root.appendingPathComponent("Modules/.renamed.bin"))
        XCTAssertThrowsError(try InstallableModPackageInspector.inspect(extractedPackageAt: root)) { error in
            guard case InstallableModPackageError.nativeCodeNotAllowed = error else {
                return XCTFail("Unexpected error: \(error)")
            }
        }
    }

    func testRejectsUnknownNestedManifestFields() throws {
        let root = try makePackage()
        defer { try? FileManager.default.removeItem(at: root) }
        let manifestURL = root.appendingPathComponent("mod.json")
        let original = try String(contentsOf: manifestURL, encoding: .utf8)
        let modified = original.replacingOccurrences(
            of: "\"kind\": \"wasm\"",
            with: "\"kind\": \"wasm\", \"unexpected\": true"
        )
        try Data(modified.utf8).write(to: manifestURL)
        XCTAssertThrowsError(try InstallableModPackageInspector.inspect(extractedPackageAt: root)) { error in
            XCTAssertEqual(error as? InstallableModPackageError, .malformedManifest)
        }
    }

    func testRejectsTraversalEntry() throws {
        let root = try makePackage(entry: "Modules/../outside.wasm")
        defer { try? FileManager.default.removeItem(at: root) }
        XCTAssertThrowsError(try InstallableModPackageInspector.inspect(extractedPackageAt: root))
    }

    private func makePackage(entry: String = "Modules/main.wasm") throws -> URL {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: root.appendingPathComponent("Modules"), withIntermediateDirectories: true)
        let manifest = """
        {
          "schemaVersion": 2,
          "id": "org.example.sample",
          "name": "Sample",
          "version": "0.1.0",
          "target": { "platform": "ios", "game": "minecraft-bedrock", "minecraftVersions": ["1.26.71"] },
          "runtime": { "kind": "wasm", "entry": "\(entry)" }
        }
        """
        try Data(manifest.utf8).write(to: root.appendingPathComponent("mod.json"))
        try Data([0x00, 0x61, 0x73, 0x6D, 0x01, 0x00, 0x00, 0x00]).write(to: root.appendingPathComponent("Modules/main.wasm"))
        return root
    }
}
