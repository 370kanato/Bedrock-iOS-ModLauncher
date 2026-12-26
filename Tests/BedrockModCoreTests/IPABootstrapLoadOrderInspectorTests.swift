import Foundation
import XCTest
import ZIPFoundation
@testable import BedrockModCore

final class IPABootstrapLoadOrderInspectorTests: XCTestCase {
    func testMissingLoadOrderIsNil() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("load-order-empty-\(UUID().uuidString).zip")
        defer { try? FileManager.default.removeItem(at: url) }
        let archive = try Archive(url: url, accessMode: .create)
        XCTAssertNil(try IPABootstrapLoadOrderInspector.inspect(
            archive: archive,
            appBundlePath: "Payload/Game.app",
            entriesByPath: [:],
            embeddedFrameworks: []
        ))
    }
}
