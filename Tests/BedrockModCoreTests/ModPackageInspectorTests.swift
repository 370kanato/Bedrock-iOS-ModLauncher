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
        try Data("plist".utf8).write(to: framework.appendingPathComponent("Info.plist"))
        try Data([0xCA, 0xFE]).write(to: framework.appendingPathComponent("Example"))
        let json = """
        {"schemaVersion":1,"id":"org.example.sample","name":"Sample","version":"1.0.0","dependencies":[],"conflicts":[],"binary":{"kind":"framework","path":"Frameworks/Example.framework","entrySymbol":"BIModGetRegistration"}}
        """
        try Data(json.utf8).write(to: root.appendingPathComponent("mod.json"))

        let result = try ModPackageInspector.inspect(extractedPackageAt: root)
        XCTAssertEqual(result.manifest.id, "org.example.sample")
        XCTAssertEqual(result.frameworkURL.lastPathComponent, "Example.framework")
    }

    func testInspectorRejectsFrameworkPathTraversal() throws {
        let root = makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let json = """
        {"schemaVersion":1,"id":"org.example.sample","name":"Sample","version":"1.0.0","dependencies":[],"conflicts":[],"binary":{"kind":"framework","path":"Frameworks/../../outside.framework","entrySymbol":"BIModGetRegistration"}}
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
        {"schemaVersion":1,"id":"org.example.sample","name":"Sample","version":"1.0.0","dependencies":[],"conflicts":[],"binary":{"kind":"framework","path":"Frameworks/Linked.framework","entrySymbol":"BIModGetRegistration"}}
        """
        try Data(json.utf8).write(to: root.appendingPathComponent("mod.json"))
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

    private func makeTemporaryDirectory() -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try! FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }
}
