import XCTest
import CryptoKit
import ZIPFoundation
@testable import BedrockModCore

final class BeModDataPackageInspectorTests: XCTestCase {
    private func makePackage(
        under base: URL,
        payload: Data = Data("example.key=hello".utf8),
        extraFile: Bool = false,
        checksumOverride: String? = nil,
        contentKind: String = "localization",
        resourcePath: String = "Resources/texts/en_US.lang"
    ) throws -> URL {
        let root = base.appendingPathComponent("Example.bedatapack", isDirectory: true)
        let resource = root.appendingPathComponent(resourcePath)
        try FileManager.default.createDirectory(at: resource.deletingLastPathComponent(), withIntermediateDirectories: true)
        try payload.write(to: resource)
        if extraFile {
            let extra = root.appendingPathComponent("Resources/extra.txt")
            try FileManager.default.createDirectory(at: extra.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data("unlisted".utf8).write(to: extra)
        }
        let digest = SHA256.hash(data: payload).map { String(format: "%02x", $0) }.joined()
        let checksum = checksumOverride ?? digest
        let manifest = """
        {
          "schemaVersion": 1,
          "id": "org.example.language",
          "name": "Example Language",
          "version": "1.0.0",
          "target": {
            "platform": "ios",
            "game": "minecraft-bedrock",
            "minecraftVersions": ["1.26.71"]
          },
          "content": { "root": "Resources", "kind": "\(contentKind)" },
          "files": [
            { "path": "\(resourcePath)", "sha256": "\(checksum)", "size": \(payload.count) }
          ]
        }
        """
        try Data(manifest.utf8).write(to: root.appendingPathComponent("bedatapack.json"))
        return root
    }

    func testInspectsValidDataPackageAndVerifiesDigest() throws {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: base) }

        let package = try makePackage(under: base)
        let result = try BeModDataPackageInspector.inspect(extractedPackageAt: package)
        XCTAssertEqual(result.manifest.id, "org.example.language")
        XCTAssertEqual(result.manifest.files.count, 1)
        XCTAssertTrue(FileManager.default.fileExists(atPath: result.resourceURL.path))
    }

    func testInspectsValidNestedResourceDirectory() throws {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: base) }

        let package = try makePackage(
            under: base,
            payload: Data("{\"format_version\":\"1.12.0\",\"minecraft:geometry\":[]}".utf8),
            contentKind: "resource",
            resourcePath: "Resources/models/entity.json"
        )
        let result = try BeModDataPackageInspector.inspect(extractedPackageAt: package)
        XCTAssertEqual(result.manifest.files.first?.path, "Resources/models/entity.json")
    }

    func testRejectsChecksumMismatch() throws {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: base) }

        let package = try makePackage(under: base, checksumOverride: String(repeating: "0", count: 64))
        XCTAssertThrowsError(try BeModDataPackageInspector.inspect(extractedPackageAt: package)) { error in
            XCTAssertEqual(error as? BeModDataPackageError, .checksumMismatch("Resources/texts/en_US.lang"))
        }
    }

    func testRejectsUnlistedPayloadFile() throws {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: base) }

        let package = try makePackage(under: base, extraFile: true)
        XCTAssertThrowsError(try BeModDataPackageInspector.inspect(extractedPackageAt: package))
    }

    func testRejectsManifestPathTraversal() throws {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: base) }

        let package = try makePackage(under: base)
        let manifestURL = package.appendingPathComponent("bedatapack.json")
        let original = try String(contentsOf: manifestURL, encoding: .utf8)
        try original.replacingOccurrences(of: "Resources/texts/en_US.lang", with: "Resources/../outside.lang")
            .write(to: manifestURL, atomically: true, encoding: .utf8)
        XCTAssertThrowsError(try BeModDataPackageInspector.inspect(extractedPackageAt: package))
    }
    func testRejectsFileUsedAsDirectoryPrefix() throws {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: base) }

        let package = try makePackage(under: base)
        let manifestURL = package.appendingPathComponent("bedatapack.json")
        let originalData = try Data(contentsOf: manifestURL)
        var manifest = try XCTUnwrap(JSONSerialization.jsonObject(with: originalData) as? [String: Any])
        var files = try XCTUnwrap(manifest["files"] as? [[String: Any]])
        files.append([
            "path": "Resources/texts",
            "sha256": String(repeating: "0", count: 64),
            "size": 1
        ])
        manifest["files"] = files
        let conflicting = try JSONSerialization.data(withJSONObject: manifest, options: [.prettyPrinted, .sortedKeys])
        try conflicting.write(to: manifestURL, options: .atomic)
        XCTAssertThrowsError(try BeModDataPackageInspector.inspect(extractedPackageAt: package)) { error in
            XCTAssertEqual(error as? BeModDataPackageError, .pathCollision("Resources/texts"))
        }
    }


    func testArchiveInspectorExtractsAndValidatesPackage() throws {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: base) }

        let package = try makePackage(under: base)
        let archive = base.appendingPathComponent("Example-archive.zip")
        try FileManager.default.zipItem(at: package, to: archive, shouldKeepParent: false)
        let destination = base.appendingPathComponent("Extracted", isDirectory: true)
        let inspected = try BeModDataPackageArchiveInspector.inspect(
            archiveAt: archive,
            extractingTo: destination
        )
        XCTAssertEqual(inspected.manifest.id, "org.example.language")
        XCTAssertTrue(FileManager.default.fileExists(
            atPath: destination.appendingPathComponent("Resources/texts/en_US.lang").path
        ))
    }



    func testDataPackageStoreInstallsListsAndRemovesValidatedPackage() throws {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: base) }

        let package = try makePackage(under: base)
        let archive = base.appendingPathComponent("Example-archive.zip")
        try FileManager.default.zipItem(at: package, to: archive, shouldKeepParent: false)
        let store = BeModDataPackageStore(rootURL: base.appendingPathComponent("DataPackages", isDirectory: true))

        let installed = try store.install(archiveAt: archive)
        XCTAssertEqual(installed.manifest.id, "org.example.language")
        XCTAssertEqual(try store.installedPackages().map { $0.manifest.id }, ["org.example.language"])
        try store.remove(id: "org.example.language", version: "1.0.0")
        XCTAssertTrue(try store.installedPackages().isEmpty)
    }

    func testDataPackageStoreRejectsDuplicateWithoutRemovingExistingPackage() throws {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: base) }

        let package = try makePackage(under: base)
        let archive = base.appendingPathComponent("Example-archive.zip")
        try FileManager.default.zipItem(at: package, to: archive, shouldKeepParent: false)
        let store = BeModDataPackageStore(rootURL: base.appendingPathComponent("DataPackages", isDirectory: true))
        _ = try store.install(archiveAt: archive)

        XCTAssertThrowsError(try store.install(archiveAt: archive)) { error in
            XCTAssertEqual(error as? BeModDataPackageStoreError, .duplicatePackage("org.example.language", "1.0.0"))
        }
        XCTAssertEqual(try store.installedPackages().count, 1)
    }


    func testIncomingDataPackageIsInstalledAndMovedToImported() throws {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: base) }

        let package = try makePackage(under: base)
        let incoming = base.appendingPathComponent("Incoming", isDirectory: true)
        try FileManager.default.createDirectory(at: incoming, withIntermediateDirectories: true)
        let archive = incoming.appendingPathComponent("Language.bedatapack")
        try FileManager.default.zipItem(at: package, to: archive, shouldKeepParent: false)

        let store = BeModDataPackageStore(rootURL: base.appendingPathComponent("DataPackages", isDirectory: true))
        XCTAssertTrue(try store.importIncomingArchivesBestEffort().isEmpty)
        XCTAssertEqual(try store.installedPackages().map { $0.manifest.id }, ["org.example.language"])
        XCTAssertFalse(FileManager.default.fileExists(atPath: archive.path))

        let imported = base.appendingPathComponent("Imported", isDirectory: true)
        let archivedFiles = try FileManager.default.contentsOfDirectory(at: imported, includingPropertiesForKeys: nil)
        XCTAssertEqual(archivedFiles.map { $0.lastPathComponent }, ["Language.bedatapack"])
    }

    func testInvalidIncomingDataPackageRemainsAvailableForInspection() throws {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: base) }

        let incoming = base.appendingPathComponent("Incoming", isDirectory: true)
        try FileManager.default.createDirectory(at: incoming, withIntermediateDirectories: true)
        let archive = incoming.appendingPathComponent("broken.bedatapack")
        try Data("not a zip archive".utf8).write(to: archive)

        let store = BeModDataPackageStore(rootURL: base.appendingPathComponent("DataPackages", isDirectory: true))
        let issues = try store.importIncomingArchivesBestEffort()
        XCTAssertEqual(issues.count, 1)
        XCTAssertEqual(issues.first?.fileName, "broken.bedatapack")
        XCTAssertTrue(FileManager.default.fileExists(atPath: archive.path))
        XCTAssertTrue(try store.installedPackages().isEmpty)
    }

    func testDuplicateIncomingDataPackageMovesToImportedWithoutReplacingExisting() throws {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: base) }

        let package = try makePackage(under: base)
        let originalArchive = base.appendingPathComponent("Original.bedatapack")
        try FileManager.default.zipItem(at: package, to: originalArchive, shouldKeepParent: false)
        let store = BeModDataPackageStore(rootURL: base.appendingPathComponent("DataPackages", isDirectory: true))
        _ = try store.install(archiveAt: originalArchive)

        let incoming = base.appendingPathComponent("Incoming", isDirectory: true)
        try FileManager.default.createDirectory(at: incoming, withIntermediateDirectories: true)
        let duplicate = incoming.appendingPathComponent("Duplicate.bedatapack")
        try FileManager.default.copyItem(at: originalArchive, to: duplicate)

        XCTAssertTrue(try store.importIncomingArchivesBestEffort().isEmpty)
        XCTAssertEqual(try store.installedPackages().count, 1)
        XCTAssertFalse(FileManager.default.fileExists(atPath: duplicate.path))
        let imported = base.appendingPathComponent("Imported", isDirectory: true)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(at: imported, includingPropertiesForKeys: nil).count, 1)
    }



    func testRejectsNonLocalizationAssetInLocalizationPackage() throws {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: base) }

        let package = try makePackage(under: base)
        let manifestURL = package.appendingPathComponent("bedatapack.json")
        let original = try String(contentsOf: manifestURL, encoding: .utf8)
        try original.replacingOccurrences(of: "Resources/texts/en_US.lang", with: "Resources/texts/payload.json")
            .write(to: manifestURL, atomically: true, encoding: .utf8)

        XCTAssertThrowsError(try BeModDataPackageInspector.inspect(extractedPackageAt: package)) { error in
            XCTAssertEqual(error as? BeModDataPackageError, .unsupportedResourceType("Resources/texts/payload.json"))
        }
    }

    func testRejectsUnknownResourceDirectoryInMixedPackage() throws {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: base) }

        let package = try makePackage(under: base)
        let manifestURL = package.appendingPathComponent("bedatapack.json")
        let original = try String(contentsOf: manifestURL, encoding: .utf8)
        let mixed = original
            .replacingOccurrences(of: "\"kind\": \"localization\"", with: "\"kind\": \"mixed\"")
            .replacingOccurrences(of: "Resources/texts/en_US.lang", with: "Resources/unknown/payload.json")
        try mixed.write(to: manifestURL, atomically: true, encoding: .utf8)

        XCTAssertThrowsError(try BeModDataPackageInspector.inspect(extractedPackageAt: package)) { error in
            XCTAssertEqual(error as? BeModDataPackageError, .unsupportedResourceType("Resources/unknown/payload.json"))
        }
    }


    func testRejectsMalformedLocalizationPayload() throws {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: base) }

        let package = try makePackage(under: base, payload: Data("not a localization entry".utf8))
        XCTAssertThrowsError(try BeModDataPackageInspector.inspect(extractedPackageAt: package)) { error in
            XCTAssertEqual(error as? BeModDataPackageError, .invalidResourcePayload("Resources/texts/en_US.lang"))
        }
    }

    func testRejectsMalformedConfigurationJSON() throws {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: base) }

        let package = try makePackage(
            under: base,
            payload: Data("{ invalid json".utf8),
            contentKind: "configuration",
            resourcePath: "Resources/config/settings.json"
        )
        XCTAssertThrowsError(try BeModDataPackageInspector.inspect(extractedPackageAt: package)) { error in
            XCTAssertEqual(error as? BeModDataPackageError, .invalidResourcePayload("Resources/config/settings.json"))
        }
    }


    func testRejectsNestedLocalizationPath() throws {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: base) }

        let package = try makePackage(
            under: base,
            contentKind: "localization",
            resourcePath: "Resources/texts/nested/en_US.lang"
        )
        XCTAssertThrowsError(try BeModDataPackageInspector.inspect(extractedPackageAt: package)) { error in
            XCTAssertEqual(error as? BeModDataPackageError, .unsupportedResourceType("Resources/texts/nested/en_US.lang"))
        }
    }


    func testRejectsBedrockModelJSONWithoutFormatVersion() throws {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: base) }

        let package = try makePackage(
            under: base,
            payload: Data("{\"minecraft:geometry\":[]}".utf8),
            contentKind: "resource",
            resourcePath: "Resources/models/entity.json"
        )
        XCTAssertThrowsError(try BeModDataPackageInspector.inspect(extractedPackageAt: package)) { error in
            XCTAssertEqual(error as? BeModDataPackageError, .invalidResourcePayload("Resources/models/entity.json"))
        }
    }

    func testRejectsBedrockModelJSONWithWrongRootType() throws {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: base) }

        let package = try makePackage(
            under: base,
            payload: Data("{\"format_version\":\"1.12.0\",\"minecraft:geometry\":{}}".utf8),
            contentKind: "resource",
            resourcePath: "Resources/models/entity.json"
        )
        XCTAssertThrowsError(try BeModDataPackageInspector.inspect(extractedPackageAt: package)) { error in
            XCTAssertEqual(error as? BeModDataPackageError, .invalidResourcePayload("Resources/models/entity.json"))
        }
    }


}
