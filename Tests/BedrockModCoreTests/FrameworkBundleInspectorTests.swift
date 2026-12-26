import XCTest
@testable import BedrockModCore

final class FrameworkBundleInspectorTests: XCTestCase {
    func testInspectsConventionalArm64Framework() throws {
        let root = makeFramework()
        defer { try? FileManager.default.removeItem(at: root.deletingLastPathComponent()) }
        let result = try FrameworkBundleInspector.inspect(frameworkAt: root)
        XCTAssertEqual(result.bundleIdentifier, "org.example.Sample")
        XCTAssertEqual(result.executableName, "Sample")
        XCTAssertEqual(result.machO.architectures, ["arm64"])
    }

    func testRejectsUnexpectedInstallName() throws {
        let root = makeFramework(installName: "@rpath/Other.framework/Other")
        defer { try? FileManager.default.removeItem(at: root.deletingLastPathComponent()) }
        XCTAssertThrowsError(try FrameworkBundleInspector.inspect(frameworkAt: root)) { error in
            guard case FrameworkBundleInspectionError.invalidInstallName = error else {
                return XCTFail("Unexpected error: \(error)")
            }
        }
    }

    func testRejectsUnsafeAbsoluteDependency() throws {
        let root = makeFramework(dependencies: ["/private/var/mobile/evil.dylib"])
        defer { try? FileManager.default.removeItem(at: root.deletingLastPathComponent()) }
        XCTAssertThrowsError(try FrameworkBundleInspector.inspect(frameworkAt: root)) { error in
            XCTAssertEqual(error as? FrameworkBundleInspectionError, .unsafeDependency("/private/var/mobile/evil.dylib"))
        }
    }

    func testRejectsParentTraversalExecutableName() throws {
        let root = makeFramework(executableName: "..")
        defer { try? FileManager.default.removeItem(at: root.deletingLastPathComponent()) }
        XCTAssertThrowsError(try FrameworkBundleInspector.inspect(frameworkAt: root)) { error in
            XCTAssertEqual(error as? FrameworkBundleInspectionError, .invalidExecutableName)
        }
    }

    func testRejectsNestedSymbolicLink() throws {
        let root = makeFramework()
        defer { try? FileManager.default.removeItem(at: root.deletingLastPathComponent()) }
        let nested = root.appendingPathComponent("Resources", isDirectory: true)
        try FileManager.default.createDirectory(at: nested, withIntermediateDirectories: true)
        let outside = root.deletingLastPathComponent().appendingPathComponent("outside.txt")
        try Data("outside".utf8).write(to: outside)
        try FileManager.default.createSymbolicLink(at: nested.appendingPathComponent("escape"), withDestinationURL: outside)
        XCTAssertThrowsError(try FrameworkBundleInspector.inspect(frameworkAt: root)) { error in
            guard case FrameworkBundleInspectionError.symbolicLinkNotAllowed = error else {
                return XCTFail("Unexpected error: \(error)")
            }
        }
    }

    func testRejectsNonFrameworkPlist() throws {
        let root = makeFramework(packageType: "BNDL")
        defer { try? FileManager.default.removeItem(at: root.deletingLastPathComponent()) }
        XCTAssertThrowsError(try FrameworkBundleInspector.inspect(frameworkAt: root)) { error in
            XCTAssertEqual(error as? FrameworkBundleInspectionError, .notFrameworkBundle)
        }
    }

    func testRejectsOversizedInfoPlistBeforeParsing() throws {
        let root = makeFramework()
        defer { try? FileManager.default.removeItem(at: root.deletingLastPathComponent()) }
        let infoURL = root.appendingPathComponent("Info.plist")
        let handle = try FileHandle(forWritingTo: infoURL)
        try handle.truncate(atOffset: FrameworkBundleInspector.maximumInfoPlistBytes + 1)
        try handle.close()
        XCTAssertThrowsError(try FrameworkBundleInspector.inspect(frameworkAt: root)) { error in
            XCTAssertEqual(error as? FrameworkBundleInspectionError, .infoPlistTooLarge)
        }
    }

    func testRejectsOversizedExecutableBeforeMapping() throws {
        let root = makeFramework()
        defer { try? FileManager.default.removeItem(at: root.deletingLastPathComponent()) }
        let executableURL = root.appendingPathComponent("Sample")
        let handle = try FileHandle(forWritingTo: executableURL)
        try handle.truncate(atOffset: FrameworkBundleInspector.maximumExecutableBytes + 1)
        try handle.close()
        XCTAssertThrowsError(try FrameworkBundleInspector.inspect(frameworkAt: root)) { error in
            XCTAssertEqual(error as? FrameworkBundleInspectionError, .executableTooLarge)
        }
    }

    private func makeFramework(
        installName: String = "@rpath/Sample.framework/Sample",
        dependencies: [String] = [],
        packageType: String = "FMWK",
        executableName: String = "Sample"
    ) -> URL {
        let parent = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let root = parent.appendingPathComponent("Sample.framework", isDirectory: true)
        try! FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let plist: [String: Any] = [
            "CFBundlePackageType": packageType,
            "CFBundleIdentifier": "org.example.Sample",
            "CFBundleExecutable": executableName
        ]
        let plistData = try! PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
        try! plistData.write(to: root.appendingPathComponent("Info.plist"))
        if executableName != ".." && executableName != "." {
            try! makeMachO(installName: installName, dependencies: dependencies).write(to: root.appendingPathComponent(executableName))
        }
        return root
    }

    private func makeMachO(installName: String, dependencies: [String]) -> Data {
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
        for dependency in dependencies {
            var dep = Data(dependency.utf8)
            dep.append(0)
            let size = (24 + dep.count + 7) & ~7
            appendLE32(0x0c, to: &commands)
            appendLE32(UInt32(size), to: &commands)
            appendLE32(24, to: &commands)
            appendLE32(0, to: &commands)
            appendLE32(0, to: &commands)
            appendLE32(0, to: &commands)
            commands.append(dep)
            while dep.count + 24 < size { commands.append(0); dep.append(0) }
        }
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
        appendLE32(UInt32(1 + dependencies.count + 1), to: &data)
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
}
