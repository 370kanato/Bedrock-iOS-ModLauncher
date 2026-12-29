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
}
