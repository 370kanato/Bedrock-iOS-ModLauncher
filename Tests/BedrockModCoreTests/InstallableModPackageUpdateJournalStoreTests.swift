import XCTest
import ZIPFoundation
@testable import BedrockModCore

final class InstallableModPackageUpdateJournalStoreTests: XCTestCase {
    func testPersistsPendingRecordAndMarksItCommitted() throws {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: base) }
        let store = InstallableModPackageUpdateJournalStore(fileURL: base.appendingPathComponent("state/update-journal.json"))
        let installed = InstallableModPackageReference(modID: "org.example.mod", version: "2.0.0")
        let previous = InstallableModPackageReference(modID: "org.example.mod", version: "1.0.0")
        let record = InstallableModPackageUpdateJournalRecord(
            installedPackage: installed,
            previousEnabledPackages: [previous]
        )

        try store.begin(record)
        XCTAssertEqual(try store.load(), record)
        try store.markCommitted(transactionID: record.transactionID)
        XCTAssertEqual(try store.load()?.phase, .committed)
        try store.clear()
        XCTAssertNil(try store.load())
    }

    func testRejectsSecondPendingTransaction() throws {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: base) }
        let store = InstallableModPackageUpdateJournalStore(fileURL: base.appendingPathComponent("journal.json"))
        let record = InstallableModPackageUpdateJournalRecord(
            installedPackage: .init(modID: "org.example.mod", version: "2.0.0"),
            previousEnabledPackages: []
        )
        try store.begin(record)
        XCTAssertThrowsError(try store.begin(record))
    }

    func testRecoveryRestoresPreviousActivationAndClearsPendingJournal() throws {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: base) }
        let activation = InstallableModPackageActivationStore(fileURL: base.appendingPathComponent("state/packages.json"))
        let journal = InstallableModPackageUpdateJournalStore(fileURL: base.appendingPathComponent("state/update-journal.json"))
        let packageStore = InstallableModPackageStore(rootURL: base.appendingPathComponent("Packages", isDirectory: true))
        let previous = InstallableModPackageReference(modID: "org.example.mod", version: "1.0.0")
        let unrelated = InstallableModPackageReference(modID: "org.example.other", version: "3.0.0")
        let installed = InstallableModPackageReference(modID: "org.example.mod", version: "2.0.0")
        _ = try activation.replaceEnabledPackages([installed, unrelated])
        try journal.begin(.init(installedPackage: installed, previousEnabledPackages: [previous, unrelated]))

        XCTAssertTrue(try journal.recover(activationStore: activation, packageStore: packageStore))
        XCTAssertEqual(Set(try activation.load().enabledPackages), Set([previous, unrelated]))
        XCTAssertNil(try journal.load())
    }

    func testRecoveryRestoresPreviousStateWhenCommittedPackageIsMissing() throws {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: base) }
        let activation = InstallableModPackageActivationStore(fileURL: base.appendingPathComponent("state/packages.json"))
        let journal = InstallableModPackageUpdateJournalStore(fileURL: base.appendingPathComponent("state/update-journal.json"))
        let packageStore = InstallableModPackageStore(rootURL: base.appendingPathComponent("Packages", isDirectory: true))
        let previous = InstallableModPackageReference(modID: "org.example.mod", version: "1.0.0")
        let installed = InstallableModPackageReference(modID: "org.example.mod", version: "2.0.0")
        _ = try activation.replaceEnabledPackages([installed])
        let record = InstallableModPackageUpdateJournalRecord(
            installedPackage: installed,
            previousEnabledPackages: [previous]
        )
        try journal.begin(record)
        try journal.markCommitted(transactionID: record.transactionID)

        // No package was installed at the recorded path. Recovery must not leave
        // the activation file pointing at a missing package.
        XCTAssertTrue(try journal.recover(activationStore: activation, packageStore: packageStore))
        XCTAssertEqual(try activation.load().enabledPackages, [previous])
        XCTAssertNil(try journal.load())
    }

    func testRecoveryRemovesNewlyOwnedPackageFromInterruptedActivation() throws {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: base) }
        let packageStore = InstallableModPackageStore(rootURL: base.appendingPathComponent("Packages", isDirectory: true))
        let activation = InstallableModPackageActivationStore(fileURL: base.appendingPathComponent("State/packages.json"))
        let journal = InstallableModPackageUpdateJournalStore(fileURL: base.appendingPathComponent("State/update-journal.json"))
        let previous = InstallableModPackageReference(modID: "org.example.mod", version: "1.0.0")
        let unrelated = InstallableModPackageReference(modID: "org.example.other", version: "3.0.0")
        let installed = InstallableModPackageReference(modID: "org.example.mod", version: "2.0.0")
        let archive = try makeResourcePackageArchive(in: base, modID: installed.modID, version: installed.version)
        _ = try packageStore.install(archiveAt: archive)
        _ = try activation.replaceEnabledPackages([installed, unrelated])
        let record = InstallableModPackageUpdateJournalRecord(
            installedPackage: installed,
            previousEnabledPackages: [previous, unrelated]
        )
        try journal.begin(record)
        try journal.recordPackageOwnership(
            transactionID: record.transactionID,
            packageExistedBeforeTransaction: false
        )

        XCTAssertTrue(try journal.recover(activationStore: activation, packageStore: packageStore))
        XCTAssertFalse(try packageStore.containsInstalledPackage(modID: installed.modID, version: installed.version))
        XCTAssertEqual(Set(try activation.load().enabledPackages), Set([previous, unrelated]))
        XCTAssertNil(try journal.load())
    }

    func testRecoveryKeepsCommittedPackageAndActivation() throws {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: base) }
        let packageStore = InstallableModPackageStore(rootURL: base.appendingPathComponent("Packages", isDirectory: true))
        let activation = InstallableModPackageActivationStore(fileURL: base.appendingPathComponent("State/packages.json"))
        let journal = InstallableModPackageUpdateJournalStore(fileURL: base.appendingPathComponent("State/update-journal.json"))
        let installed = InstallableModPackageReference(modID: "org.example.mod", version: "2.0.0")
        let archive = try makeResourcePackageArchive(in: base, modID: installed.modID, version: installed.version)
        _ = try packageStore.install(archiveAt: archive)
        _ = try activation.replaceEnabledPackages([installed])
        let record = InstallableModPackageUpdateJournalRecord(
            installedPackage: installed,
            previousEnabledPackages: []
        )
        try journal.begin(record)
        try journal.recordPackageOwnership(
            transactionID: record.transactionID,
            packageExistedBeforeTransaction: false
        )
        try journal.markCommitted(transactionID: record.transactionID)

        XCTAssertTrue(try journal.recover(activationStore: activation, packageStore: packageStore))
        XCTAssertTrue(try packageStore.containsInstalledPackage(modID: installed.modID, version: installed.version))
        XCTAssertEqual(try activation.load().enabledPackages, [installed])
        XCTAssertNil(try journal.load())
    }

    func testRecoveryPreservesPackageWhenOwnershipMarkerWasNotWritten() throws {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: base) }
        let packageStore = InstallableModPackageStore(rootURL: base.appendingPathComponent("Packages", isDirectory: true))
        let activation = InstallableModPackageActivationStore(fileURL: base.appendingPathComponent("State/packages.json"))
        let journal = InstallableModPackageUpdateJournalStore(fileURL: base.appendingPathComponent("State/update-journal.json"))
        let previous = InstallableModPackageReference(modID: "org.example.mod", version: "1.0.0")
        let installed = InstallableModPackageReference(modID: "org.example.mod", version: "2.0.0")
        let archive = try makeResourcePackageArchive(in: base, modID: installed.modID, version: installed.version)
        _ = try packageStore.install(archiveAt: archive)
        _ = try activation.replaceEnabledPackages([installed])
        try journal.begin(.init(
            installedPackage: installed,
            previousEnabledPackages: [previous],
            // Match the production pre-install journal: ownership is not known yet,
            // so recovery must conservatively preserve a package at this path.
            packageExistedBeforeTransaction: true
        ))

        XCTAssertTrue(try journal.recover(activationStore: activation, packageStore: packageStore))
        XCTAssertTrue(try packageStore.containsInstalledPackage(modID: installed.modID, version: installed.version))
        XCTAssertEqual(try activation.load().enabledPackages, [previous])
        XCTAssertNil(try journal.load())
    }

    func testRejectsSymlinkedJournalParentBeforeWriting() throws {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let outside = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: outside, withIntermediateDirectories: true)
        defer {
            try? FileManager.default.removeItem(at: base)
            try? FileManager.default.removeItem(at: outside)
        }
        let stateLink = base.appendingPathComponent("State", isDirectory: true)
        try FileManager.default.createSymbolicLink(at: stateLink, withDestinationURL: outside)
        let store = InstallableModPackageUpdateJournalStore(
            fileURL: stateLink.appendingPathComponent("package-update-journal.json")
        )
        let record = InstallableModPackageUpdateJournalRecord(
            installedPackage: .init(modID: "org.example.mod", version: "1.0.0"),
            previousEnabledPackages: []
        )

        XCTAssertThrowsError(try store.begin(record))
        XCTAssertFalse(FileManager.default.fileExists(
            atPath: outside.appendingPathComponent("package-update-journal.json").path
        ))
    }

    func testRejectsTwoVersionsOfSameMODInPreviousState() throws {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: base) }
        let store = InstallableModPackageUpdateJournalStore(fileURL: base.appendingPathComponent("journal.json"))
        let record = InstallableModPackageUpdateJournalRecord(
            installedPackage: .init(modID: "org.example.next", version: "1.0.0"),
            previousEnabledPackages: [
                .init(modID: "org.example.mod", version: "1.0.0"),
                .init(modID: "org.example.mod", version: "2.0.0")
            ]
        )

        XCTAssertThrowsError(try store.begin(record))
    }

    func testRejectsInvalidPackageIdentityInJournal() throws {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: base) }
        let store = InstallableModPackageUpdateJournalStore(fileURL: base.appendingPathComponent("journal.json"))
        let record = InstallableModPackageUpdateJournalRecord(
            installedPackage: .init(modID: "../escape", version: "1.0.0"),
            previousEnabledPackages: []
        )

        XCTAssertThrowsError(try store.begin(record))
    }

    func testRejectsReadingJournalThroughSymlinkedParent() throws {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let outside = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: outside, withIntermediateDirectories: true)
        defer {
            try? FileManager.default.removeItem(at: base)
            try? FileManager.default.removeItem(at: outside)
        }
        let externalStore = InstallableModPackageUpdateJournalStore(
            fileURL: outside.appendingPathComponent("package-update-journal.json")
        )
        try externalStore.begin(.init(
            installedPackage: .init(modID: "org.example.mod", version: "1.0.0"),
            previousEnabledPackages: []
        ))
        let stateLink = base.appendingPathComponent("State", isDirectory: true)
        try FileManager.default.createSymbolicLink(at: stateLink, withDestinationURL: outside)

        let store = InstallableModPackageUpdateJournalStore(
            fileURL: stateLink.appendingPathComponent("package-update-journal.json")
        )
        XCTAssertThrowsError(try store.load())
    }

    func testClearRejectsJournalReachedThroughSymlinkedParent() throws {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let outside = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: outside, withIntermediateDirectories: true)
        defer {
            try? FileManager.default.removeItem(at: base)
            try? FileManager.default.removeItem(at: outside)
        }
        let externalStore = InstallableModPackageUpdateJournalStore(
            fileURL: outside.appendingPathComponent("package-update-journal.json")
        )
        try externalStore.begin(.init(
            installedPackage: .init(modID: "org.example.mod", version: "1.0.0"),
            previousEnabledPackages: []
        ))
        let stateLink = base.appendingPathComponent("State", isDirectory: true)
        try FileManager.default.createSymbolicLink(at: stateLink, withDestinationURL: outside)
        let linkedStore = InstallableModPackageUpdateJournalStore(
            fileURL: stateLink.appendingPathComponent("package-update-journal.json")
        )

        XCTAssertThrowsError(try linkedStore.clear())
        XCTAssertNotNil(try externalStore.load())
    }

    func testRejectsSymbolicLinkJournalFile() throws {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: base) }
        let target = base.appendingPathComponent("target.json")
        try Data("{}".utf8).write(to: target)
        let link = base.appendingPathComponent("journal.json")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: target)

        XCTAssertThrowsError(try InstallableModPackageUpdateJournalStore(fileURL: link).load())
    }

    func testRejectsDanglingJournalSymlinkOnLoadAndClear() throws {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: base) }
        let missingTarget = base.appendingPathComponent("missing-journal.json")
        let link = base.appendingPathComponent("journal.json")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: missingTarget)
        let store = InstallableModPackageUpdateJournalStore(fileURL: link)

        XCTAssertThrowsError(try store.load()) { error in
            XCTAssertEqual(error as? InstallableModPackageUpdateJournalError, .unsafeJournalPath)
        }
        XCTAssertThrowsError(try store.clear()) { error in
            XCTAssertEqual(error as? InstallableModPackageUpdateJournalError, .unsafeJournalPath)
        }
    }

    private func makeResourcePackageArchive(in base: URL, modID: String, version: String) throws -> URL {
        let source = base.appendingPathComponent("Source-\(UUID().uuidString)", isDirectory: true)
        let resources = source.appendingPathComponent("Resources", isDirectory: true)
        try FileManager.default.createDirectory(at: resources, withIntermediateDirectories: true)
        let manifest = """
        {
          "schemaVersion": 2,
          "id": "\(modID)",
          "name": "Journal Recovery",
          "version": "\(version)",
          "target": { "platform": "ios", "game": "minecraft-bedrock", "minecraftVersions": ["1.26.71"] },
          "runtime": { "kind": "resources", "entry": "Resources" }
        }
        """
        try Data(manifest.utf8).write(to: source.appendingPathComponent("mod.json"))
        try Data([1, 2, 3]).write(to: resources.appendingPathComponent("asset.bin"))
        let archive = base.appendingPathComponent("Package-\(UUID().uuidString).bemod")
        try FileManager.default.zipItem(at: source, to: archive, shouldKeepParent: false)
        return archive
    }


}
