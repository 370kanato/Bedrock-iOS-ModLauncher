import XCTest
import ZIPFoundation
@testable import BedrockModCore

final class IPAArchiveInspectorTests: XCTestCase {
    func testInspectsIPAInfoPlistAndArm64MainExecutable() throws {
        let ipa = makeIPA(executableName: "Minecraft", fileType: 2)
        defer { try? FileManager.default.removeItem(at: ipa.deletingLastPathComponent()) }

        let result = try IPAArchiveInspector.inspect(ipaAt: ipa)
        XCTAssertEqual(result.appBundlePath, "Payload/Minecraft.app")
        XCTAssertEqual(result.bundleIdentifier, "com.mojang.minecraftpe")
        XCTAssertEqual(result.executableName, "Minecraft")
        XCTAssertEqual(result.shortVersion, "1.0")
        XCTAssertEqual(result.buildVersion, "100")
        XCTAssertEqual(result.minimumOSVersion, "15.0")
        XCTAssertEqual(result.mainExecutable.architectures, ["arm64"])
        XCTAssertNil(result.codeSignature)
        XCTAssertNil(result.codeSignatureIdentifierMatchesBundleIdentifier)
        XCTAssertTrue(result.embeddedFrameworks.frameworks.isEmpty)
        XCTAssertFalse(result.embeddedFrameworks.appCodeResourcesPresent)
        XCTAssertEqual(result.signingPlan.orderedPaths, ["Payload/Minecraft.app"])
        XCTAssertNil(result.bootstrapLoadOrder)
        XCTAssertNotNil(result.bootstrapPatchReadiness)
        XCTAssertFalse(result.bootstrapPatchReadiness?.canInsertIntoAllSlices ?? true)
    }

    func testInspectsEmbeddedFrameworkPlacementAndResourceSeals() throws {
        let root = makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let app = root.appendingPathComponent("Payload/Minecraft.app", isDirectory: true)
        let framework = app.appendingPathComponent("Frameworks/Sample.framework", isDirectory: true)
        let appSignature = app.appendingPathComponent("_CodeSignature", isDirectory: true)
        let loadOrderDirectory = app.appendingPathComponent("BedrockIOSMods", isDirectory: true)
        let frameworkSignature = framework.appendingPathComponent("_CodeSignature", isDirectory: true)
        try FileManager.default.createDirectory(at: framework, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: appSignature, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: loadOrderDirectory, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: frameworkSignature, withIntermediateDirectories: true)

        let appInfo: [String: Any] = [
            "CFBundlePackageType": "APPL",
            "CFBundleIdentifier": "com.mojang.minecraftpe",
            "CFBundleExecutable": "Minecraft"
        ]
        let frameworkInfo: [String: Any] = [
            "CFBundlePackageType": "FMWK",
            "CFBundleIdentifier": "org.example.Sample",
            "CFBundleExecutable": "Sample"
        ]
        let resources: [String: Any] = ["files2": [:], "rules2": [:]]
        try PropertyListSerialization.data(fromPropertyList: appInfo, format: .xml, options: 0)
            .write(to: app.appendingPathComponent("Info.plist"))
        try PropertyListSerialization.data(fromPropertyList: frameworkInfo, format: .xml, options: 0)
            .write(to: framework.appendingPathComponent("Info.plist"))
        try PropertyListSerialization.data(fromPropertyList: resources, format: .xml, options: 0)
            .write(to: appSignature.appendingPathComponent("CodeResources"))
        try PropertyListSerialization.data(fromPropertyList: resources, format: .xml, options: 0)
            .write(to: frameworkSignature.appendingPathComponent("CodeResources"))
        try Data("org.example.Sample\\n".utf8).write(to: loadOrderDirectory.appendingPathComponent("load-order.txt"))
        try makeMachOExecutable(fileType: 2).write(to: app.appendingPathComponent("Minecraft"))
        try makeMachODylib(installName: "@rpath/Sample.framework/Sample")
            .write(to: framework.appendingPathComponent("Sample"))

        let ipa = root.appendingPathComponent("framework-test.ipa")
        try FileManager.default.zipItem(at: root.appendingPathComponent("Payload"), to: ipa, shouldKeepParent: true)
        let result = try IPAArchiveInspector.inspect(ipaAt: ipa)
        XCTAssertTrue(result.embeddedFrameworks.frameworksDirectoryPresent)
        XCTAssertTrue(result.embeddedFrameworks.appCodeResourcesPresent)
        XCTAssertTrue(result.embeddedFrameworks.appCodeResourcesIsValidPropertyList == true)
        XCTAssertEqual(result.embeddedFrameworks.frameworks.count, 1)
        XCTAssertEqual(result.embeddedFrameworks.frameworks.first?.bundleIdentifier, "org.example.Sample")
        XCTAssertEqual(result.embeddedFrameworks.frameworks.first?.installName, "@rpath/Sample.framework/Sample")
        XCTAssertEqual(result.embeddedFrameworks.frameworks.first?.isReferencedByMainExecutable, false)
        XCTAssertTrue(result.embeddedFrameworks.frameworks.first?.hasCodeResources == true)
        XCTAssertTrue(result.embeddedFrameworks.frameworks.first?.codeResourcesIsValidPropertyList == true)
        XCTAssertNil(result.embeddedFrameworks.frameworks.first?.inspectionError)
        XCTAssertEqual(result.signingPlan.steps.first?.kind, .framework)
        XCTAssertEqual(result.signingPlan.steps.last?.kind, .mainApp)
        XCTAssertEqual(result.bootstrapLoadOrder, ["org.example.Sample"])
    }

    func testAcceptsIPAWithMoreEntriesThanMODPackageLimit() throws {
        let root = makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let app = root.appendingPathComponent("Payload/Minecraft.app", isDirectory: true)
        let resources = app.appendingPathComponent("Resources", isDirectory: true)
        try FileManager.default.createDirectory(at: resources, withIntermediateDirectories: true)
        let plist: [String: Any] = [
            "CFBundlePackageType": "APPL",
            "CFBundleIdentifier": "com.mojang.minecraftpe",
            "CFBundleExecutable": "Minecraft"
        ]
        let plistData = try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
        try plistData.write(to: app.appendingPathComponent("Info.plist"))
        try makeMachOExecutable(fileType: 2).write(to: app.appendingPathComponent("Minecraft"))
        for index in 0..<2_050 {
            try Data([UInt8(index & 0xff)]).write(to: resources.appendingPathComponent("asset-\(index).bin"))
        }

        let ipa = root.appendingPathComponent("large-entry-count.ipa")
        try FileManager.default.zipItem(at: root.appendingPathComponent("Payload"), to: ipa, shouldKeepParent: true)
        let result = try IPAArchiveInspector.inspect(ipaAt: ipa)
        XCTAssertEqual(result.bundleIdentifier, "com.mojang.minecraftpe")
    }

    func testRejectsDylibAsMainExecutable() throws {
        let ipa = makeIPA(executableName: "Minecraft", fileType: 6)
        defer { try? FileManager.default.removeItem(at: ipa.deletingLastPathComponent()) }

        XCTAssertThrowsError(try IPAArchiveInspector.inspect(ipaAt: ipa)) { error in
            guard case IPAArchiveInspectionError.invalidMainExecutable = error else {
                return XCTFail("Unexpected error: \(error)")
            }
        }
    }

    func testRejectsUnsafeCFBundleExecutable() throws {
        let ipa = makeIPA(executableName: "../outside", fileType: 2)
        defer { try? FileManager.default.removeItem(at: ipa.deletingLastPathComponent()) }

        XCTAssertThrowsError(try IPAArchiveInspector.inspect(ipaAt: ipa)) { error in
            XCTAssertEqual(error as? IPAArchiveInspectionError, .invalidExecutableName)
        }
    }

    private func makeIPA(executableName: String, fileType: UInt32) -> URL {
        let root = makeTemporaryDirectory()
        let app = root.appendingPathComponent("Payload/Minecraft.app", isDirectory: true)
        try! FileManager.default.createDirectory(at: app, withIntermediateDirectories: true)
        let plist: [String: Any] = [
            "CFBundlePackageType": "APPL",
            "CFBundleIdentifier": "com.mojang.minecraftpe",
            "CFBundleExecutable": executableName,
            "CFBundleShortVersionString": "1.0",
            "CFBundleVersion": "100",
            "MinimumOSVersion": "15.0"
        ]
        let plistData = try! PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
        try! plistData.write(to: app.appendingPathComponent("Info.plist"))
        if executableName != "../outside" {
            try! makeMachOExecutable(fileType: fileType).write(to: app.appendingPathComponent(executableName))
        }

        let ipa = root.appendingPathComponent("test.ipa")
        try! FileManager.default.zipItem(at: root.appendingPathComponent("Payload"), to: ipa, shouldKeepParent: true)
        return ipa
    }

    private func makeMachOExecutable(fileType: UInt32) -> Data {
        var data = Data()
        appendLE32(0xfeedfacf, to: &data)
        appendLE32(0x0100000c, to: &data)
        appendLE32(0, to: &data)
        appendLE32(fileType, to: &data)
        appendLE32(0, to: &data)
        appendLE32(0, to: &data)
        appendLE32(0, to: &data)
        appendLE32(0, to: &data)
        return data
    }

    private func makeMachODylib(installName: String) -> Data {
        var name = Data(installName.utf8)
        name.append(0)
        let commandSize = (24 + name.count + 7) & ~7
        var commands = Data()
        appendLE32(0x0d, to: &commands)
        appendLE32(UInt32(commandSize), to: &commands)
        appendLE32(24, to: &commands)
        appendLE32(0, to: &commands)
        appendLE32(0, to: &commands)
        appendLE32(0, to: &commands)
        commands.append(name)
        while commands.count < commandSize { commands.append(0) }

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
        appendLE32(2, to: &data)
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
