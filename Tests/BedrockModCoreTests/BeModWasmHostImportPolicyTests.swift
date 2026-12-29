import XCTest
@testable import BedrockModCore

final class BeModWasmHostImportPolicyTests: XCTestCase {
    func testExecutionPolicyRejectsUnboundedValues() {
        XCTAssertThrowsError(try BeModWasmExecutionPolicy(maximumLinearMemoryBytes: UInt64.max))
        XCTAssertThrowsError(try BeModWasmExecutionPolicy(maximumInstances: 0))
        XCTAssertEqual(BeModWasmExecutionPolicy.conservativeDefault().maximumLinearMemoryBytes, 64 * 1024 * 1024)
    }

    func testUnknownAndDuplicateImportsAreRejected() throws {
        let item = try BeModHostImport(name: "core.log", capabilityID: "core.logging")
        XCTAssertThrowsError(try BeModHostImportPolicy(imports: [item, item]))
        XCTAssertThrowsError(try BeModHostImportPolicy(imports: [] ).authorizeCall(
            importName: "unknown", payloadByteCount: 0, modID: "com.example.mod",
            declaredCapabilities: [], declaredPermissions: [],
            permissionStore: ModPermissionStore(fileURL: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        ))
    }

    func testPermissionIsCheckedOnEveryHostCall() throws {
        let permission = ModPermissionID.playerModify
        let item = try BeModHostImport(
            name: "game.player.teleport",
            capabilityID: "game.player.modify",
            requiredPermissionID: permission
        )
        let policy = try BeModHostImportPolicy(imports: [item])
        let storeURL = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let store = ModPermissionStore(fileURL: storeURL)
        defer { try? FileManager.default.removeItem(at: storeURL.deletingLastPathComponent().appendingPathComponent(storeURL.lastPathComponent)) }

        XCTAssertThrowsError(try policy.authorizeCall(
            importName: item.name, payloadByteCount: 4, modID: "com.example.mod",
            declaredCapabilities: [item.capabilityID], declaredPermissions: [permission],
            permissionStore: store
        ))
        try store.grant(permission, to: "com.example.mod")
        XCTAssertNoThrow(try policy.authorizeCall(
            importName: item.name, payloadByteCount: 4, modID: "com.example.mod",
            declaredCapabilities: [item.capabilityID], declaredPermissions: [permission],
            permissionStore: store
        ))
        try store.revoke(permission, from: "com.example.mod")
        XCTAssertThrowsError(try policy.authorizeCall(
            importName: item.name, payloadByteCount: 4, modID: "com.example.mod",
            declaredCapabilities: [item.capabilityID], declaredPermissions: [permission],
            permissionStore: store
        ))
    }


    func testPermissionFreeImportStillValidatesMODIdentityAndStore() throws {
        let item = try BeModHostImport(name: "core.log", capabilityID: "core.logging")
        let policy = try BeModHostImportPolicy(imports: [item])
        let store = ModPermissionStore(
            fileURL: FileManager.default.temporaryDirectory
                .appendingPathComponent(UUID().uuidString)
                .appendingPathComponent("permissions.json")
        )

        XCTAssertThrowsError(try policy.authorizeCall(
            importName: item.name, payloadByteCount: 0, modID: "INVALID",
            declaredCapabilities: [item.capabilityID], declaredPermissions: [],
            permissionStore: store
        ))
    }

    func testPayloadLimitIsEnforcedBeforeDispatch() throws {
        let item = try BeModHostImport(name: "core.log", capabilityID: "core.logging")
        let policy = try BeModHostImportPolicy(imports: [item])
        let store = ModPermissionStore(fileURL: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        XCTAssertThrowsError(try policy.authorizeCall(
            importName: item.name, payloadByteCount: policy.limits.maximumHostCallPayloadBytes + 1,
            modID: "com.example.mod", declaredCapabilities: [item.capabilityID],
            declaredPermissions: [], permissionStore: store
        ))
    }
}
