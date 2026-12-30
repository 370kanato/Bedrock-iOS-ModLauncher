import XCTest
@testable import BedrockModCore

final class BeModWasmHostAPIRegistryTests: XCTestCase {
    func testAcceptsExactBuiltInLoggingAPIVersion() throws {
        let requirement = try BeModWasmAPIRequirement(id: "bemod.logging", version: "1.0.0")
        let available = try BeModWasmHostAPIVersionRegistry.validate([requirement])
        XCTAssertEqual(available, ["bemod.logging"])
        XCTAssertEqual(try BeModWasmHostAPIVersionRegistry.mask(for: available), 1)
    }

    func testRejectsUnknownOrMismatchedRequiredAPI() throws {
        let unknown = try BeModWasmAPIRequirement(id: "bemod.world", version: "1.0.0")
        XCTAssertThrowsError(try BeModWasmHostAPIVersionRegistry.validate([unknown]))
        let mismatch = try BeModWasmAPIRequirement(id: "bemod.logging", version: "2.0.0")
        XCTAssertThrowsError(try BeModWasmHostAPIVersionRegistry.validate([mismatch]))
    }

    func testLoggingAPIHasNoFilesystemNetworkOrGameplayPermissions() throws {
        let logging = try BeModWasmAPIRequirement(id: "bemod.logging", version: "1.0.0")
        let available = try BeModWasmHostAPIVersionRegistry.validate([logging])
        XCTAssertTrue(try BeModWasmHostAPIVersionRegistry.requiredPermissions(for: available).isEmpty)
    }

    func testGameSnapshotAPIRequiresDedicatedReadPermission() throws {
        let snapshot = try BeModWasmAPIRequirement(id: "bemod.game.snapshot", version: "1.0.0")
        let available = try BeModWasmHostAPIVersionRegistry.validate([snapshot])
        XCTAssertEqual(try BeModWasmHostAPIVersionRegistry.mask(for: available), 2)
        XCTAssertEqual(
            try BeModWasmHostAPIVersionRegistry.requiredPermissions(for: available),
            [ModPermissionID.gameSnapshotRead]
        )
    }

    func testGameEventsAPIEnablesHostDispatchedCallbacksWithoutGameReadPermission() throws {
        let events = try BeModWasmAPIRequirement(id: "bemod.game.events", version: "1.0.0")
        let available = try BeModWasmHostAPIVersionRegistry.validate([events])
        XCTAssertEqual(try BeModWasmHostAPIVersionRegistry.mask(for: available), 4)
        XCTAssertTrue(try BeModWasmHostAPIVersionRegistry.requiredPermissions(for: available).isEmpty)
    }

    func testUnknownOptionalAPIIsIgnoredButDuplicatesAreRejected() throws {
        let optional = try BeModWasmAPIRequirement(id: "bemod.world", version: "1.0.0", optional: true)
        XCTAssertTrue(try BeModWasmHostAPIVersionRegistry.validate([optional]).isEmpty)
        let logging = try BeModWasmAPIRequirement(id: "bemod.logging", version: "1.0.0")
        XCTAssertThrowsError(try BeModWasmHostAPIVersionRegistry.validate([logging, logging]))
    }
    func testAllBuiltInHostAPIsProduceTheNativeABIV3Mask() throws {
        let requirements = [
            try BeModWasmAPIRequirement(id: "bemod.logging", version: "1.0.0"),
            try BeModWasmAPIRequirement(id: "bemod.game.snapshot", version: "1.0.0"),
            try BeModWasmAPIRequirement(id: "bemod.game.events", version: "1.0.0")
        ]
        let available = try BeModWasmHostAPIVersionRegistry.validate(requirements)
        XCTAssertEqual(try BeModWasmHostAPIVersionRegistry.mask(for: available), 7)
        XCTAssertEqual(try BeModWasmHostAPIVersionRegistry.requiredPermissions(for: available),
                       [ModPermissionID.gameSnapshotRead])
    }

}
