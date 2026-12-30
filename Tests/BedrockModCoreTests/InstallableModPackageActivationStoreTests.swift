import XCTest
@testable import BedrockModCore

private final class ActivationStoreTestErrorBox: @unchecked Sendable {
    private let lock = NSLock()
    private var storage: [Error] = []

    func append(_ error: Error) {
        lock.lock()
        storage.append(error)
        lock.unlock()
    }

    var values: [Error] {
        lock.lock()
        defer { lock.unlock() }
        return storage
    }
}

final class InstallableModPackageActivationStoreTests: XCTestCase {
    func testEnablesAndDisablesExactPackageVersion() throws {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: base) }
        let store = InstallableModPackageActivationStore(fileURL: base.appendingPathComponent("state/packages.json"))

        _ = try store.setEnabled(true, modID: "org.example.mod", version: "1.2.0")
        XCTAssertTrue(try store.isEnabled(modID: "org.example.mod", version: "1.2.0"))
        XCTAssertFalse(try store.isEnabled(modID: "org.example.mod", version: "1.1.0"))

        _ = try store.setEnabled(false, modID: "org.example.mod", version: "1.2.0")
        XCTAssertFalse(try store.isEnabled(modID: "org.example.mod", version: "1.2.0"))
    }

    func testEnablingNewVersionReplacesPreviousVersionForSameMOD() throws {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: base) }
        let store = InstallableModPackageActivationStore(fileURL: base.appendingPathComponent("packages.json"))
        let previous = InstallableModPackageReference(modID: "org.example.mod", version: "1.0.0")
        _ = try store.replaceEnabledPackages([previous])

        let updated = try store.setEnabled(true, modID: "org.example.mod", version: "2.0.0")

        XCTAssertEqual(updated.enabledPackages, [
            .init(modID: "org.example.mod", version: "2.0.0")
        ])
    }

    func testRejectsTwoEnabledVersionsOfSameMOD() throws {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: base) }
        let store = InstallableModPackageActivationStore(fileURL: base.appendingPathComponent("packages.json"))

        XCTAssertThrowsError(try store.replaceEnabledPackages([
            .init(modID: "org.example.mod", version: "1.0.0"),
            .init(modID: "org.example.mod", version: "2.0.0")
        ]))
    }

    func testPersistsAndSortsEnabledPackages() throws {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: base) }
        let url = base.appendingPathComponent("packages.json")
        let store = InstallableModPackageActivationStore(fileURL: url)
        _ = try store.replaceEnabledPackages([
            .init(modID: "org.example.zeta", version: "1.0.0"),
            .init(modID: "org.example.alpha", version: "2.0.0")
        ])

        let reloaded = try InstallableModPackageActivationStore(fileURL: url).load()
        XCTAssertEqual(reloaded.enabledPackages.map(\.modID), ["org.example.alpha", "org.example.zeta"])
    }

    func testRejectsDuplicateAndUnsafeReferences() throws {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: base) }
        let store = InstallableModPackageActivationStore(fileURL: base.appendingPathComponent("packages.json"))

        XCTAssertThrowsError(try store.replaceEnabledPackages([
            .init(modID: "org.example.mod", version: "1.0.0"),
            .init(modID: "org.example.mod", version: "1.0.0")
        ]))
        XCTAssertThrowsError(try store.setEnabled(true, modID: "../escape", version: "1.0.0"))
        XCTAssertThrowsError(try store.setEnabled(true, modID: "org.example.mod", version: "../../escape"))
    }

    func testRejectsReadingConfigurationThroughSymlinkedParent() throws {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let outside = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: outside, withIntermediateDirectories: true)
        defer {
            try? FileManager.default.removeItem(at: base)
            try? FileManager.default.removeItem(at: outside)
        }
        let externalConfig = outside.appendingPathComponent("package-activation.json")
        try Data("{\"schemaVersion\":1,\"enabledPackages\":[]}".utf8).write(to: externalConfig)
        let stateLink = base.appendingPathComponent("State", isDirectory: true)
        try FileManager.default.createSymbolicLink(at: stateLink, withDestinationURL: outside)

        let store = InstallableModPackageActivationStore(
            fileURL: stateLink.appendingPathComponent("package-activation.json")
        )
        XCTAssertThrowsError(try store.load())
    }

    func testRejectsSymlinkConfigurationFile() throws {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: base) }
        let target = base.appendingPathComponent("target.json")
        try Data("{\"schemaVersion\":1,\"enabledPackages\":[]}".utf8).write(to: target)
        let link = base.appendingPathComponent("packages.json")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: target)

        XCTAssertThrowsError(try InstallableModPackageActivationStore(fileURL: link).load())
    }

    func testRejectsSymlinkedConfigurationParentBeforeWriting() throws {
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
        let store = InstallableModPackageActivationStore(
            fileURL: stateLink.appendingPathComponent("package-activation.json")
        )

        XCTAssertThrowsError(try store.setEnabled(
            true,
            modID: "org.example.mod",
            version: "1.0.0"
        ))
        XCTAssertFalse(FileManager.default.fileExists(
            atPath: outside.appendingPathComponent("package-activation.json").path
        ))
    }

    func testReconcileRemovesActivationForPackagesMissingFromFilesStore() throws {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: base) }
        let store = InstallableModPackageActivationStore(fileURL: base.appendingPathComponent("packages.json"))
        let retained = InstallableModPackageReference(modID: "org.example.keep", version: "1.0.0")
        let removed = InstallableModPackageReference(modID: "org.example.removed", version: "2.0.0")
        _ = try store.replaceEnabledPackages([retained, removed])

        let reconciled = try store.reconcileInstalledPackages([retained])

        XCTAssertEqual(reconciled.enabledPackages, [retained])
        XCTAssertEqual(try store.load().enabledPackages, [retained])
    }

    func testReconcileClearsActivationWhenFilesPackageVersionChanges() throws {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: base) }
        let store = InstallableModPackageActivationStore(fileURL: base.appendingPathComponent("packages.json"))
        let oldVersion = InstallableModPackageReference(modID: "org.example.mod", version: "1.0.0")
        let newVersion = InstallableModPackageReference(modID: "org.example.mod", version: "1.1.0")
        _ = try store.replaceEnabledPackages([oldVersion])

        let reconciled = try store.reconcileInstalledPackages([newVersion])

        XCTAssertTrue(reconciled.enabledPackages.isEmpty)
    }



    func testRejectsDanglingActivationConfigurationSymlink() throws {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: base) }
        let missingTarget = base.appendingPathComponent("missing.json")
        let link = base.appendingPathComponent("package-activation.json")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: missingTarget)

        XCTAssertThrowsError(try InstallableModPackageActivationStore(fileURL: link).load()) { error in
            XCTAssertEqual(error as? InstallableModPackageActivationStoreError, .unsafeConfigurationPath)
        }
    }


    func testSeparateStoreInstancesSerializeConcurrentActivationWrites() throws {
        let fileManager = FileManager.default
        let base = fileManager.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try fileManager.createDirectory(at: base, withIntermediateDirectories: false)
        defer { try? fileManager.removeItem(at: base) }
        let url = base.appendingPathComponent("package-activation.json")
        let count = 24
        let queue = DispatchQueue(label: "bemod.activation.concurrent-test", attributes: .concurrent)
        let group = DispatchGroup()
        let errors = ActivationStoreTestErrorBox()

        for index in 0..<count {
            group.enter()
            queue.async {
                defer { group.leave() }
                do {
                    let store = InstallableModPackageActivationStore(fileURL: url)
                    _ = try store.setEnabled(
                        true,
                        modID: "org.example.mod\\(index)",
                        version: "1.0.0"
                    )
                } catch {
                    errors.append(error)
                }
            }
        }
        group.wait()

        XCTAssertTrue(errors.values.isEmpty, "Concurrent activation writes failed: \\(errors.values)")
        let persisted = try InstallableModPackageActivationStore(fileURL: url).load()
        XCTAssertEqual(persisted.enabledPackages.count, count)
    }

}
