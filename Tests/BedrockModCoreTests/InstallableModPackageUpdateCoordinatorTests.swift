import XCTest
import Dispatch
import ZIPFoundation
@testable import BedrockModCore

final class InstallableModPackageUpdateCoordinatorTests: XCTestCase {
    func testInstallAndActivateUsesJournalAndSwitchesOnlyMatchingMOD() throws {
        let fileManager = FileManager.default
        let base = fileManager.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? fileManager.removeItem(at: base) }
        let source = base.appendingPathComponent("Source", isDirectory: true)
        let resources = source.appendingPathComponent("Resources", isDirectory: true)
        try fileManager.createDirectory(at: resources, withIntermediateDirectories: true)
        let manifest = """
        {
          "schemaVersion": 2,
          "id": "org.example.mod",
          "name": "Example MOD",
          "version": "2.0.0",
          "target": { "platform": "ios", "game": "minecraft-bedrock", "minecraftVersions": ["1.26.71"] },
          "runtime": { "kind": "resources", "entry": "Resources" }
        }
        """
        try Data(manifest.utf8).write(to: source.appendingPathComponent("mod.json"))
        try Data([1, 2, 3]).write(to: resources.appendingPathComponent("asset.bin"))
        let archive = base.appendingPathComponent("example.bemod")
        try fileManager.zipItem(at: source, to: archive, shouldKeepParent: false)

        let packageStore = InstallableModPackageStore(rootURL: base.appendingPathComponent("Packages", isDirectory: true))
        let activationStore = InstallableModPackageActivationStore(fileURL: base.appendingPathComponent("State/activation.json"))
        let journalStore = InstallableModPackageUpdateJournalStore(fileURL: base.appendingPathComponent("State/journal.json"))
        let preview = try packageStore.inspectArchive(at: archive)
        XCTAssertEqual(preview.id, "org.example.mod")
        XCTAssertEqual(preview.version, "2.0.0")
        XCTAssertFalse(try packageStore.containsInstalledPackage(modID: preview.id, version: preview.version))
        let previous = InstallableModPackageReference(modID: "org.example.mod", version: "1.0.0")
        let unrelated = InstallableModPackageReference(modID: "org.example.other", version: "3.0.0")
        _ = try activationStore.replaceEnabledPackages([previous, unrelated])

        let result = try InstallableModPackageUpdateCoordinator.installAndActivate(
            archiveAt: archive,
            packageStore: packageStore,
            activationStore: activationStore,
            journalStore: journalStore
        )

        XCTAssertEqual(result.installed, .init(modID: "org.example.mod", version: "2.0.0"))
        XCTAssertEqual(result.previousEnabledPackages, [previous])
        XCTAssertEqual(Set(try activationStore.load().enabledPackages), Set([
            .init(modID: "org.example.mod", version: "2.0.0"),
            unrelated
        ]))
        XCTAssertNil(try journalStore.load())
        XCTAssertTrue(try packageStore.containsInstalledPackage(modID: "org.example.mod", version: "2.0.0"))
    }



    func testHealthCheckedUpdateRestoresPreviousMODVersionWhenHostCheckFails() throws {
        let fileManager = FileManager.default
        let base = fileManager.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? fileManager.removeItem(at: base) }

        func makeArchive(version: String, name: String) throws -> URL {
            let source = base.appendingPathComponent(name, isDirectory: true)
            let resources = source.appendingPathComponent("Resources", isDirectory: true)
            try fileManager.createDirectory(at: resources, withIntermediateDirectories: true)
            let manifest = """
            {
              "schemaVersion": 2,
              "id": "org.example.healthmod",
              "name": "Health MOD",
              "version": "\(version)",
              "target": { "platform": "ios", "game": "minecraft-bedrock", "minecraftVersions": ["1.26.71"] },
              "runtime": { "kind": "resources", "entry": "Resources" }
            }
            """
            try Data(manifest.utf8).write(to: source.appendingPathComponent("mod.json"))
            try Data([1, 2, 3]).write(to: resources.appendingPathComponent("asset.bin"))
            let archive = base.appendingPathComponent("\(name).bemod")
            try fileManager.zipItem(at: source, to: archive, shouldKeepParent: false)
            return archive
        }

        let packageStore = InstallableModPackageStore(rootURL: base.appendingPathComponent("Packages", isDirectory: true))
        let activationStore = InstallableModPackageActivationStore(fileURL: base.appendingPathComponent("State/activation.json"))
        let journalStore = InstallableModPackageUpdateJournalStore(fileURL: base.appendingPathComponent("State/journal.json"))
        let previousArchive = try makeArchive(version: "1.0.0", name: "Previous")
        let candidateArchive = try makeArchive(version: "2.0.0", name: "Candidate")
        _ = try packageStore.install(archiveAt: previousArchive)
        let previous = InstallableModPackageReference(modID: "org.example.healthmod", version: "1.0.0")
        _ = try activationStore.replaceEnabledPackages([previous])
        let healthStore = BeModUpdateHealthStore(fileURL: base.appendingPathComponent("State/health.json"))
        let healthCoordinator = BeModUpdateHealthCoordinator(store: healthStore)

        XCTAssertThrowsError(try InstallableModPackageUpdateCoordinator.installAndActivateWithHealth(
            archiveAt: candidateArchive,
            packageStore: packageStore,
            activationStore: activationStore,
            journalStore: journalStore,
            healthCoordinator: healthCoordinator,
            runHealthCheck: { check in
                if check == .modMenuReady { throw NSError(domain: "test.health", code: 1) }
            }
        ))

        XCTAssertEqual(try activationStore.load().enabledPackages, [previous])
        XCTAssertTrue(try packageStore.containsInstalledPackage(modID: previous.modID, version: previous.version))
        XCTAssertFalse(try packageStore.containsInstalledPackage(modID: previous.modID, version: "2.0.0"))
        XCTAssertEqual(try healthStore.current()?.status, .rolledBack)
        XCTAssertNil(try journalStore.load())
    }

    func testPermissionRevocationFallsBackWhenPackageStoreIsUnavailable() throws {
        let fileManager = FileManager.default
        let base = fileManager.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try fileManager.createDirectory(at: base, withIntermediateDirectories: true)
        defer { try? fileManager.removeItem(at: base) }

        let invalidPackageRoot = base.appendingPathComponent("Packages", isDirectory: true)
        try Data([1]).write(to: invalidPackageRoot)
        let packageStore = InstallableModPackageStore(rootURL: invalidPackageRoot)
        let activationStore = InstallableModPackageActivationStore(fileURL: base.appendingPathComponent("State/activation.json"))
        let permissionStore = ModPermissionStore(fileURL: base.appendingPathComponent("State/permissions.json"))
        let reference = InstallableModPackageReference(
            modID: "org.example.revoke-fallback",
            version: "1.0.0"
        )
        _ = try activationStore.replaceEnabledPackages([reference])
        try permissionStore.setGrantedPermissions(
            [ModPermissionID.outboundNetwork],
            for: reference.modID
        )

        XCTAssertThrowsError(try InstallableModPackageUpdateCoordinator.revokePermissionAndDeactivate(
            ModPermissionID.outboundNetwork,
            from: reference.modID,
            packageStore: packageStore,
            activationStore: activationStore,
            permissionStore: permissionStore
        ))

        XCTAssertTrue(try activationStore.load().enabledPackages.isEmpty)
        XCTAssertTrue((try permissionStore.allGrantedPermissions()[reference.modID] ?? []).isEmpty)
    }

    func testStartupRecoveryPrunesStalePermissionGrantsNotRequestedByInstalledPackages() throws {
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
          "id": "org.example.permission-recovery",
          "name": "Permission Recovery",
          "version": "1.0.0",
          "target": { "platform": "ios", "game": "minecraft-bedrock", "minecraftVersions": ["1.26.71"] },
          "runtime": { "kind": "resources", "entry": "Resources" }
        }
        """
        try Data(manifest.utf8).write(to: source.appendingPathComponent("mod.json"))
        try Data([1]).write(to: resources.appendingPathComponent("asset.bin"))
        let archive = base.appendingPathComponent("permission-recovery.bemod")
        try fileManager.zipItem(at: source, to: archive, shouldKeepParent: false)

        let packageStore = InstallableModPackageStore(rootURL: base.appendingPathComponent("Packages", isDirectory: true))
        _ = try packageStore.install(archiveAt: archive)
        let activationStore = InstallableModPackageActivationStore(fileURL: base.appendingPathComponent("State/activation.json"))
        let journalStore = InstallableModPackageUpdateJournalStore(fileURL: base.appendingPathComponent("State/journal.json"))
        let permissionStore = ModPermissionStore(fileURL: base.appendingPathComponent("State/permissions.json"))
        try permissionStore.setGrantedPermissions(
            [ModPermissionID.outboundNetwork],
            for: "org.example.permission-recovery"
        )

        _ = try InstallableModPackageUpdateCoordinator.recoverIfNeeded(
            journalStore: journalStore,
            packageStore: packageStore,
            activationStore: activationStore,
            permissionStore: permissionStore
        )

        XCTAssertTrue(
            (try permissionStore.allGrantedPermissions()["org.example.permission-recovery"] ?? []).isEmpty
        )
    }

    func testPackageActivationRequiresExplicitPermissionGrant() throws {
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
          "id": "org.example.networked",
          "name": "Networked MOD",
          "version": "1.0.0",
          "target": { "platform": "ios", "game": "minecraft-bedrock", "minecraftVersions": ["1.26.71"] },
          "runtime": { "kind": "resources", "entry": "Resources" },
          "permissions": [{ "id": "permission.network.outbound", "reason": "Check for release metadata" }]
        }
        """
        try Data(manifest.utf8).write(to: source.appendingPathComponent("mod.json"))
        try Data([1]).write(to: resources.appendingPathComponent("asset.bin"))
        let archive = base.appendingPathComponent("networked.bemod")
        try fileManager.zipItem(at: source, to: archive, shouldKeepParent: false)

        let packageStore = InstallableModPackageStore(rootURL: base.appendingPathComponent("Packages", isDirectory: true))
        let activationStore = InstallableModPackageActivationStore(fileURL: base.appendingPathComponent("State/activation.json"))
        let journalStore = InstallableModPackageUpdateJournalStore(fileURL: base.appendingPathComponent("State/journal.json"))

        XCTAssertThrowsError(try InstallableModPackageUpdateCoordinator.installAndActivate(
            archiveAt: archive,
            packageStore: packageStore,
            activationStore: activationStore,
            journalStore: journalStore
        )) { error in
            XCTAssertEqual(
                error as? InstallableModPackageUpdateError,
                .permissionDenied(modID: "org.example.networked", permissions: [ModPermissionID.outboundNetwork])
            )
        }
        XCTAssertFalse(try packageStore.containsInstalledPackage(modID: "org.example.networked", version: "1.0.0"))

        let permissionStore = ModPermissionStore(fileURL: base.appendingPathComponent("permissions.json"))
        let outcome = try InstallableModPackageUpdateCoordinator.installAndActivateWithConsent(
            archiveAt: archive,
            packageStore: packageStore,
            activationStore: activationStore,
            journalStore: journalStore,
            permissionStore: permissionStore,
            consentedPermissions: [ModPermissionID.outboundNetwork]
        )
        XCTAssertEqual(outcome.manifest.id, "org.example.networked")
        XCTAssertEqual(
            try permissionStore.grantedPermissions(for: "org.example.networked"),
            Set([ModPermissionID.outboundNetwork])
        )
        XCTAssertTrue(try packageStore.containsInstalledPackage(modID: "org.example.networked", version: "1.0.0"))
        XCTAssertTrue(try activationStore.isEnabled(modID: "org.example.networked", version: "1.0.0"))

        try InstallableModPackageUpdateCoordinator.revokePermissionAndDeactivate(
            ModPermissionID.outboundNetwork,
            from: "org.example.networked",
            packageStore: packageStore,
            activationStore: activationStore,
            permissionStore: permissionStore
        )
        XCTAssertFalse(try activationStore.isEnabled(modID: "org.example.networked", version: "1.0.0"))
        XCTAssertTrue(try permissionStore.grantedPermissions(for: "org.example.networked").isEmpty)

        XCTAssertThrowsError(try InstallableModPackageUpdateCoordinator.installAndActivateWithConsent(
            archiveAt: archive,
            packageStore: packageStore,
            activationStore: activationStore,
            journalStore: journalStore,
            permissionStore: permissionStore,
            consentedPermissions: [ModPermissionID.outboundNetwork]
        ))
        XCTAssertTrue(
            try permissionStore.grantedPermissions(for: "org.example.networked").isEmpty,
            "A failed duplicate install must restore the previous empty grant set"
        )
    }

    func testDeactivateForPermissionRevocationPreservesOtherMODs() throws {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: base) }

        let packageStore = InstallableModPackageStore(rootURL: base.appendingPathComponent("Packages", isDirectory: true))
        let activationStore = InstallableModPackageActivationStore(fileURL: base.appendingPathComponent("State/activation.json"))
        let revokedV1 = InstallableModPackageReference(modID: "org.example.revoked", version: "1.0.0")
        let revokedV2 = InstallableModPackageReference(modID: "org.example.revoked", version: "2.0.0")
        let unrelated = InstallableModPackageReference(modID: "org.example.keep", version: "1.0.0")
        _ = try activationStore.replaceEnabledPackages([revokedV1, unrelated])

        try InstallableModPackageUpdateCoordinator.deactivate(
            modID: "org.example.revoked",
            packageStore: packageStore,
            activationStore: activationStore
        )

        XCTAssertEqual(try activationStore.load().enabledPackages, [unrelated])
        XCTAssertFalse(try activationStore.isEnabled(modID: revokedV1.modID, version: revokedV1.version))
        XCTAssertFalse(try activationStore.isEnabled(modID: revokedV2.modID, version: revokedV2.version))
    }

    func testRemoveAndDeactivateSerializesRemovalAndClearsDesiredActivation() throws {
        let fileManager = FileManager.default
        let base = fileManager.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? fileManager.removeItem(at: base) }
        let source = base.appendingPathComponent("Source", isDirectory: true)
        let resources = source.appendingPathComponent("Resources", isDirectory: true)
        try fileManager.createDirectory(at: resources, withIntermediateDirectories: true)
        let manifest = """
        {
          "schemaVersion": 2,
          "id": "org.example.remove",
          "name": "Remove MOD",
          "version": "1.0.0",
          "target": { "platform": "ios", "game": "minecraft-bedrock", "minecraftVersions": ["1.26.71"] },
          "runtime": { "kind": "resources", "entry": "Resources" }
        }
        """
        try Data(manifest.utf8).write(to: source.appendingPathComponent("mod.json"))
        try Data([1, 2, 3]).write(to: resources.appendingPathComponent("asset.bin"))
        let archive = base.appendingPathComponent("remove.bemod")
        try fileManager.zipItem(at: source, to: archive, shouldKeepParent: false)

        let packageStore = InstallableModPackageStore(rootURL: base.appendingPathComponent("Packages", isDirectory: true))
        let activationStore = InstallableModPackageActivationStore(fileURL: base.appendingPathComponent("State/activation.json"))
        let permissionStore = ModPermissionStore(fileURL: base.appendingPathComponent("State/permissions.json"))
        let installed = try packageStore.install(archiveAt: archive)
        try permissionStore.grant(ModPermissionID.playerModify, to: installed.manifest.id)
        _ = try activationStore.setEnabled(true, modID: installed.manifest.id, version: installed.manifest.version)

        try InstallableModPackageUpdateCoordinator.removeAndDeactivate(
            modID: installed.manifest.id,
            version: installed.manifest.version,
            packageStore: packageStore,
            activationStore: activationStore,
            permissionStore: permissionStore
        )

        XCTAssertFalse(try packageStore.containsInstalledPackage(
            modID: installed.manifest.id,
            version: installed.manifest.version
        ))
        XCTAssertFalse(try activationStore.isEnabled(
            modID: installed.manifest.id,
            version: installed.manifest.version
        ))
        XCTAssertTrue(try permissionStore.grantedPermissions(for: installed.manifest.id).isEmpty)
    }

    func testReconcileActivationUsesFreshStoreStateWithoutImportingIncoming() throws {
        let fileManager = FileManager.default
        let base = fileManager.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? fileManager.removeItem(at: base) }
        let source = base.appendingPathComponent("Source", isDirectory: true)
        let resources = source.appendingPathComponent("Resources", isDirectory: true)
        try fileManager.createDirectory(at: resources, withIntermediateDirectories: true)
        let manifest = """
        {
          "schemaVersion": 2,
          "id": "org.example.reconcile",
          "name": "Reconcile MOD",
          "version": "1.0.0",
          "target": { "platform": "ios", "game": "minecraft-bedrock", "minecraftVersions": ["1.26.71"] },
          "runtime": { "kind": "resources", "entry": "Resources" }
        }
        """
        try Data(manifest.utf8).write(to: source.appendingPathComponent("mod.json"))
        try Data([1, 2, 3]).write(to: resources.appendingPathComponent("asset.bin"))
        let archive = base.appendingPathComponent("reconcile.bemod")
        try fileManager.zipItem(at: source, to: archive, shouldKeepParent: false)

        let packageStore = InstallableModPackageStore(rootURL: base.appendingPathComponent("Packages", isDirectory: true))
        let activationStore = InstallableModPackageActivationStore(fileURL: base.appendingPathComponent("State/activation.json"))
        let installed = try packageStore.install(archiveAt: archive)
        _ = try activationStore.setEnabled(true, modID: installed.manifest.id, version: installed.manifest.version)
        let reconciledWhilePresent = try InstallableModPackageUpdateCoordinator.reconcileActivation(
            packageStore: packageStore,
            activationStore: activationStore
        )
        XCTAssertTrue(reconciledWhilePresent.enabledPackages.contains(
            .init(modID: installed.manifest.id, version: installed.manifest.version)
        ))

        // Simulate an external Files-app removal that did not update activation state.
        try packageStore.remove(modID: installed.manifest.id, version: installed.manifest.version)
        let incoming = base.appendingPathComponent("BedrockIOSMods/Incoming", isDirectory: true)
        try fileManager.createDirectory(at: incoming, withIntermediateDirectories: true)
        let pendingArchive = incoming.appendingPathComponent("leave-for-user.bemod")
        try Data("not a zip".utf8).write(to: pendingArchive)

        let reconciled = try InstallableModPackageUpdateCoordinator.reconcileActivation(
            packageStore: packageStore,
            activationStore: activationStore
        )

        XCTAssertFalse(reconciled.enabledPackages.contains(
            .init(modID: installed.manifest.id, version: installed.manifest.version)
        ))
        XCTAssertTrue(fileManager.fileExists(atPath: pendingArchive.path), "Reconciliation must not import Incoming files")
    }

    func testRollbackRestoresPreviousVersionAndPreservesOtherMods() throws {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent("bemod-rollback-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: base) }
        let activation = InstallableModPackageActivationStore(fileURL: base.appendingPathComponent("state/packages.json"))
        let previous = InstallableModPackageReference(modID: "org.example.mod", version: "1.0.0")
        let unrelated = InstallableModPackageReference(modID: "org.example.other", version: "2.0.0")
        let installed = InstallableModPackageReference(modID: "org.example.mod", version: "1.1.0")
        // The active configuration can contain only one version per MOD ID.
        // The previous version is retained in the update result for rollback.
        _ = try activation.replaceEnabledPackages([unrelated, installed])

        let update = InstallableModPackageUpdateResult(
            installed: installed,
            previousEnabledPackages: [previous],
            activated: true
        )
        let restored = try InstallableModPackageUpdateCoordinator.rollback(update, activationStore: activation)

        XCTAssertEqual(Set(restored.enabledPackages), Set([previous, unrelated]))
        XCTAssertFalse(restored.enabledPackages.contains(installed))
    }

    func testRollbackWithNoPreviousVersionDisablesNewVersionOnly() throws {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: base) }
        let activation = InstallableModPackageActivationStore(fileURL: base.appendingPathComponent("state/packages.json"))
        let unrelated = InstallableModPackageReference(modID: "org.example.other", version: "2.0.0")
        let installed = InstallableModPackageReference(modID: "org.example.mod", version: "1.1.0")
        _ = try activation.replaceEnabledPackages([unrelated, installed])

        let update = InstallableModPackageUpdateResult(
            installed: installed,
            previousEnabledPackages: [],
            activated: true
        )
        let restored = try InstallableModPackageUpdateCoordinator.rollback(update, activationStore: activation)

        XCTAssertEqual(restored.enabledPackages, [unrelated])
    }

    func testDuplicateInstallDoesNotDeletePreExistingPackage() throws {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: base) }
        let source = base.appendingPathComponent("Source", isDirectory: true)
        let resources = source.appendingPathComponent("Resources", isDirectory: true)
        try FileManager.default.createDirectory(at: resources, withIntermediateDirectories: true)
        let manifest = """
        {
          "schemaVersion": 2,
          "id": "org.example.duplicate",
          "name": "Duplicate Safety MOD",
          "version": "1.0.0",
          "target": { "platform": "ios", "game": "minecraft-bedrock", "minecraftVersions": ["1.26.71"] },
          "runtime": { "kind": "resources", "entry": "Resources" }
        }
        """
        try Data(manifest.utf8).write(to: source.appendingPathComponent("mod.json"))
        try Data([1, 2, 3]).write(to: resources.appendingPathComponent("asset.bin"))
        let archive = base.appendingPathComponent("duplicate.bemod")
        try FileManager.default.zipItem(at: source, to: archive, shouldKeepParent: false)

        let packageStore = InstallableModPackageStore(rootURL: base.appendingPathComponent("Packages", isDirectory: true))
        let activationStore = InstallableModPackageActivationStore(fileURL: base.appendingPathComponent("State/activation.json"))
        let journalStore = InstallableModPackageUpdateJournalStore(fileURL: base.appendingPathComponent("State/journal.json"))
        let permissionStore = ModPermissionStore(fileURL: base.appendingPathComponent("State/permissions.json"))
        let existing = try packageStore.install(archiveAt: archive)
        let beforeActivation = try activationStore.load()
        try journalStore.begin(.init(
            installedPackage: .init(modID: existing.manifest.id, version: existing.manifest.version),
            previousEnabledPackages: beforeActivation.enabledPackages,
            packageExistedBeforeTransaction: true
        ))
        XCTAssertTrue(try InstallableModPackageUpdateCoordinator.recoverIfNeeded(
            journalStore: journalStore,
            packageStore: packageStore,
            activationStore: activationStore,
            permissionStore: permissionStore
        ))
        XCTAssertTrue(try packageStore.containsInstalledPackage(
            modID: existing.manifest.id,
            version: existing.manifest.version
        ))
        XCTAssertNil(try journalStore.load())

        XCTAssertThrowsError(
            try InstallableModPackageUpdateCoordinator.installAndActivate(
                archiveAt: archive,
                packageStore: packageStore,
                activationStore: activationStore,
                journalStore: journalStore
            )
        )

        XCTAssertTrue(try packageStore.containsInstalledPackage(
            modID: existing.manifest.id,
            version: existing.manifest.version
        ))
        XCTAssertEqual(try activationStore.load(), beforeActivation)
        XCTAssertNil(try journalStore.load())
    }

    func testLegacyJournalWithUnknownPackageOwnershipNeverDeletesPackage() throws {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: base) }
        let source = base.appendingPathComponent("Source", isDirectory: true)
        let resources = source.appendingPathComponent("Resources", isDirectory: true)
        try FileManager.default.createDirectory(at: resources, withIntermediateDirectories: true)
        let manifest = """
        {
          "schemaVersion": 2,
          "id": "org.example.legacy",
          "name": "Legacy Journal MOD",
          "version": "1.0.0",
          "target": { "platform": "ios", "game": "minecraft-bedrock", "minecraftVersions": ["1.26.71"] },
          "runtime": { "kind": "resources", "entry": "Resources" }
        }
        """
        try Data(manifest.utf8).write(to: source.appendingPathComponent("mod.json"))
        try Data([1, 2, 3]).write(to: resources.appendingPathComponent("asset.bin"))
        let archive = base.appendingPathComponent("legacy.bemod")
        try FileManager.default.zipItem(at: source, to: archive, shouldKeepParent: false)

        let packageStore = InstallableModPackageStore(rootURL: base.appendingPathComponent("Packages", isDirectory: true))
        let installed = try packageStore.install(archiveAt: archive)
        let activationStore = InstallableModPackageActivationStore(fileURL: base.appendingPathComponent("State/activation.json"))
        let journalURL = base.appendingPathComponent("State/journal.json")
        let journalStore = InstallableModPackageUpdateJournalStore(fileURL: journalURL)
        let record = InstallableModPackageUpdateJournalRecord(
            installedPackage: .init(modID: installed.manifest.id, version: installed.manifest.version),
            previousEnabledPackages: []
        )
        let encoded = try JSONEncoder().encode(record)
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        object.removeValue(forKey: "packageExistedBeforeTransaction")
        let legacyData = try JSONSerialization.data(withJSONObject: object)
        try FileManager.default.createDirectory(at: journalURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try legacyData.write(to: journalURL)

        XCTAssertTrue(try journalStore.recover(activationStore: activationStore, packageStore: packageStore))
        XCTAssertTrue(try packageStore.containsInstalledPackage(
            modID: installed.manifest.id,
            version: installed.manifest.version
        ))
        XCTAssertNil(try journalStore.load())
    }


    func testStartupActivationTransactionSerializesConcurrentDisable() throws {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: base) }
        let packageStore = InstallableModPackageStore(rootURL: base.appendingPathComponent("Packages", isDirectory: true))
        let activationStore = InstallableModPackageActivationStore(fileURL: base.appendingPathComponent("State/activation.json"))
        let reference = InstallableModPackageReference(modID: "org.example.startup-race", version: "1.0.0")
        _ = try activationStore.replaceEnabledPackages([reference])

        let transactionEntered = DispatchSemaphore(value: 0)
        let releaseTransaction = DispatchSemaphore(value: 0)
        let disableFinished = DispatchSemaphore(value: 0)

        DispatchQueue.global(qos: .userInitiated).async {
            InstallableModPackageUpdateCoordinator.withActivationTransaction {
                transactionEntered.signal()
                _ = releaseTransaction.wait(timeout: .now() + 5)
            }
        }
        XCTAssertEqual(transactionEntered.wait(timeout: .now() + 2), .success)

        DispatchQueue.global(qos: .userInitiated).async {
            try? InstallableModPackageUpdateCoordinator.setEnabled(
                false,
                modID: reference.modID,
                version: reference.version,
                packageStore: packageStore,
                activationStore: activationStore
            )
            disableFinished.signal()
        }

        // A disable request must wait until the startup transaction releases
        // its lock; it must never race a stale activation snapshot.
        XCTAssertEqual(disableFinished.wait(timeout: .now() + 0.1), .timedOut)
        releaseTransaction.signal()
        XCTAssertEqual(disableFinished.wait(timeout: .now() + 2), .success)
        XCTAssertFalse(try activationStore.isEnabled(modID: reference.modID, version: reference.version))
    }

    func testJournalOwnershipIsConservativeUntilInstallIsConfirmed() throws {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: base) }
        let journal = InstallableModPackageUpdateJournalStore(fileURL: base.appendingPathComponent("State/journal.json"))
        let transactionID = UUID()
        try journal.begin(.init(
            transactionID: transactionID,
            installedPackage: .init(modID: "org.example.concurrent", version: "1.0.0"),
            previousEnabledPackages: [],
            packageExistedBeforeTransaction: true
        ))

        XCTAssertEqual(try journal.load()?.packageExistedBeforeTransaction, true)
        try journal.recordPackageOwnership(
            transactionID: transactionID,
            packageExistedBeforeTransaction: false
        )
        let recorded = try XCTUnwrap(journal.load())
        XCTAssertFalse(recorded.packageExistedBeforeTransaction)
        XCTAssertTrue(recorded.packageOwnershipWasRecorded)
    }
}
