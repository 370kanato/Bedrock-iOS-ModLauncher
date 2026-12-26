import XCTest
import BedrockBootstrap

final class BedrockBootstrapSurfaceTests: XCTestCase {
    func testBootstrapPublicAPIIsLinked() {
        XCTAssertEqual(BIModBootstrapLoadedCount(), 0)
        _ = BIModBootstrapLoadFrameworks(nil, 0)
    }
}
