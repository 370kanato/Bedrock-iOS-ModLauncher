import XCTest
@testable import BedrockModCore

final class ModPermissionStoreTests: XCTestCase {
    private func makeStore() throws -> (ModPermissionStore, URL) {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("BeModPermissions-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        return (ModPermissionStore(fileURL: root.appendingPathComponent("permissions.json")), root)
    }

    func testPermissionsAreDeniedUntilExplicitlyGranted() throws {
        let (store, root) = try makeStore()
        defer { try? FileManager.default.removeItem(at: root) }

        XCTAssertThrowsError(try store.authorize([ModPermissionID.outboundNetwork], for: "org.example.mod")) { error in
            XCTAssertEqual(
                error as? ModPermissionError,
                .denied(modID: "org.example.mod", permissions: [ModPermissionID.outboundNetwork])
            )
        }
        try store.grant(ModPermissionID.outboundNetwork, to: "org.example.mod")
        XCTAssertNoThrow(try store.authorize([ModPermissionID.outboundNetwork], for: "org.example.mod"))
    }

    func testGrantPersistsAndCanBeRevoked() throws {
        let (store, root) = try makeStore()
        defer { try? FileManager.default.removeItem(at: root) }
        try store.grant(ModPermissionID.worldModify, to: "org.example.mod")

        let reloaded = ModPermissionStore(fileURL: root.appendingPathComponent("permissions.json"))
        XCTAssertEqual(try reloaded.grantedPermissions(for: "org.example.mod"), Set([ModPermissionID.worldModify]))
        try reloaded.revoke(ModPermissionID.worldModify, from: "org.example.mod")
        XCTAssertTrue(try reloaded.grantedPermissions(for: "org.example.mod").isEmpty)
    }

    func testUnknownPermissionIsRejected() throws {
        let (store, root) = try makeStore()
        defer { try? FileManager.default.removeItem(at: root) }
        XCTAssertThrowsError(try store.grant("permission.root.access", to: "org.example.mod")) { error in
            XCTAssertEqual(error as? ModPermissionError, .unknownPermission("permission.root.access"))
        }
    }

    func testAllGrantedPermissionsReturnsValidatedSnapshot() throws {
        let (store, root) = try makeStore()
        defer { try? FileManager.default.removeItem(at: root) }
        try store.setGrantedPermissions([ModPermissionID.modDataRead, ModPermissionID.outboundNetwork], for: "org.example.mod")
        try store.setGrantedPermissions([ModPermissionID.chatWrite], for: "org.example.other")

        let grants = try store.allGrantedPermissions()
        XCTAssertEqual(grants["org.example.mod"] ?? [], Set([ModPermissionID.modDataRead, ModPermissionID.outboundNetwork]))
        XCTAssertEqual(grants["org.example.other"] ?? [], Set([ModPermissionID.chatWrite]))
    }

    func testConsentGrantIsAtomicAndReturnsPreviousSet() throws {
        let (store, root) = try makeStore()
        defer { try? FileManager.default.removeItem(at: root) }
        try store.setGrantedPermissions([ModPermissionID.modDataRead], for: "org.example.mod")

        let previous = try store.grantConsentedPermissions(
            [ModPermissionID.outboundNetwork],
            for: "org.example.mod",
            requiring: [ModPermissionID.modDataRead, ModPermissionID.outboundNetwork]
        )

        XCTAssertEqual(previous, Set([ModPermissionID.modDataRead]))
        XCTAssertEqual(
            try store.grantedPermissions(for: "org.example.mod"),
            Set([ModPermissionID.modDataRead, ModPermissionID.outboundNetwork])
        )
    }

    func testConsentGrantRejectsUnrequestedOrMissingPermissionsWithoutMutation() throws {
        let (store, root) = try makeStore()
        defer { try? FileManager.default.removeItem(at: root) }
        try store.grant(ModPermissionID.chatWrite, to: "org.example.mod")

        XCTAssertThrowsError(try store.grantConsentedPermissions(
            [ModPermissionID.outboundNetwork],
            for: "org.example.mod",
            requiring: [ModPermissionID.modDataRead]
        )) { error in
            XCTAssertEqual(error as? ModPermissionError, .unrequestedPermission(ModPermissionID.outboundNetwork))
        }
        XCTAssertThrowsError(try store.grantConsentedPermissions(
            [],
            for: "org.example.mod",
            requiring: [ModPermissionID.modDataRead]
        )) { error in
            XCTAssertEqual(error as? ModPermissionError, .denied(
                modID: "org.example.mod",
                permissions: [ModPermissionID.modDataRead]
            ))
        }
        XCTAssertEqual(try store.grantedPermissions(for: "org.example.mod"), Set([ModPermissionID.chatWrite]))
    }

    func testGrantSetCanBeReplacedAndClearedAtomically() throws {
        let (store, root) = try makeStore()
        defer { try? FileManager.default.removeItem(at: root) }

        let initial: Set<String> = [ModPermissionID.worldModify, ModPermissionID.outboundNetwork]
        try store.setGrantedPermissions(initial, for: "org.example.mod")
        XCTAssertEqual(try store.grantedPermissions(for: "org.example.mod"), initial)

        try store.setGrantedPermissions([ModPermissionID.modDataRead], for: "org.example.mod")
        XCTAssertEqual(
            try store.grantedPermissions(for: "org.example.mod"),
            Set([ModPermissionID.modDataRead])
        )

        try store.setGrantedPermissions([], for: "org.example.mod")
        XCTAssertTrue(try store.grantedPermissions(for: "org.example.mod").isEmpty)
    }

    func testInvalidGrantSetDoesNotChangeExistingPermissions() throws {
        let (store, root) = try makeStore()
        defer { try? FileManager.default.removeItem(at: root) }
        try store.grant(ModPermissionID.worldModify, to: "org.example.mod")

        XCTAssertThrowsError(try store.setGrantedPermissions(
            [ModPermissionID.modDataRead, "permission.root.access"],
            for: "org.example.mod"
        ))
        XCTAssertEqual(
            try store.grantedPermissions(for: "org.example.mod"),
            Set([ModPermissionID.worldModify])
        )
    }

    func testSymlinkedStoreFileIsRejected() throws {
        let (store, root) = try makeStore()
        defer { try? FileManager.default.removeItem(at: root) }
        let outside = root.appendingPathComponent("outside.json")
        try Data("{}".utf8).write(to: outside)
        let path = root.appendingPathComponent("permissions.json")
        try FileManager.default.createSymbolicLink(at: path, withDestinationURL: outside)
        XCTAssertThrowsError(try store.grantedPermissions(for: "org.example.mod")) { error in
            XCTAssertEqual(error as? ModPermissionError, .unsafeStorePath)
        }
    }

    func testRejectsDanglingPermissionStoreSymlink() throws {
        let (store, root) = try makeStore()
        defer { try? FileManager.default.removeItem(at: root) }
        let path = root.appendingPathComponent("permissions.json")
        let missingTarget = root.appendingPathComponent("missing-permissions.json")
        try FileManager.default.createSymbolicLink(at: path, withDestinationURL: missingTarget)

        XCTAssertThrowsError(try store.grantedPermissions(for: "org.example.mod")) { error in
            XCTAssertEqual(error as? ModPermissionError, .unsafeStorePath)
        }
    }

    func testRejectsDanglingPermissionStoreParentSymlink() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let missingTarget = root.appendingPathComponent("missing-directory", isDirectory: true)
        let parentLink = root.appendingPathComponent("linked-parent", isDirectory: true)
        try FileManager.default.createSymbolicLink(at: parentLink, withDestinationURL: missingTarget)
        let store = ModPermissionStore(fileURL: parentLink.appendingPathComponent("permissions.json"))

        XCTAssertThrowsError(try store.grantedPermissions(for: "org.example.mod")) { error in
            XCTAssertEqual(error as? ModPermissionError, .unsafeStorePath)
        }
    }


    func testRejectsPermissionStoreAncestorSymlink() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let outside = root.appendingPathComponent("outside", isDirectory: true)
        let outsideParent = outside.appendingPathComponent("BedrockIOSMods", isDirectory: true)
        try FileManager.default.createDirectory(at: outsideParent, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let encoded = Data("""
        {"schemaVersion":1,"grants":{"org.example.mod":["\(ModPermissionID.playerModify)"]}}
        """.utf8)
        try encoded.write(to: outsideParent.appendingPathComponent("permissions.json"))
        let ancestorLink = root.appendingPathComponent("linked-ancestor", isDirectory: true)
        try FileManager.default.createSymbolicLink(at: ancestorLink, withDestinationURL: outside)
        let store = ModPermissionStore(
            fileURL: ancestorLink.appendingPathComponent("BedrockIOSMods/permissions.json")
        )

        XCTAssertThrowsError(try store.grantedPermissions(for: "org.example.mod")) { error in
            XCTAssertEqual(error as? ModPermissionError, .unsafeStorePath)
        }
    }

}
