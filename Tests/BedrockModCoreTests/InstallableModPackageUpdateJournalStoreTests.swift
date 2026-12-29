import XCTest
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

}
