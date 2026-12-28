import XCTest
import BedrockBootstrap

final class BedrockBootstrapSurfaceTests: XCTestCase {
    func testBootstrapPublicAPIIsLinked() {
        XCTAssertEqual(BIModBootstrapLoadedCount(), 0)
        _ = BIModBootstrapLoadFrameworks(nil, 0)
    }

    func testRegistrySnapshotRejectsOutOfRangeIndex() {
        XCTAssertEqual(BIModBootstrapRegisteredCount(), 0)
        var info = BIModRuntimeModInfo()
        info.struct_size = UInt32(MemoryLayout<BIModRuntimeModInfo>.size)
        XCTAssertNotEqual(BIModBootstrapGetModInfo(0, &info), BI_MOD_OK)
    }

    func testFailureSnapshotRejectsOutOfRangeIndex() {
        XCTAssertEqual(BIModBootstrapFailureCount(), 0)
        var info = BIModRuntimeFailureInfo()
        info.struct_size = UInt32(MemoryLayout<BIModRuntimeFailureInfo>.size)
        XCTAssertNotEqual(BIModBootstrapGetFailureInfo(0, &info), BI_MOD_OK)
    }
}
