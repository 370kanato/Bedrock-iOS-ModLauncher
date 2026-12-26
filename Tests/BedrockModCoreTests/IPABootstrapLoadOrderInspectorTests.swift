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

    func testAcceptsValidDependencyFirstLoadOrder() throws {
        let (root, archive, entries) = try makeArchive(with: Data("org.example.base\norg.example.addon\n".utf8))
        defer { try? FileManager.default.removeItem(at: root) }
        let result = try IPABootstrapLoadOrderInspector.inspect(
            archive: archive,
            appBundlePath: "Payload/Game.app",
            entriesByPath: entries,
            embeddedFrameworks: [summary("org.example.base"), summary("org.example.addon")]
        )
        XCTAssertEqual(result, ["org.example.base", "org.example.addon"])
    }

    func testRejectsLoadOrderPayloadWithMismatchedCRC32() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let loadOrder = root.appendingPathComponent("load-order.txt")
        try Data("org.example.mod\n".utf8).write(to: loadOrder)
        let ipaURL = root.appendingPathComponent("crc-load-order.ipa")
        do {
            let writer = try Archive(url: ipaURL, accessMode: .create)
            try writer.addEntry(
                with: "Payload/Game.app/BedrockIOSMods/load-order.txt",
                fileURL: loadOrder,
                compressionMethod: .none
            )
        }
        try corruptStoredEntryPayload(
            "Payload/Game.app/BedrockIOSMods/load-order.txt",
            in: ipaURL
        )
        let archive = try Archive(url: ipaURL, accessMode: .read)
        let entries = Dictionary(uniqueKeysWithValues: archive.map { ($0.path, $0) })
        XCTAssertThrowsError(try IPABootstrapLoadOrderInspector.inspect(
            archive: archive,
            appBundlePath: "Payload/Game.app",
            entriesByPath: entries,
            embeddedFrameworks: [summary("org.example.mod")]
        )) { error in
            XCTAssertEqual(error as? IPABootstrapLoadOrderError, .entryChecksumMismatch)
        }
    }

    func testRejectsInvalidMODID() throws {
        let (root, archive, entries) = try makeArchive(with: Data("invalid\n".utf8))
        defer { try? FileManager.default.removeItem(at: root) }
        XCTAssertThrowsError(try IPABootstrapLoadOrderInspector.inspect(
            archive: archive, appBundlePath: "Payload/Game.app",
            entriesByPath: entries, embeddedFrameworks: []
        )) { XCTAssertEqual($0 as? IPABootstrapLoadOrderError, .invalidModID("invalid")) }
    }

    func testRejectsDuplicateMODID() throws {
        let (root, archive, entries) = try makeArchive(with: Data("org.example.mod\norg.example.mod\n".utf8))
        defer { try? FileManager.default.removeItem(at: root) }
        XCTAssertThrowsError(try IPABootstrapLoadOrderInspector.inspect(
            archive: archive, appBundlePath: "Payload/Game.app",
            entriesByPath: entries, embeddedFrameworks: [summary("org.example.mod")]
        )) { XCTAssertEqual($0 as? IPABootstrapLoadOrderError, .duplicateModID("org.example.mod")) }
    }

    func testRejectsMissingEmbeddedFramework() throws {
        let (root, archive, entries) = try makeArchive(with: Data("org.example.missing\n".utf8))
        defer { try? FileManager.default.removeItem(at: root) }
        XCTAssertThrowsError(try IPABootstrapLoadOrderInspector.inspect(
            archive: archive, appBundlePath: "Payload/Game.app",
            entriesByPath: entries, embeddedFrameworks: []
        )) { XCTAssertEqual($0 as? IPABootstrapLoadOrderError, .frameworkNotEmbedded("org.example.missing")) }
    }

    func testRejectsMissingRegistrationSymbol() throws {
        let (root, archive, entries) = try makeArchive(with: Data("org.example.mod\n".utf8))
        defer { try? FileManager.default.removeItem(at: root) }
        XCTAssertThrowsError(try IPABootstrapLoadOrderInspector.inspect(
            archive: archive, appBundlePath: "Payload/Game.app",
            entriesByPath: entries, embeddedFrameworks: [summary("org.example.mod", hasModRegistrationExport: false)]
        )) { XCTAssertEqual($0 as? IPABootstrapLoadOrderError, .missingRegistrationSymbol("org.example.mod")) }
    }

    func testAllowsUnsignedFrameworkDuringPreSigningValidation() throws {
        let (root, archive, entries) = try makeArchive(with: Data("org.example.mod\n".utf8))
        defer { try? FileManager.default.removeItem(at: root) }
        let result = try IPABootstrapLoadOrderInspector.inspect(
            archive: archive,
            appBundlePath: "Payload/Game.app",
            entriesByPath: entries,
            embeddedFrameworks: [
                summary("org.example.mod", teamMatchesHost: nil, hasCodeResources: false)
            ],
            requireSignedFrameworks: false
        )
        XCTAssertEqual(result, ["org.example.mod"])
    }

    func testRejectsFrameworkWithMismatchedTeamIdentifier() throws {
        let (root, archive, entries) = try makeArchive(with: Data("org.example.mod\n".utf8))
        defer { try? FileManager.default.removeItem(at: root) }
        XCTAssertThrowsError(try IPABootstrapLoadOrderInspector.inspect(
            archive: archive, appBundlePath: "Payload/Game.app",
            entriesByPath: entries, embeddedFrameworks: [summary("org.example.mod", teamMatchesHost: false)]
        )) { XCTAssertEqual($0 as? IPABootstrapLoadOrderError, .teamIdentifierMismatch("org.example.mod")) }
    }

    func testRejectsFrameworkWithoutCodeResources() throws {
        let (root, archive, entries) = try makeArchive(with: Data("org.example.mod\n".utf8))
        defer { try? FileManager.default.removeItem(at: root) }
        XCTAssertThrowsError(try IPABootstrapLoadOrderInspector.inspect(
            archive: archive, appBundlePath: "Payload/Game.app",
            entriesByPath: entries, embeddedFrameworks: [summary("org.example.mod", hasCodeResources: false)]
        )) { XCTAssertEqual($0 as? IPABootstrapLoadOrderError, .invalidFrameworkCodeResources("org.example.mod")) }
    }

    func testRejectsMalformedFrameworkCodeResources() throws {
        let (root, archive, entries) = try makeArchive(with: Data("org.example.mod\n".utf8))
        defer { try? FileManager.default.removeItem(at: root) }
        XCTAssertThrowsError(try IPABootstrapLoadOrderInspector.inspect(
            archive: archive, appBundlePath: "Payload/Game.app",
            entriesByPath: entries,
            embeddedFrameworks: [summary("org.example.mod", codeResourcesValid: false)]
        )) { XCTAssertEqual($0 as? IPABootstrapLoadOrderError, .invalidFrameworkCodeResources("org.example.mod")) }
    }

    func testRejectsAmbiguousFrameworkIdentifier() throws {
        let (root, archive, entries) = try makeArchive(with: Data("org.example.mod\n".utf8))
        defer { try? FileManager.default.removeItem(at: root) }
        XCTAssertThrowsError(try IPABootstrapLoadOrderInspector.inspect(
            archive: archive, appBundlePath: "Payload/Game.app",
            entriesByPath: entries,
            embeddedFrameworks: [summary("org.example.mod"), summary("org.example.mod")]
        )) { XCTAssertEqual($0 as? IPABootstrapLoadOrderError, .ambiguousFramework("org.example.mod")) }
    }

    func testRejectsMoreThanMaximumMODs() throws {
        let ids = (0...IPABootstrapLoadOrderInspector.maximumMods).map { "org.example.mod\($0)" }
        let (root, archive, entries) = try makeArchive(with: Data((ids.joined(separator: "\n") + "\n").utf8))
        defer { try? FileManager.default.removeItem(at: root) }
        XCTAssertThrowsError(try IPABootstrapLoadOrderInspector.inspect(
            archive: archive, appBundlePath: "Payload/Game.app",
            entriesByPath: entries, embeddedFrameworks: []
        )) { XCTAssertEqual($0 as? IPABootstrapLoadOrderError, .tooManyMods) }
    }

    func testRejectsInvalidUTF8() throws {
        let (root, archive, entries) = try makeArchive(with: Data([0xff, 0xfe]))
        defer { try? FileManager.default.removeItem(at: root) }
        XCTAssertThrowsError(try IPABootstrapLoadOrderInspector.inspect(
            archive: archive, appBundlePath: "Payload/Game.app",
            entriesByPath: entries, embeddedFrameworks: []
        )) { XCTAssertEqual($0 as? IPABootstrapLoadOrderError, .invalidUTF8) }
    }

    func testRejectsOversizedLoadOrder() throws {
        let (root, archive, entries) = try makeArchive(with: Data(repeating: 0x61, count: Int(IPABootstrapLoadOrderInspector.maximumFileBytes + 1)))
        defer { try? FileManager.default.removeItem(at: root) }
        XCTAssertThrowsError(try IPABootstrapLoadOrderInspector.inspect(
            archive: archive, appBundlePath: "Payload/Game.app",
            entriesByPath: entries, embeddedFrameworks: []
        )) { XCTAssertEqual($0 as? IPABootstrapLoadOrderError, .fileTooLarge) }
    }

    private func corruptStoredEntryPayload(_ path: String, in archiveURL: URL) throws {
        var data = try Data(contentsOf: archiveURL)
        let targetName = Data(path.utf8)
        var corrupted = false
        guard data.count >= 30 else { throw IPABootstrapLoadOrderError.invalidFileEntry }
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
        guard corrupted else { throw IPABootstrapLoadOrderError.invalidFileEntry }
        try data.write(to: archiveURL)
    }

    private func summary(
        _ id: String,
        hasModRegistrationExport: Bool = true,
        teamMatchesHost: Bool? = true,
        hasCodeResources: Bool = true,
        codeResourcesValid: Bool = true
    ) -> IPAEmbeddedFrameworkSummary {
        IPAEmbeddedFrameworkSummary(
            bundlePath: "Payload/Game.app/Frameworks/\(id).framework",
            bundleIdentifier: id,
            executableName: "MOD",
            installName: "@rpath/MOD.framework/MOD",
            hasModRegistrationExport: hasModRegistrationExport,
            isReferencedByMainExecutable: false,
            codeDirectoryIdentifier: id,
            teamIdentifier: teamMatchesHost == true ? "TEAMID1234" : (teamMatchesHost == false ? "OTHERTEAM1" : nil),
            teamIdentifierMatchesHost: teamMatchesHost,
            hasCodeResources: hasCodeResources,
            codeResourcesIsValidPropertyList: hasCodeResources ? codeResourcesValid : nil,
            inspectionError: nil
        )
    }

    private func makeArchive(with loadOrder: Data) throws -> (URL, Archive, [String: Entry]) {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let app = root.appendingPathComponent("Payload/Game.app/BedrockIOSMods", isDirectory: true)
        try FileManager.default.createDirectory(at: app, withIntermediateDirectories: true)
        try loadOrder.write(to: app.appendingPathComponent("load-order.txt"))
        let archiveURL = root.appendingPathComponent("test.ipa")
        try FileManager.default.zipItem(at: root.appendingPathComponent("Payload"), to: archiveURL, shouldKeepParent: true)
        let archive = try Archive(url: archiveURL, accessMode: .read)
        let entries = Dictionary(uniqueKeysWithValues: archive.map { ($0.path, $0) })
        return (root, archive, entries)
    }
}
