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


    func testRejectsUnknownInstallablePackagePermission() throws {
        let fileManager = FileManager.default
        let base = fileManager.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try fileManager.createDirectory(at: base, withIntermediateDirectories: true)
        defer { try? fileManager.removeItem(at: base) }
        let source = base.appendingPathComponent("Source", isDirectory: true)
        let resources = source.appendingPathComponent("Resources", isDirectory: true)
        try fileManager.createDirectory(at: resources, withIntermediateDirectories: true)
        let manifest = """
        {
          "schemaVersion": 2,
          "id": "org.example.unknownpermission",
          "name": "Unknown Permission",
          "version": "1.0.0",
          "target": { "platform": "ios", "game": "minecraft-bedrock", "minecraftVersions": ["1.26.71"] },
          "runtime": { "kind": "resources", "entry": "Resources" },
          "permissions": [{ "id": "permission.root.access", "reason": "Not allowed" }]
        }
        """
        try Data(manifest.utf8).write(to: source.appendingPathComponent("mod.json"))
        let archive = base.appendingPathComponent("unknown-permission.bemod")
        try fileManager.zipItem(at: source, to: archive, shouldKeepParent: false)
        XCTAssertThrowsError(try InstallableModPackageStore(
            rootURL: base.appendingPathComponent("Packages", isDirectory: true)
        ).inspectArchive(at: archive)) { error in
            XCTAssertEqual(error as? InstallableModPackageError, .unknownPermission("permission.root.access"))
        }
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
        let outside = root.deletingLastPathComponent().appendingPathComponent("preserve-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: outside, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: outside) }

        let store = InstallableModPackageStore(rootURL: root)
        XCTAssertThrowsError(try store.remove(modID: "../\(outside.lastPathComponent)", version: "1.0.0"))
        XCTAssertThrowsError(try store.remove(modID: "org.example.safe", version: "../../outside"))
        XCTAssertTrue(FileManager.default.fileExists(atPath: outside.path))
    }

    func testArchiveStoreInstallAndDuplicateCleanup() throws {
        let fileManager = FileManager.default
        let base = fileManager.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let root = base.appendingPathComponent("Packages", isDirectory: true)
        let source = base.appendingPathComponent("Source", isDirectory: true)
        let resources = source.appendingPathComponent("Resources", isDirectory: true)
        try fileManager.createDirectory(at: resources, withIntermediateDirectories: true)
        defer { try? fileManager.removeItem(at: base) }

        let manifest = """
        {
          "schemaVersion": 2,
          "id": "org.example.storearchive",
          "name": "Store Archive",
          "version": "1.0.0",
          "target": { "platform": "ios", "game": "minecraft-bedrock", "minecraftVersions": ["1.26.71"] },
          "runtime": { "kind": "resources", "entry": "Resources" }
        }
        """
        try Data(manifest.utf8).write(to: source.appendingPathComponent("mod.json"))
        try Data([1, 2, 3]).write(to: resources.appendingPathComponent("asset.bin"))

        let archive = base.appendingPathComponent("store-package.bemod")
        try fileManager.zipItem(at: source, to: archive, shouldKeepParent: false)
        let store = InstallableModPackageStore(rootURL: root)

        let installed = try store.install(archiveAt: archive)
        XCTAssertEqual(installed.manifest.id, "org.example.storearchive")
        XCTAssertTrue(fileManager.fileExists(atPath: installed.payloadURL.appendingPathComponent("asset.bin").path))
        XCTAssertEqual(try store.installedPackages().map { $0.manifest.id }, ["org.example.storearchive"])

        XCTAssertThrowsError(try store.install(archiveAt: archive))
        let rootEntries = try fileManager.contentsOfDirectory(atPath: root.path)
        XCTAssertEqual(rootEntries, ["org.example.storearchive"])
        XCTAssertEqual(try store.installedPackages().count, 1)
    }

    func testDiscoversBemodDroppedIntoFilesIncomingFolder() throws {
        let fileManager = FileManager.default
        let base = fileManager.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let sharedRoot = base.appendingPathComponent("BedrockIOSMods", isDirectory: true)
        let root = sharedRoot.appendingPathComponent("Packages", isDirectory: true)
        let incoming = sharedRoot.appendingPathComponent("Incoming", isDirectory: true)
        let source = base.appendingPathComponent("Source", isDirectory: true)
        let resources = source.appendingPathComponent("Resources", isDirectory: true)
        try fileManager.createDirectory(at: resources, withIntermediateDirectories: true)
        try fileManager.createDirectory(at: incoming, withIntermediateDirectories: true)
        defer { try? fileManager.removeItem(at: base) }

        let manifest = """
        {
          "schemaVersion": 2,
          "id": "org.example.filesdrop",
          "name": "Files Drop",
          "version": "1.0.0",
          "target": { "platform": "ios", "game": "minecraft-bedrock", "minecraftVersions": ["1.26.71"] },
          "runtime": { "kind": "resources", "entry": "Resources" }
        }
        """
        try Data(manifest.utf8).write(to: source.appendingPathComponent("mod.json"))
        try Data([4, 5, 6]).write(to: resources.appendingPathComponent("asset.bin"))
        let archive = incoming.appendingPathComponent("files-drop.bemod")
        try fileManager.zipItem(at: source, to: archive, shouldKeepParent: false)

        let store = InstallableModPackageStore(rootURL: root)
        let found = try store.installedPackages()
        XCTAssertEqual(found.map { $0.manifest.id }, ["org.example.filesdrop"])
        XCTAssertTrue(fileManager.fileExists(atPath: root.appendingPathComponent("org.example.filesdrop/1.0.0/mod.json").path))
        XCTAssertTrue(fileManager.fileExists(atPath: sharedRoot.appendingPathComponent("Imported/files-drop.bemod").path))
        XCTAssertFalse(fileManager.fileExists(atPath: archive.path))
    }

    func testRemovesAbandonedPrivateInstallDirectoriesDuringDiscovery() throws {
        let fileManager = FileManager.default
        let base = fileManager.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let root = base.appendingPathComponent("BedrockIOSMods/Packages", isDirectory: true)
        try fileManager.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? fileManager.removeItem(at: base) }

        let abandonedStaging = root.appendingPathComponent(".bemod-staging-crash", isDirectory: true)
        let abandonedIncoming = root.appendingPathComponent(".incoming-crash", isDirectory: true)
        let unrelatedHiddenDirectory = root.appendingPathComponent(".user-hidden", isDirectory: true)
        let activeStaging = root.appendingPathComponent(".bemod-staging-active", isDirectory: true)
        for directory in [abandonedStaging, abandonedIncoming, unrelatedHiddenDirectory, activeStaging] {
            try fileManager.createDirectory(at: directory, withIntermediateDirectories: false)
        }
        let staleDate = Date(timeIntervalSinceNow: -48 * 60 * 60)
        for directory in [abandonedStaging, abandonedIncoming] {
            try fileManager.setAttributes([.modificationDate: staleDate], ofItemAtPath: directory.path)
        }

        _ = try InstallableModPackageStore(rootURL: root, fileManager: fileManager).installedPackagesWithImportReport()

        XCTAssertFalse(fileManager.fileExists(atPath: abandonedStaging.path))
        XCTAssertFalse(fileManager.fileExists(atPath: abandonedIncoming.path))
        XCTAssertTrue(fileManager.fileExists(atPath: unrelatedHiddenDirectory.path))
        XCTAssertTrue(fileManager.fileExists(atPath: activeStaging.path), "Fresh staging directories must not be removed")
    }

    func testLeavesInvalidIncomingArchiveForInspection() throws {
        let fileManager = FileManager.default
        let base = fileManager.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let sharedRoot = base.appendingPathComponent("BedrockIOSMods", isDirectory: true)
        let root = sharedRoot.appendingPathComponent("Packages", isDirectory: true)
        let incoming = sharedRoot.appendingPathComponent("Incoming", isDirectory: true)
        try fileManager.createDirectory(at: incoming, withIntermediateDirectories: true)
        defer { try? fileManager.removeItem(at: base) }

        let invalid = incoming.appendingPathComponent("not-a-package.bemod")
        try Data("not a ZIP archive".utf8).write(to: invalid)

        let scan = try InstallableModPackageStore(rootURL: root).installedPackagesWithImportReport()
        XCTAssertTrue(scan.packages.isEmpty)
        XCTAssertEqual(scan.incomingIssues.first?.fileName, "not-a-package.bemod")
        XCTAssertTrue(scan.incomingIssues.first?.reason.localizedCaseInsensitiveContains("zip") == true)
        XCTAssertTrue(fileManager.fileExists(atPath: invalid.path), "Invalid archives must remain available for inspection")
    }

    func testMovesDuplicateIncomingArchiveToImportedWithoutDuplicatingPackage() throws {
        let fileManager = FileManager.default
        let base = fileManager.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let sharedRoot = base.appendingPathComponent("BedrockIOSMods", isDirectory: true)
        let root = sharedRoot.appendingPathComponent("Packages", isDirectory: true)
        let incoming = sharedRoot.appendingPathComponent("Incoming", isDirectory: true)
        let source = base.appendingPathComponent("Source", isDirectory: true)
        let resources = source.appendingPathComponent("Resources", isDirectory: true)
        try fileManager.createDirectory(at: resources, withIntermediateDirectories: true)
        try fileManager.createDirectory(at: incoming, withIntermediateDirectories: true)
        defer { try? fileManager.removeItem(at: base) }

        let manifest = """
        {
          "schemaVersion": 2,
          "id": "org.example.duplicateincoming",
          "name": "Duplicate Incoming",
          "version": "1.0.0",
          "target": { "platform": "ios", "game": "minecraft-bedrock", "minecraftVersions": ["1.26.71"] },
          "runtime": { "kind": "resources", "entry": "Resources" }
        }
        """
        try Data(manifest.utf8).write(to: source.appendingPathComponent("mod.json"))
        try Data([7, 8, 9]).write(to: resources.appendingPathComponent("asset.bin"))
        let original = base.appendingPathComponent("original.bemod")
        try fileManager.zipItem(at: source, to: original, shouldKeepParent: false)

        let store = InstallableModPackageStore(rootURL: root)
        _ = try store.install(archiveAt: original)
        let duplicate = incoming.appendingPathComponent("duplicate.bemod")
        try fileManager.copyItem(at: original, to: duplicate)

        let found = try store.installedPackages()
        XCTAssertEqual(found.map { $0.manifest.id }, ["org.example.duplicateincoming"])
        XCTAssertFalse(fileManager.fileExists(atPath: duplicate.path))
        XCTAssertTrue(fileManager.fileExists(atPath: sharedRoot.appendingPathComponent("Imported/duplicate.bemod").path))
    }


    func testConcurrentStoreInstancesSerializeDuplicateInstall() throws {
        let fileManager = FileManager.default
        let base = fileManager.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let root = base.appendingPathComponent("Packages", isDirectory: true)
        let source = base.appendingPathComponent("Source", isDirectory: true)
        let resources = source.appendingPathComponent("Resources", isDirectory: true)
        try fileManager.createDirectory(at: resources, withIntermediateDirectories: true)
        defer { try? fileManager.removeItem(at: base) }

        let manifest = """
        {
          "schemaVersion": 2,
          "id": "org.example.concurrent",
          "name": "Concurrent Store",
          "version": "1.0.0",
          "target": { "platform": "ios", "game": "minecraft-bedrock", "minecraftVersions": ["1.26.71"] },
          "runtime": { "kind": "resources", "entry": "Resources" }
        }
        """
        try Data(manifest.utf8).write(to: source.appendingPathComponent("mod.json"))
        try Data([1, 2, 3]).write(to: resources.appendingPathComponent("asset.bin"))
        let archive = base.appendingPathComponent("concurrent.bemod")
        try fileManager.zipItem(at: source, to: archive, shouldKeepParent: false)

        let resultLock = NSLock()
        var successfulInstalls = 0
        var duplicateFailures = 0
        var unexpectedFailures: [String] = []
        DispatchQueue.concurrentPerform(iterations: 2) { _ in
            let store = InstallableModPackageStore(rootURL: root)
            do {
                _ = try store.install(archiveAt: archive)
                resultLock.lock()
                successfulInstalls += 1
                resultLock.unlock()
            } catch let error as InstallableModPackageStoreError {
                resultLock.lock()
                if case .duplicatePackage = error {
                    duplicateFailures += 1
                } else {
                    unexpectedFailures.append(error.description)
                }
                resultLock.unlock()
            } catch {
                resultLock.lock()
                unexpectedFailures.append(String(describing: error))
                resultLock.unlock()
            }
        }

        XCTAssertEqual(successfulInstalls, 1)
        XCTAssertEqual(duplicateFailures, 1)
        XCTAssertTrue(unexpectedFailures.isEmpty, unexpectedFailures.joined(separator: "; "))
        XCTAssertEqual(try InstallableModPackageStore(rootURL: root).installedPackages().count, 1)
    }

    func testDirectInstallRejectsSymlinkedSharedRoot() throws {
        let fileManager = FileManager.default
        let base = fileManager.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let outside = base.appendingPathComponent("outside", isDirectory: true)
        let sharedRoot = base.appendingPathComponent("BedrockIOSMods", isDirectory: true)
        try fileManager.createDirectory(at: outside, withIntermediateDirectories: true)
        defer { try? fileManager.removeItem(at: base) }
        try fileManager.createSymbolicLink(at: sharedRoot, withDestinationURL: outside)

        let store = InstallableModPackageStore(
            rootURL: sharedRoot.appendingPathComponent("Packages", isDirectory: true)
        )
        let missingArchive = base.appendingPathComponent("not-used.bemod")
        XCTAssertThrowsError(try store.install(archiveAt: missingArchive)) { error in
            XCTAssertEqual(error as? InstallableModPackageStoreError, .unsafeStoreDirectory)
        }
        XCTAssertTrue(try fileManager.contentsOfDirectory(atPath: outside.path).isEmpty)
    }


    func testRejectsUnexpectedRootEntryInInstallablePackage() throws {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let package = base.appendingPathComponent("Package", isDirectory: true)
        let resources = package.appendingPathComponent("Resources", isDirectory: true)
        try FileManager.default.createDirectory(at: resources, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: base) }

        let manifest = """
        {
          "schemaVersion": 2,
          "id": "org.example.exacttree",
          "name": "Exact Tree",
          "version": "1.0.0",
          "target": { "platform": "ios", "game": "minecraft-bedrock", "minecraftVersions": ["1.26.71"] },
          "runtime": { "kind": "resources", "entry": "Resources" }
        }
        """
        try Data(manifest.utf8).write(to: package.appendingPathComponent("mod.json"))
        try Data([1, 2, 3]).write(to: resources.appendingPathComponent("asset.bin"))
        try Data("unlisted".utf8).write(to: package.appendingPathComponent("README.md"))

        XCTAssertThrowsError(try InstallableModPackageInspector.inspect(extractedPackageAt: package)) { error in
            XCTAssertEqual(error as? InstallableModPackageError, .unexpectedPackageEntry("README.md"))
        }
    }

    func testRejectsScriptSidecarInResourcePackage() throws {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let package = base.appendingPathComponent("Package", isDirectory: true)
        let resources = package.appendingPathComponent("Resources", isDirectory: true)
        try FileManager.default.createDirectory(at: resources, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: base) }

        let manifest = """
        {
          "schemaVersion": 2,
          "id": "org.example.scriptpayload",
          "name": "Script Payload",
          "version": "1.0.0",
          "target": { "platform": "ios", "game": "minecraft-bedrock", "minecraftVersions": ["1.26.71"] },
          "runtime": { "kind": "resources", "entry": "Resources" }
        }
        """
        try Data(manifest.utf8).write(to: package.appendingPathComponent("mod.json"))
        try Data("console.log('not allowed')".utf8).write(to: resources.appendingPathComponent("loader.js"))

        XCTAssertThrowsError(try InstallableModPackageInspector.inspect(extractedPackageAt: package)) { error in
            XCTAssertEqual(error as? InstallableModPackageError, .nativeCodeNotAllowed("Resources/loader.js"))
        }
    }

    func testRejectsUnlistedWasmModuleBesideDeclaredEntry() throws {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let package = base.appendingPathComponent("Package", isDirectory: true)
        let modules = package.appendingPathComponent("Modules", isDirectory: true)
        try FileManager.default.createDirectory(at: modules, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: base) }

        let manifest = """
        {
          "schemaVersion": 2,
          "id": "org.example.wasmextra",
          "name": "WASM Extra",
          "version": "1.0.0",
          "target": { "platform": "ios", "game": "minecraft-bedrock", "minecraftVersions": ["1.26.71"] },
          "runtime": { "kind": "wasm", "entry": "Modules/main.wasm" }
        }
        """
        let validHeader = Data([0x00, 0x61, 0x73, 0x6D, 0x01, 0x00, 0x00, 0x00])
        try Data(manifest.utf8).write(to: package.appendingPathComponent("mod.json"))
        try validHeader.write(to: modules.appendingPathComponent("main.wasm"))
        try validHeader.write(to: modules.appendingPathComponent("extra.wasm"))

        XCTAssertThrowsError(try InstallableModPackageInspector.inspect(extractedPackageAt: package)) { error in
            XCTAssertEqual(error as? InstallableModPackageError, .unexpectedPackageEntry("Modules/extra.wasm"))
        }
    }


    func testIncomingPermissionBearingPackageWaitsForExplicitPickerConsent() throws {
        let fileManager = FileManager.default
        let base = fileManager.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let sharedRoot = base.appendingPathComponent("BedrockIOSMods", isDirectory: true)
        let root = sharedRoot.appendingPathComponent("Packages", isDirectory: true)
        let incoming = sharedRoot.appendingPathComponent("Incoming", isDirectory: true)
        let source = base.appendingPathComponent("Source", isDirectory: true)
        let resources = source.appendingPathComponent("Resources", isDirectory: true)
        try fileManager.createDirectory(at: resources, withIntermediateDirectories: true)
        try fileManager.createDirectory(at: incoming, withIntermediateDirectories: true)
        defer { try? fileManager.removeItem(at: base) }

        let manifest = """
        {
          "schemaVersion": 2,
          "id": "org.example.permissiondrop",
          "name": "Permission Drop",
          "version": "1.0.0",
          "target": { "platform": "ios", "game": "minecraft-bedrock", "minecraftVersions": ["1.26.71"] },
          "runtime": { "kind": "resources", "entry": "Resources" },
          "permissions": [
            { "id": "permission.player.modify", "reason": "Modify player state" }
          ]
        }
        """
        try Data(manifest.utf8).write(to: source.appendingPathComponent("mod.json"))
        try Data([1, 2, 3]).write(to: resources.appendingPathComponent("asset.bin"))
        let archive = incoming.appendingPathComponent("permission-drop.bemod")
        try fileManager.zipItem(at: source, to: archive, shouldKeepParent: false)

        let store = InstallableModPackageStore(rootURL: root)
        let scan = try store.installedPackagesWithImportReport()
        XCTAssertTrue(scan.packages.isEmpty)
        XCTAssertEqual(scan.incomingIssues.count, 1)
        XCTAssertTrue(scan.incomingIssues[0].reason.contains("Mod Menu picker"))
        XCTAssertTrue(fileManager.fileExists(atPath: archive.path))
        XCTAssertFalse(fileManager.fileExists(
            atPath: root.appendingPathComponent("org.example.permissiondrop/1.0.0").path
        ))

        // Simulate the user's explicit picker import after reviewing permissions.
        _ = try store.install(archiveAt: archive)
        let afterManualImport = try store.installedPackagesWithImportReport()
        XCTAssertEqual(afterManualImport.packages.count, 1)
        XCTAssertTrue(afterManualImport.incomingIssues.isEmpty)
        XCTAssertFalse(fileManager.fileExists(atPath: archive.path))
        XCTAssertTrue(fileManager.fileExists(
            atPath: sharedRoot.appendingPathComponent("Imported/permission-drop.bemod").path
        ))
    }


    func testRejectsExtractedPackageWithTooManyFilesystemEntries() throws {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let package = base.appendingPathComponent("Package", isDirectory: true)
        let resources = package.appendingPathComponent("Resources", isDirectory: true)
        try FileManager.default.createDirectory(at: resources, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: base) }

        let manifest = """
        {
          "schemaVersion": 2,
          "id": "org.example.toomanyfiles",
          "name": "Too Many Files",
          "version": "1.0.0",
          "target": { "platform": "ios", "game": "minecraft-bedrock", "minecraftVersions": ["1.26.71"] },
          "runtime": { "kind": "resources", "entry": "Resources" }
        }
        """
        try Data(manifest.utf8).write(to: package.appendingPathComponent("mod.json"))
        for index in 0..<2_047 {
            let file = resources.appendingPathComponent(String(format: "asset-%04d.bin", index))
            XCTAssertTrue(FileManager.default.createFile(atPath: file.path, contents: Data()))
        }

        XCTAssertThrowsError(try InstallableModPackageInspector.inspect(extractedPackageAt: package)) { error in
            XCTAssertEqual(error as? InstallableModPackageError, .tooManyPackageEntries)
        }
    }

}
