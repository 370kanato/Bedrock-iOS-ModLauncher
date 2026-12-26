import XCTest
@testable import BedrockModCore

final class ModPackageInspectorTests: XCTestCase {
    func testRejectsTraversalAndAmbiguousPaths() {
        let invalid = ["../outside", "Frameworks/../../outside", "/absolute/path", "C:/outside", "Frameworks\\Mod.framework", "Frameworks//Mod.framework", "./mod.json", "Frameworks/Mod.framework/", ""]
        for path in invalid {
            XCTAssertThrowsError(try ModPackagePath.components(of: path), "Expected rejection for: \(path)")
        }
    }

    func testAcceptsExpectedFrameworkRelativePath() throws {
        XCTAssertEqual(try ModPackagePath.components(of: "Frameworks/ExampleMod.framework"), ["Frameworks", "ExampleMod.framework"])
    }

    func testResolveKeepsPathInsidePackageRoot() throws {
        let root = URL(fileURLWithPath: "/tmp/package", isDirectory: true)
        let resolved = try ModPackagePath.resolve("Frameworks/Example.framework", under: root)
        XCTAssertEqual(resolved.path, "/tmp/package/Frameworks/Example.framework")
    }

    func testInspectorValidatesExtractedFrameworkLayout() throws {
        let root = makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let framework = root.appendingPathComponent("Frameworks/Example.framework", isDirectory: true)
        try FileManager.default.createDirectory(at: framework, withIntermediateDirectories: true)
        try writeValidFramework(at: framework, name: "Example")
        let json = """
        {"schemaVersion":1,"id":"org.example.sample","name":"Sample","version":"1.0.0","target":{"platform":"ios","game":"minecraft-bedrock","architectures":["arm64"],"minecraftVersions":["1.x.y"]},"loader":{"id":"bedrock-ios-native-loader","apiVersion":"0.1"},"capabilities":[],"signature":{"required":true,"teamIdPolicy":"must-match-host-app-after-packaging"},"dependencies":[],"conflicts":[],"binary":{"kind":"framework","path":"Frameworks/Example.framework","entrySymbol":"BIModGetRegistration"},"checksums":{"algorithm":"sha256","file":"Checksums/SHA256SUMS"}}
        """
        try writeManifestAndChecksums(json, at: root)

        let result = try ModPackageInspector.inspect(extractedPackageAt: root)
        XCTAssertEqual(result.manifest.id, "org.example.sample")
        XCTAssertEqual(result.frameworkURL.lastPathComponent, "Example.framework")
    }

    func testInspectorRejectsFrameworkBundleIdentifierMismatch() throws {
        let root = makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let framework = root.appendingPathComponent("Frameworks/Example.framework", isDirectory: true)
        try FileManager.default.createDirectory(at: framework, withIntermediateDirectories: true)
        try writeValidFramework(at: framework, name: "Example", bundleIdentifier: "org.example.other")
        let json = """
        {"schemaVersion":1,"id":"org.example.sample","name":"Sample","version":"1.0.0","target":{"platform":"ios","game":"minecraft-bedrock","architectures":["arm64"],"minecraftVersions":["1.x.y"]},"loader":{"id":"bedrock-ios-native-loader","apiVersion":"0.1"},"capabilities":[],"signature":{"required":true,"teamIdPolicy":"must-match-host-app-after-packaging"},"dependencies":[],"conflicts":[],"binary":{"kind":"framework","path":"Frameworks/Example.framework","entrySymbol":"BIModGetRegistration"},"checksums":{"algorithm":"sha256","file":"Checksums/SHA256SUMS"}}
        """
        try writeManifestAndChecksums(json, at: root)

        XCTAssertThrowsError(try ModPackageInspector.inspect(extractedPackageAt: root)) { error in
            guard case ModPackageInspectionError.invalidFramework = error else {
                return XCTFail("Unexpected error: \\(error)")
            }
        }
    }

    func testInspectorRejectsTamperedResourceChecksum() throws {
        let root = makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let framework = root.appendingPathComponent("Frameworks/Example.framework", isDirectory: true)
        try FileManager.default.createDirectory(at: framework, withIntermediateDirectories: true)
        try writeValidFramework(at: framework, name: "Example")
        let resources = root.appendingPathComponent("Resources", isDirectory: true)
        try FileManager.default.createDirectory(at: resources, withIntermediateDirectories: true)
        let resource = resources.appendingPathComponent("data.bin")
        try Data([1, 2, 3, 4]).write(to: resource)
        let json = """
        {"schemaVersion":1,"id":"org.example.sample","name":"Sample","version":"1.0.0","target":{"platform":"ios","game":"minecraft-bedrock","architectures":["arm64"],"minecraftVersions":["1.x.y"]},"loader":{"id":"bedrock-ios-native-loader","apiVersion":"0.1"},"capabilities":[],"signature":{"required":true,"teamIdPolicy":"must-match-host-app-after-packaging"},"dependencies":[],"conflicts":[],"binary":{"kind":"framework","path":"Frameworks/Example.framework","entrySymbol":"BIModGetRegistration"},"checksums":{"algorithm":"sha256","file":"Checksums/SHA256SUMS"}}
        """
        try writeManifestAndChecksums(json, at: root, files: [
            "mod.json",
            "Frameworks/Example.framework/Info.plist",
            "Frameworks/Example.framework/Example",
            "Resources/data.bin"
        ])
        try Data([9, 8, 7, 6]).write(to: resource)

        XCTAssertThrowsError(try ModPackageInspector.inspect(extractedPackageAt: root)) { error in
            XCTAssertEqual(error as? ModPackageInspectionError, .checksumMismatch("Resources/data.bin"))
        }
    }

    func testInspectorRejectsUnexpectedEntrySymbol() throws {
        let root = makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let framework = root.appendingPathComponent("Frameworks/Example.framework", isDirectory: true)
        try FileManager.default.createDirectory(at: framework, withIntermediateDirectories: true)
        try writeValidFramework(at: framework, name: "Example")
        let json = """
        {"schemaVersion":1,"id":"org.example.sample","name":"Sample","version":"1.0.0","target":{"platform":"ios","game":"minecraft-bedrock","architectures":["arm64"],"minecraftVersions":["1.x.y"]},"loader":{"id":"bedrock-ios-native-loader","apiVersion":"0.1"},"capabilities":[],"signature":{"required":true,"teamIdPolicy":"must-match-host-app-after-packaging"},"dependencies":[],"conflicts":[],"binary":{"kind":"framework","path":"Frameworks/Example.framework","entrySymbol":"WrongEntry"},"checksums":{"algorithm":"sha256","file":"Checksums/SHA256SUMS"}}
        """
        try Data(json.utf8).write(to: root.appendingPathComponent("mod.json"))

        XCTAssertThrowsError(try ModPackageInspector.inspect(extractedPackageAt: root)) { error in
            XCTAssertEqual(error as? ModPackageInspectionError, .malformedManifest)
        }
    }

    func testInspectorRejectsInvalidMachOInsideFramework() throws {
        let root = makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let framework = root.appendingPathComponent("Frameworks/Example.framework", isDirectory: true)
        try FileManager.default.createDirectory(at: framework, withIntermediateDirectories: true)
        try writeValidFramework(at: framework, name: "Example")
        try Data([0xCA, 0xFE, 0xBA, 0xBE]).write(to: framework.appendingPathComponent("Example"))
        let json = """
        {"schemaVersion":1,"id":"org.example.sample","name":"Sample","version":"1.0.0","target":{"platform":"ios","game":"minecraft-bedrock","architectures":["arm64"],"minecraftVersions":["1.x.y"]},"loader":{"id":"bedrock-ios-native-loader","apiVersion":"0.1"},"capabilities":[],"signature":{"required":true,"teamIdPolicy":"must-match-host-app-after-packaging"},"dependencies":[],"conflicts":[],"binary":{"kind":"framework","path":"Frameworks/Example.framework","entrySymbol":"BIModGetRegistration"},"checksums":{"algorithm":"sha256","file":"Checksums/SHA256SUMS"}}
        """
        try writeManifestAndChecksums(json, at: root)

        XCTAssertThrowsError(try ModPackageInspector.inspect(extractedPackageAt: root)) { error in
            guard case ModPackageInspectionError.invalidFramework = error else {
                return XCTFail("Unexpected error: \(error)")
            }
        }
    }

    func testInspectorRejectsFrameworkPathTraversal() throws {
        let root = makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let json = """
        {"schemaVersion":1,"id":"org.example.sample","name":"Sample","version":"1.0.0","target":{"platform":"ios","game":"minecraft-bedrock","architectures":["arm64"],"minecraftVersions":["1.x.y"]},"loader":{"id":"bedrock-ios-native-loader","apiVersion":"0.1"},"capabilities":[],"signature":{"required":true,"teamIdPolicy":"must-match-host-app-after-packaging"},"dependencies":[],"conflicts":[],"binary":{"kind":"framework","path":"Frameworks/../../outside.framework","entrySymbol":"BIModGetRegistration"},"checksums":{"algorithm":"sha256","file":"Checksums/SHA256SUMS"}}
        """
        try Data(json.utf8).write(to: root.appendingPathComponent("mod.json"))
        XCTAssertThrowsError(try ModPackageInspector.inspect(extractedPackageAt: root))
    }

    func testInspectorRejectsSymlinkedFramework() throws {
        let root = makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let frameworks = root.appendingPathComponent("Frameworks", isDirectory: true)
        try FileManager.default.createDirectory(at: frameworks, withIntermediateDirectories: true)
        let outside = makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: outside) }
        let link = frameworks.appendingPathComponent("Linked.framework")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: outside)
        let json = """
        {"schemaVersion":1,"id":"org.example.sample","name":"Sample","version":"1.0.0","target":{"platform":"ios","game":"minecraft-bedrock","architectures":["arm64"],"minecraftVersions":["1.x.y"]},"loader":{"id":"bedrock-ios-native-loader","apiVersion":"0.1"},"capabilities":[],"signature":{"required":true,"teamIdPolicy":"must-match-host-app-after-packaging"},"dependencies":[],"conflicts":[],"binary":{"kind":"framework","path":"Frameworks/Linked.framework","entrySymbol":"BIModGetRegistration"},"checksums":{"algorithm":"sha256","file":"Checksums/SHA256SUMS"}}
        """
        try writeManifestAndChecksums(json, at: root, files: ["mod.json"])
        XCTAssertThrowsError(try ModPackageInspector.inspect(extractedPackageAt: root))
    }

    func testInspectorRejectsSymlinkedPackageRoot() throws {
        let parent = makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: parent) }
        let realRoot = parent.appendingPathComponent("real", isDirectory: true)
        try FileManager.default.createDirectory(at: realRoot, withIntermediateDirectories: true)
        let link = parent.appendingPathComponent("linked", isDirectory: true)
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: realRoot)

        XCTAssertThrowsError(try ModPackageInspector.inspect(extractedPackageAt: link)) { error in
            XCTAssertEqual(error as? ModPackageInspectionError, .symbolicLinkNotAllowed(link.path))
        }
    }

    func testInspectorRejectsUnsupportedTargetPlatform() throws {
        let root = makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let framework = root.appendingPathComponent("Frameworks/Example.framework", isDirectory: true)
        try FileManager.default.createDirectory(at: framework, withIntermediateDirectories: true)
        try writeValidFramework(at: framework, name: "Example")
        let json = """
        {"schemaVersion":1,"id":"org.example.sample","name":"Sample","version":"1.0.0","target":{"platform":"android","game":"minecraft-bedrock","architectures":["arm64"],"minecraftVersions":["1.x.y"]},"loader":{"id":"bedrock-ios-native-loader","apiVersion":"0.1"},"binary":{"kind":"framework","path":"Frameworks/Example.framework","entrySymbol":"BIModGetRegistration"},"dependencies":[],"capabilities":[],"signature":{"required":true,"teamIdPolicy":"must-match-host-app-after-packaging"},"checksums":{"algorithm":"sha256","file":"Checksums/SHA256SUMS"}}
        """
        try writeManifestAndChecksums(json, at: root)
        XCTAssertThrowsError(try ModPackageInspector.inspect(extractedPackageAt: root)) { error in
            XCTAssertEqual(error as? ModPackageInspectionError, .malformedManifest)
        }
    }

    private func writeManifestAndChecksums(
        _ manifest: String,
        at root: URL,
        files: [String] = [
            "mod.json",
            "Frameworks/Example.framework/Info.plist",
            "Frameworks/Example.framework/Example"
        ]
    ) throws {
        try Data(manifest.utf8).write(to: root.appendingPathComponent("mod.json"))
        let checksumDirectory = root.appendingPathComponent("Checksums", isDirectory: true)
        try FileManager.default.createDirectory(at: checksumDirectory, withIntermediateDirectories: true)
        var lines: [String] = []
        for path in files {
            let fileURL = try ModPackagePath.resolve(path, under: root)
            let digest = try SHA256Hasher.hexDigest(fileAt: fileURL)
            lines.append("\(digest)  \(path)")
        }
        let contents = lines.joined(separator: "\n") + "\n"
        try Data(contents.utf8).write(to: checksumDirectory.appendingPathComponent("SHA256SUMS"))
    }

    private func writeValidFramework(at root: URL, name: String, bundleIdentifier: String = "org.example.sample") throws {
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

    private func makeTemporaryDirectory() -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try! FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }
}
