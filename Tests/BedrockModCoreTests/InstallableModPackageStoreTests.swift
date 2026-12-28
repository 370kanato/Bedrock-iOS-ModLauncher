import XCTest
import ZIPFoundation
@testable import BedrockModCore

final class InstallableModPackageStoreTests: XCTestCase {
    func testDiscoversAndRemovesInstalledResourcePackage() throws {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let root = base.appendingPathComponent("Packages", isDirectory: true)
        let package = root.appendingPathComponent("org.example.resources/1.0.0", isDirectory: true)
        let resources = package.appendingPathComponent("Resources", isDirectory: true)
        try FileManager.default.createDirectory(at: resources, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: base) }
        let manifest = """
        {
          "schemaVersion": 2,
          "id": "org.example.resources",
          "name": "Resources",
          "version": "1.0.0",
          "target": { "platform": "ios", "game": "minecraft-bedrock", "minecraftVersions": ["1.26.71"] },
          "runtime": { "kind": "resources", "entry": "Resources" }
        }
        """
        try Data(manifest.utf8).write(to: package.appendingPathComponent("mod.json"))
        try Data([1, 2, 3]).write(to: resources.appendingPathComponent("asset.bin"))

        let store = InstallableModPackageStore(rootURL: root)
        let found = try store.installedPackages()
        XCTAssertEqual(found.map { $0.manifest.id }, ["org.example.resources"])
        guard let installed = found.first else {
            XCTFail("Expected the valid resource package to be discovered")
            return
        }
        XCTAssertTrue(FileManager.default.fileExists(atPath: installed.payloadURL.path))

        try store.remove(modID: "org.example.resources", version: "1.0.0")
        XCTAssertTrue(try store.installedPackages().isEmpty)
    }

    func testIgnoresMalformedPackageDirectories() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let broken = root.appendingPathComponent("org.example.broken/1.0.0", isDirectory: true)
        try FileManager.default.createDirectory(at: broken, withIntermediateDirectories: true)
        try Data("not a manifest".utf8).write(to: broken.appendingPathComponent("mod.json"))

        XCTAssertTrue(try InstallableModPackageStore(rootURL: root).installedPackages().isEmpty)
    }
    func testRemoveRejectsPathTraversalIdentifiers() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let outside = root.deletingLastPathComponent().appendingPathComponent("preserve-\\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: outside, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: outside) }

        let store = InstallableModPackageStore(rootURL: root)
        XCTAssertThrowsError(try store.remove(modID: "../\\(outside.lastPathComponent)", version: "1.0.0"))
        XCTAssertThrowsError(try store.remove(modID: "org.example.safe", version: "../../outside"))
        XCTAssertTrue(FileManager.default.fileExists(atPath: outside.path))
    }

}
