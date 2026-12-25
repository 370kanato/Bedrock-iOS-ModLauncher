import XCTest
import ZIPFoundation
@testable import BedrockModCore

final class ModArchiveInstallerTests: XCTestCase {
    func testInstallsAndInspectsRealIOSModZip() throws {
        let parent = makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: parent) }

        let source = parent.appendingPathComponent("source", isDirectory: true)
        let framework = source.appendingPathComponent("Frameworks/Example.framework", isDirectory: true)
        try FileManager.default.createDirectory(at: framework, withIntermediateDirectories: true)
        try Data("plist".utf8).write(to: framework.appendingPathComponent("Info.plist"))
        try Data([0xCA, 0xFE, 0xBA, 0xBE]).write(to: framework.appendingPathComponent("Example"))
        let manifest = """
        {"schemaVersion":1,"id":"org.example.realzip","name":"Real ZIP","version":"1.0.0","dependencies":[],"conflicts":[],"binary":{"kind":"framework","path":"Frameworks/Example.framework","entrySymbol":"BIModGetRegistration"}}
        """
        try Data(manifest.utf8).write(to: source.appendingPathComponent("mod.json"))

        let zipURL = parent.appendingPathComponent("sample.iosmod")
        try FileManager.default.zipItem(at: source, to: zipURL, shouldKeepParent: false)

        let destination = parent.appendingPathComponent("InstalledMOD", isDirectory: true)
        let result = try ModArchiveInstaller.install(archiveAt: zipURL, to: destination)

        XCTAssertEqual(result.manifest.id, "org.example.realzip")
        XCTAssertTrue(FileManager.default.fileExists(atPath: result.frameworkURL.appendingPathComponent("Example").path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: destination.appendingPathComponent("mod.json").path))
    }

    func testRejectsExistingDestinationWithoutOverwriting() throws {
        let parent = makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: parent) }
        let destination = parent.appendingPathComponent("Installed", isDirectory: true)
        try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: true)
        XCTAssertThrowsError(try ModArchiveInstaller.install(
            archiveAt: parent.appendingPathComponent("missing.iosmod"),
            to: destination
        ))
        XCTAssertTrue(FileManager.default.fileExists(atPath: destination.path))
    }

    private func makeTemporaryDirectory() -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try! FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }
}
