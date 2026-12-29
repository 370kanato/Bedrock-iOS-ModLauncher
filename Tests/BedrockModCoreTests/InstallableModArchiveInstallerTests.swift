import XCTest
import ZIPFoundation
@testable import BedrockModCore

final class InstallableModArchiveInstallerTests: XCTestCase {
    func testInstallsWasmBemodArchiveIntoSelectedDirectoryUsingInjectedFileManager() throws {
        let fileManager = FileManager()
        let parent = fileManager.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try fileManager.createDirectory(at: parent, withIntermediateDirectories: true)
        defer { try? fileManager.removeItem(at: parent) }

        let source = parent.appendingPathComponent("source", isDirectory: true)
        let modules = source.appendingPathComponent("Modules", isDirectory: true)
        try fileManager.createDirectory(at: modules, withIntermediateDirectories: true)
        let manifest = """
        {
          "schemaVersion": 2,
          "id": "org.example.archivecheck",
          "name": "Archive Check",
          "version": "1.0.0",
          "target": { "platform": "ios", "game": "minecraft-bedrock", "minecraftVersions": ["1.26.71"] },
          "runtime": { "kind": "wasm", "entry": "Modules/main.wasm" }
        }
        """
        try Data(manifest.utf8).write(to: source.appendingPathComponent("mod.json"))
        try Data([0x00, 0x61, 0x73, 0x6D, 0x01, 0x00, 0x00, 0x00]).write(to: modules.appendingPathComponent("main.wasm"))

        let archive = parent.appendingPathComponent("archive.bemod")
        try fileManager.zipItem(at: source, to: archive, shouldKeepParent: false)
        let destination = parent.appendingPathComponent("Installed/org.example.archivecheck", isDirectory: true)
        try fileManager.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)

        let result = try InstallableModArchiveInstaller.install(archiveAt: archive, to: destination, fileManager: fileManager)
        XCTAssertEqual(result.manifest.id, "org.example.archivecheck")
        XCTAssertTrue(fileManager.fileExists(atPath: result.payloadURL.path))
        XCTAssertTrue(fileManager.fileExists(atPath: destination.appendingPathComponent("mod.json").path))
    }

    func testRejectsExistingDestinationWithoutOverwriting() throws {
        let parent = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: parent, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: parent) }
        let destination = parent.appendingPathComponent("installed", isDirectory: true)
        try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: true)
        XCTAssertThrowsError(try InstallableModArchiveInstaller.install(
            archiveAt: parent.appendingPathComponent("missing.bemod"),
            to: destination
        ))
        XCTAssertTrue(FileManager.default.fileExists(atPath: destination.path))
    }
}
