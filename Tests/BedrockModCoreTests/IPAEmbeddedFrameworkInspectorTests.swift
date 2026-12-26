import Foundation
import XCTest
import ZIPFoundation
@testable import BedrockModCore

final class IPAEmbeddedFrameworkInspectorTests: XCTestCase {
    func testEmptyAppReportsNoFrameworksAndMissingCodeResources() throws {
        let archiveURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("empty-framework-inspection-\(UUID().uuidString).zip")
        defer { try? FileManager.default.removeItem(at: archiveURL) }
        let archive = try Archive(url: archiveURL, accessMode: .create)
        let result = try IPAEmbeddedFrameworkInspector.inspect(
            archive: archive,
            appBundlePath: "Payload/Test.app",
            entriesByPath: [:],
            hostTeamIdentifier: "ABCDE12345",
            mainExecutableDependencies: []
        )
        XCTAssertTrue(result.frameworks.isEmpty)
        XCTAssertFalse(result.appCodeResourcesPresent)
        XCTAssertTrue(result.allFrameworksHaveCodeResources)
        XCTAssertTrue(result.allFrameworkTeamsMatchHost)
    }
}
