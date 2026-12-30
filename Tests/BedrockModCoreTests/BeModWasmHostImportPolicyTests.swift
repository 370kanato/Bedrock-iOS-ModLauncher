import XCTest
@testable import BedrockModCore

final class BeModWasmHostImportPolicyTests: XCTestCase {
    func testExecutionPolicyRejectsUnboundedValues() {
        XCTAssertThrowsError(try BeModWasmExecutionPolicy(maximumLinearMemoryBytes: UInt64.max))
        XCTAssertThrowsError(try BeModWasmExecutionPolicy(maximumInstances: 0))
        XCTAssertThrowsError(try BeModWasmExecutionPolicy(maximumInstances: 17))
        XCTAssertThrowsError(try BeModWasmExecutionPolicy(maximumStackBytes: 2 * 1024 * 1024))
        XCTAssertThrowsError(try BeModWasmExecutionPolicy(maximumHostCallPayloadBytes: 8 * 1024))
        let policy = BeModWasmExecutionPolicy.conservativeDefault()
        XCTAssertEqual(policy.maximumLinearMemoryBytes, 64 * 1024 * 1024)
        XCTAssertEqual(policy.maximumStackBytes, 1024 * 1024)
        XCTAssertEqual(policy.maximumInstances, 16)
        XCTAssertEqual(policy.maximumHostCallPayloadBytes, 4 * 1024)
        XCTAssertEqual(policy.wallClockLimitMilliseconds, 0)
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

    func testHostCallBudgetChargesAggregateCallsBytesAndWork() throws {
        let budget = try BeModWasmHostCallBudget(
            maximumCalls: 2,
            maximumPayloadBytes: 8,
            maximumWorkUnits: 10
        )
        try budget.charge(payloadBytes: 4, workUnits: 3)
        try budget.charge(payloadBytes: 4, workUnits: 7)
        let snapshot = budget.snapshot()
        XCTAssertEqual(snapshot.calls, 2)
        XCTAssertEqual(snapshot.payloadBytes, 8)
        XCTAssertEqual(snapshot.workUnits, 10)
        XCTAssertThrowsError(try budget.charge(payloadBytes: 0, workUnits: 0)) { error in
            XCTAssertEqual(error as? BeModWasmPolicyError, .hostBudgetExceeded)
        }
        // Rejected charges do not mutate the counters.
        let afterRejection = budget.snapshot()
        XCTAssertEqual(afterRejection.calls, 2)
        XCTAssertEqual(afterRejection.payloadBytes, 8)
        XCTAssertEqual(afterRejection.workUnits, 10)
    }

    func testHostCallBudgetRejectsOverflowAndInvalidLimits() throws {
        XCTAssertThrowsError(try BeModWasmHostCallBudget(maximumCalls: 0))
        let budget = try BeModWasmHostCallBudget(
            maximumCalls: 4,
            maximumPayloadBytes: 8,
            maximumWorkUnits: 8
        )
        try budget.charge(payloadBytes: 8, workUnits: 1)
        XCTAssertThrowsError(try budget.charge(payloadBytes: UInt64.max, workUnits: 1))
        XCTAssertEqual(budget.snapshot().calls, 1)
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
