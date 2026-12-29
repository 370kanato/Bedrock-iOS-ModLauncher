import XCTest
@testable import BedrockModMenu

final class InstallableModMenuEntryTests: XCTestCase {
    func testDataPackageIdentityIsDistinctFromExecutableModPackage() {
        let mod = InstallableModMenuEntry(
            modID: "org.example.shared",
            displayName: "Example MOD",
            version: "1.0.0",
            runtimeKind: "wasm"
        )
        let dataPackage = InstallableModMenuEntry(
            modID: "org.example.shared",
            displayName: "Example Resources",
            version: "1.0.0",
            runtimeKind: "data:resource",
            isDataPackage: true
        )

        XCTAssertNotEqual(mod.id, dataPackage.id)
        XCTAssertFalse(mod.isDataPackage)
        XCTAssertTrue(dataPackage.isDataPackage)
        XCTAssertFalse(dataPackage.enabledForNextLaunch)
    }
}
