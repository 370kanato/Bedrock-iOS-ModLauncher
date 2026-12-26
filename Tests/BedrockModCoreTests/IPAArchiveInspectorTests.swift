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
