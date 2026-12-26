import XCTest
import ZIPFoundation
@testable import BedrockModCore

final class ModArchiveInstallerTests: XCTestCase {
    func testInstallsAndInspectsRealIOSModZip() throws {
        let parent = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: parent) }

        let source = parent.appendingPathComponent("source", isDirectory: true)
        let framework = source.appendingPathComponent("Frameworks/Example.framework", isDirectory: true)
        try FileManager.default.createDirectory(at: framework, withIntermediateDirectories: true)
        try writeValidFramework(at: framework, name: "Example", bundleIdentifier: "org.example.realzip")
        let manifest = """
        {"schemaVersion":1,"id":"org.example.realzip","name":"Real ZIP","version":"1.0.0","target":{"platform":"ios","game":"minecraft-bedrock","architectures":["arm64"],"minecraftVersions":["1.x.y"]},"loader":{"id":"bedrock-ios-native-loader","apiVersion":"1.0"},"capabilities":[],"signature":{"required":true,"teamIdPolicy":"must-match-host-app-after-packaging"},"dependencies":[],"conflicts":[],"binary":{"kind":"framework","path":"Frameworks/Example.framework","entrySymbol":"BIModGetRegistration"},"checksums":{"algorithm":"sha256","file":"Checksums/SHA256SUMS"}}
        """
        try writeManifestAndChecksums(manifest, at: source)

        let zipURL = parent.appendingPathComponent("sample.iosmod")
        try FileManager.default.zipItem(at: source, to: zipURL, shouldKeepParent: false)

        let destination = parent.appendingPathComponent("InstalledMOD", isDirectory: true)
        let result = try ModArchiveInstaller.install(archiveAt: zipURL, to: destination)

        XCTAssertEqual(result.manifest.id, "org.example.realzip")
        XCTAssertTrue(FileManager.default.fileExists(atPath: result.frameworkURL.appendingPathComponent("Example").path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: destination.appendingPathComponent("mod.json").path))
    }


    func testRejectsInvalidArchiveAndRemovesPrivateSnapshot() throws {
        let parent = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: parent) }

        let temporaryDirectory = FileManager.default.temporaryDirectory
        let snapshotsBefore = Set(try FileManager.default.contentsOfDirectory(atPath: temporaryDirectory.path)
            .filter { $0.hasPrefix(".iosmod-archive-") })
        let archive = parent.appendingPathComponent("invalid.iosmod")
        try Data("not a ZIP archive".utf8).write(to: archive)
        let destination = parent.appendingPathComponent("InstalledMOD", isDirectory: true)

        XCTAssertThrowsError(try ModArchiveInstaller.install(archiveAt: archive, to: destination))
        let snapshotsAfter = Set(try FileManager.default.contentsOfDirectory(atPath: temporaryDirectory.path)
            .filter { $0.hasPrefix(".iosmod-archive-") })
        XCTAssertEqual(snapshotsAfter, snapshotsBefore)
        XCTAssertFalse(FileManager.default.fileExists(atPath: destination.path))
    }

    func testRejectsExistingDestinationWithoutOverwriting() throws {
        let parent = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: parent) }
        let destination = parent.appendingPathComponent("Installed", isDirectory: true)
        try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: true)
        XCTAssertThrowsError(try ModArchiveInstaller.install(
            archiveAt: parent.appendingPathComponent("missing.iosmod"),
            to: destination
        ))
        XCTAssertTrue(FileManager.default.fileExists(atPath: destination.path))
    }

    private func writeManifestAndChecksums(_ manifest: String, at root: URL) throws {
        try Data(manifest.utf8).write(to: root.appendingPathComponent("mod.json"))
        let checksumDirectory = root.appendingPathComponent("Checksums", isDirectory: true)
        try FileManager.default.createDirectory(at: checksumDirectory, withIntermediateDirectories: true)
        let paths = [
            "mod.json",
            "Frameworks/Example.framework/Info.plist",
            "Frameworks/Example.framework/Example"
        ]
        var lines: [String] = []
        for path in paths {
            let url = try ModPackagePath.resolve(path, under: root)
            lines.append("\(try SHA256Hasher.hexDigest(fileAt: url))  \(path)")
        }
        try Data((lines.joined(separator: "\n") + "\n").utf8)
            .write(to: checksumDirectory.appendingPathComponent("SHA256SUMS"))
    }

    private func writeValidFramework(at root: URL, name: String, bundleIdentifier: String) throws {
        let plist: [String: Any] = [
            "CFBundlePackageType": "FMWK",
            "CFBundleIdentifier": bundleIdentifier,
            "CFBundleExecutable": name
        ]
        let plistData = try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
        try plistData.write(to: root.appendingPathComponent("Info.plist"))
        try makeMachO(name: name).write(to: root.appendingPathComponent(name))
    }

    private func makeMachO(name: String) -> Data {
        let installName = "@rpath/\(name).framework/\(name)"
        var string = Data(installName.utf8)
        string.append(0)
        let dylibCommandSize = (24 + string.count + 7) & ~7
        var commands = Data()
        appendLE32(0x0d, to: &commands)
        appendLE32(UInt32(dylibCommandSize), to: &commands)
        appendLE32(24, to: &commands)
        appendLE32(0, to: &commands)
        appendLE32(0, to: &commands)
        appendLE32(0, to: &commands)
        commands.append(string)
        while commands.count < dylibCommandSize { commands.append(0) }
        
        let symbolOffset = UInt32(32 + commands.count + 24)
        let stringsOffset = symbolOffset + 16
        var symbol = Data()
        appendLE32(1, to: &symbol)
        symbol.append(0x0f)
        symbol.append(1)
        symbol.append(contentsOf: [0, 0])
        appendLE32(0x1000, to: &symbol)
        appendLE32(0, to: &symbol)
        var symbolStrings = Data([0])
        symbolStrings.append(Data("_BIModGetRegistration".utf8))
        symbolStrings.append(0)
        appendLE32(0x2, to: &commands)
        appendLE32(24, to: &commands)
        appendLE32(symbolOffset, to: &commands)
        appendLE32(1, to: &commands)
        appendLE32(stringsOffset, to: &commands)
        appendLE32(UInt32(symbolStrings.count), to: &commands)

        var data = Data()
        appendLE32(0xfeedfacf, to: &data)
        appendLE32(0x0100000c, to: &data)
        appendLE32(0, to: &data)
        appendLE32(6, to: &data)
        appendLE32(UInt32(1 + 0 + 1), to: &data)
        appendLE32(UInt32(commands.count), to: &data)
        appendLE32(0, to: &data)
        appendLE32(0, to: &data)
        data.append(commands)
        data.append(symbol)
        data.append(symbolStrings)
        return data
    }

    private func appendLE32(_ value: UInt32, to data: inout Data) {
        data.append(UInt8(value & 0xff))
        data.append(UInt8((value >> 8) & 0xff))
        data.append(UInt8((value >> 16) & 0xff))
        data.append(UInt8((value >> 24) & 0xff))
    }

    private func makeTemporaryDirectory() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }
}
