import Foundation
import XCTest
import ZIPFoundation
@testable import BedrockModCore

final class IPAEmbeddedFrameworkInspectorTests: XCTestCase {
    func testReportsEmptyTopLevelFrameworkDirectoryEntry() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let emptyFramework = root.appendingPathComponent("Payload/Test.app/Frameworks/Empty.framework", isDirectory: true)
        try FileManager.default.createDirectory(at: emptyFramework, withIntermediateDirectories: true)
        let archiveURL = root.appendingPathComponent("empty-framework.ipa")
        try FileManager.default.zipItem(at: root.appendingPathComponent("Payload"), to: archiveURL, shouldKeepParent: true)
        let archive = try Archive(url: archiveURL, accessMode: .read)
        let entries = Dictionary(uniqueKeysWithValues: archive.map { ($0.path, $0) })
        let result = try IPAEmbeddedFrameworkInspector.inspect(
            archive: archive,
            appBundlePath: "Payload/Test.app",
            entriesByPath: entries,
            hostTeamIdentifier: nil,
            mainExecutableDependencies: []
        )
        XCTAssertEqual(result.frameworks.count, 1)
        XCTAssertNotNil(result.frameworks.first?.inspectionError)
    }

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
