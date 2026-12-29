import Foundation
import XCTest
import ZIPFoundation
@testable import BedrockModCore

final class BeModPackageBuilderTests: XCTestCase {
    func testBuildProducesArchiveAcceptedByInstallInspector() throws {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let source = try makeResourcePackage(under: base)
        defer { try? FileManager.default.removeItem(at: base) }
        let output = base.appendingPathComponent("release.bemod")

        let manifest = try BeModPackageBuilder.build(from: source, to: output)

        XCTAssertEqual(manifest.id, "org.example.builder")
        XCTAssertTrue(FileManager.default.fileExists(atPath: output.path))
        let store = InstallableModPackageStore(rootURL: base.appendingPathComponent("Packages", isDirectory: true))
        XCTAssertEqual(try store.inspectArchive(at: output).id, manifest.id)
    }

    func testRejectsOutputInsideSourcePackage() throws {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let source = try makeResourcePackage(under: base)
        defer { try? FileManager.default.removeItem(at: base) }
        let output = source.appendingPathComponent("release.bemod")

        XCTAssertThrowsError(try BeModPackageBuilder.build(from: source, to: output)) { error in
            XCTAssertEqual(error as? BeModPackageBuilderError, .outputInsideSourcePackage)
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: output.path))
    }

    func testExistingOutputIsNeverOverwritten() throws {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let source = try makeResourcePackage(under: base)
        defer { try? FileManager.default.removeItem(at: base) }
        let output = base.appendingPathComponent("release.bemod")
        let original = Data("keep existing artifact".utf8)
        try original.write(to: output)

        XCTAssertThrowsError(try BeModPackageBuilder.build(from: source, to: output)) { error in
            XCTAssertEqual(error as? BeModPackageBuilderError, .outputAlreadyExists)
        }
        XCTAssertEqual(try Data(contentsOf: output), original)
    }


    func testRejectsSymlinkedOutputParent() throws {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let source = try makeResourcePackage(under: base)
        defer { try? FileManager.default.removeItem(at: base) }
        let realParent = base.appendingPathComponent("real-output", isDirectory: true)
        let linkedParent = base.appendingPathComponent("linked-output", isDirectory: true)
        try FileManager.default.createDirectory(at: realParent, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: linkedParent, withDestinationURL: realParent)

        XCTAssertThrowsError(try BeModPackageBuilder.build(
            from: source,
            to: linkedParent.appendingPathComponent("release.bemod")
        )) { error in
            XCTAssertEqual(error as? BeModPackageBuilderError, .unsafeOutputParent)
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: realParent.appendingPathComponent("release.bemod").path))
    }

    func testRejectsDanglingSymlinkAtOutputPath() throws {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let source = try makeResourcePackage(under: base)
        defer { try? FileManager.default.removeItem(at: base) }
        let output = base.appendingPathComponent("release.bemod")
        let missingTarget = base.appendingPathComponent("not-created.bemod")
        try FileManager.default.createSymbolicLink(at: output, withDestinationURL: missingTarget)

        XCTAssertThrowsError(try BeModPackageBuilder.build(from: source, to: output)) { error in
            XCTAssertEqual(error as? BeModPackageBuilderError, .unsafeOutputTarget)
        }
        XCTAssertTrue((try output.resourceValues(forKeys: [.isSymbolicLinkKey])).isSymbolicLink == true)
        XCTAssertFalse(FileManager.default.fileExists(atPath: missingTarget.path))
    }

    private func makeResourcePackage(under base: URL) throws -> URL {
        let package = base.appendingPathComponent("SourcePackage", isDirectory: true)
        let texts = package.appendingPathComponent("Resources/texts", isDirectory: true)
        try FileManager.default.createDirectory(at: texts, withIntermediateDirectories: true)
        let manifest = """
        {
          "schemaVersion": 2,
          "id": "org.example.builder",
          "name": "Builder Example",
          "version": "1.0.0",
          "target": { "platform": "ios", "game": "minecraft-bedrock", "minecraftVersions": ["1.26.71"] },
          "runtime": { "kind": "resources", "entry": "Resources" }
        }
        """
        try Data(manifest.utf8).write(to: package.appendingPathComponent("mod.json"))
        try Data("example.key=hello".utf8).write(to: texts.appendingPathComponent("en_US.lang"))
        return package
    }
}
