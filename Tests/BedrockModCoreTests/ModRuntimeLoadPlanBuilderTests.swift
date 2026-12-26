import Foundation
import XCTest
@testable import BedrockModCore

final class ModRuntimeLoadPlanBuilderTests: XCTestCase {
    func testBuildsDependencyFirstPlanUsingEmbeddedFrameworksOnly() throws {
        let root = makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let frameworks = root.appendingPathComponent("Frameworks", isDirectory: true)
        try FileManager.default.createDirectory(at: frameworks, withIntermediateDirectories: true)
        let coreURL = frameworks.appendingPathComponent("Core.framework", isDirectory: true)
        let addonURL = frameworks.appendingPathComponent("Addon.framework", isDirectory: true)
        try FileManager.default.createDirectory(at: coreURL, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: addonURL, withIntermediateDirectories: true)

        let core = ModManifest(id: "org.example.core", name: "Core", version: "1.0.0")
        let addon = ModManifest(
            id: "org.example.addon", name: "Addon", version: "1.0.0",
            dependencies: [ModDependency(id: core.id, version: ">=1.0.0")]
        )
        let config = ModActivationConfiguration(enabledModIDs: [addon.id])
        let plan = try ModRuntimeLoadPlanBuilder.build(
            configuration: config,
            installedManifests: [core.id: core, addon.id: addon],
            embeddedFrameworkURLs: [core.id: coreURL, addon.id: addonURL],
            appFrameworksDirectory: frameworks
        )
        XCTAssertEqual(plan.selectedRootModIDs, [addon.id])
        XCTAssertEqual(plan.dependencyFirstModIDs, [core.id, addon.id])
        XCTAssertEqual(plan.entries.map(\.frameworkURL), [coreURL, addonURL])
        XCTAssertEqual(plan.bootstrapLoadOrderText, "org.example.core\\norg.example.addon\\n")
    }

    func testRejectsFrameworkOutsideAppBundle() throws {
        let root = makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let frameworks = root.appendingPathComponent("Frameworks", isDirectory: true)
        let outside = root.appendingPathComponent("Documents/Mod.framework", isDirectory: true)
        try FileManager.default.createDirectory(at: frameworks, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: outside, withIntermediateDirectories: true)
        let mod = ModManifest(id: "org.example.mod", name: "Mod", version: "1.0.0")
        XCTAssertThrowsError(try ModRuntimeLoadPlanBuilder.build(
            configuration: ModActivationConfiguration(enabledModIDs: [mod.id]),
            installedManifests: [mod.id: mod],
            embeddedFrameworkURLs: [mod.id: outside],
            appFrameworksDirectory: frameworks
        ))
    }

    func testMissingEmbeddedFrameworkStopsBeforeLoading() throws {
        let root = makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let frameworks = root.appendingPathComponent("Frameworks", isDirectory: true)
        try FileManager.default.createDirectory(at: frameworks, withIntermediateDirectories: true)
        let mod = ModManifest(id: "org.example.mod", name: "Mod", version: "1.0.0")
        XCTAssertThrowsError(try ModRuntimeLoadPlanBuilder.build(
            configuration: ModActivationConfiguration(enabledModIDs: [mod.id]),
            installedManifests: [mod.id: mod],
            embeddedFrameworkURLs: [:],
            appFrameworksDirectory: frameworks
        ))
    }

    private func makeTemporaryDirectory() -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try! FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }
}
