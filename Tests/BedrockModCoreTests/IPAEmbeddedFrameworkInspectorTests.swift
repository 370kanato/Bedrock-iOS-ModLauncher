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

    func testReportsFrameworkExecutableCRCMismatch() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let infoURL = root.appendingPathComponent("Framework-Info.plist")
        let info: [String: Any] = [
            "CFBundlePackageType": "FMWK",
            "CFBundleIdentifier": "org.example.sample",
            "CFBundleExecutable": "Sample"
        ]
        try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0).write(to: infoURL)
        let executableURL = root.appendingPathComponent("Sample")
        try Data(repeating: 0x41, count: 64).write(to: executableURL)
        let archiveURL = root.appendingPathComponent("crc-framework.ipa")
        do {
            let writer = try Archive(url: archiveURL, accessMode: .create)
            try writer.addEntry(
                with: "Payload/Game.app/Frameworks/Sample.framework/Info.plist",
                fileURL: infoURL,
                compressionMethod: .none
            )
            try writer.addEntry(
                with: "Payload/Game.app/Frameworks/Sample.framework/Sample",
                fileURL: executableURL,
                compressionMethod: .none
            )
        }
        try corruptStoredEntryPayload(
            "Payload/Game.app/Frameworks/Sample.framework/Sample",
            in: archiveURL
        )
        let archive = try Archive(url: archiveURL, accessMode: .read)
        let entries = Dictionary(uniqueKeysWithValues: archive.map { ($0.path, $0) })
        let result = try IPAEmbeddedFrameworkInspector.inspect(
            archive: archive,
            appBundlePath: "Payload/Game.app",
            entriesByPath: entries,
            hostTeamIdentifier: nil,
            mainExecutableDependencies: []
        )
        XCTAssertTrue(result.frameworks.first?.inspectionError?.contains("CRC32") == true)
    }

    private func corruptStoredEntryPayload(_ path: String, in archiveURL: URL) throws {
        var data = try Data(contentsOf: archiveURL)
        let targetName = Data(path.utf8)
        var corrupted = false
        guard data.count >= 30 else { throw IPAArchiveInspectionError.malformedArchive }
        for offset in 0...(data.count - 30) {
            let signature = UInt32(data[offset]) |
                (UInt32(data[offset + 1]) << 8) |
                (UInt32(data[offset + 2]) << 16) |
                (UInt32(data[offset + 3]) << 24)
            guard signature == 0x04034b50 else { continue }
            let nameLength = Int(data[offset + 26]) | (Int(data[offset + 27]) << 8)
            let extraLength = Int(data[offset + 28]) | (Int(data[offset + 29]) << 8)
            let nameStart = offset + 30
            let nameEnd = nameStart + nameLength
            let payloadStart = nameEnd + extraLength
            guard nameEnd <= data.count, payloadStart < data.count else { continue }
            if data[nameStart..<nameEnd] == targetName {
                data[payloadStart] ^= 0xff
                corrupted = true
                break
            }
        }
        guard corrupted else { throw IPAArchiveInspectionError.malformedArchive }
        try data.write(to: archiveURL)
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
