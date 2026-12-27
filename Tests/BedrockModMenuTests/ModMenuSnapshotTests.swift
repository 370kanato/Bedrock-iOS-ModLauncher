import XCTest
@testable import BedrockModMenu

final class ModMenuSnapshotTests: XCTestCase {
    func testSnapshotSortsEntriesAndCountsRuntimeStates() {
        let snapshot = ModMenuSnapshot(entries: [
            ModMenuEntry(modID: "org.example.z", displayName: "Zulu", version: "1.0", state: .active),
            ModMenuEntry(modID: "org.example.a", displayName: "Alpha", version: "2.0", state: .inactive),
            ModMenuEntry(modID: "org.example.f", displayName: "Failed", version: "0.1", state: .failed)
        ])

        XCTAssertEqual(snapshot.entries.map(\.displayName), ["Alpha", "Failed", "Zulu"])
        XCTAssertEqual(snapshot.activeCount, 1)
        XCTAssertEqual(snapshot.inactiveCount, 1)
        XCTAssertEqual(snapshot.failedCount, 1)
    }

    func testBootstrapBridgeReturnsEmptySnapshotWhenNoMODsAreRegistered() {
        let snapshot = BootstrapSnapshotBridge.readSnapshot()
        XCTAssertTrue(snapshot.entries.isEmpty)
        XCTAssertEqual(snapshot.activeCount, 0)
    }

    func testEmptySnapshotHasZeroCounts() {
        let snapshot = ModMenuSnapshot(entries: [])
        XCTAssertTrue(snapshot.entries.isEmpty)
        XCTAssertEqual(snapshot.activeCount, 0)
        XCTAssertEqual(snapshot.inactiveCount, 0)
        XCTAssertEqual(snapshot.failedCount, 0)
    }
}
