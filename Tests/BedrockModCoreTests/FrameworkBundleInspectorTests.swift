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
                return XCTFail("Unexpected error: \\(error)")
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
        var commands = Data()
        commands.append(dylibCommand(cmd: 0x0d, name: installName))
        for dependency in dependencies { commands.append(dylibCommand(cmd: 0x0c, name: dependency)) }
        var data = Data()
        appendLE32(0xfeedfacf, to: &data)
        appendLE32(0x0100000c, to: &data)
        appendLE32(0, to: &data)
        appendLE32(6, to: &data)
        appendLE32(UInt32(1 + dependencies.count), to: &data)
        appendLE32(UInt32(commands.count), to: &data)
        appendLE32(0, to: &data)
        appendLE32(0, to: &data)
        data.append(commands)
        return data
    }

    private func dylibCommand(cmd: UInt32, name: String) -> Data {
        var string = Data(name.utf8)
        string.append(0)
        let size = (24 + string.count + 7) & ~7
        var data = Data()
        appendLE32(cmd, to: &data)
        appendLE32(UInt32(size), to: &data)
        appendLE32(24, to: &data)
        appendLE32(0, to: &data)
        appendLE32(0, to: &data)
        appendLE32(0, to: &data)
        data.append(string)
        while data.count < size { data.append(0) }
        return data
    }

    private func appendLE32(_ value: UInt32, to data: inout Data) {
        data.append(UInt8(value & 0xff))
        data.append(UInt8((value >> 8) & 0xff))
        data.append(UInt8((value >> 16) & 0xff))
        data.append(UInt8((value >> 24) & 0xff))
    }
}
