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
        try makeFramework(at: coreURL, name: "Core", bundleIdentifier: "org.example.core")
        try makeFramework(at: addonURL, name: "Addon", bundleIdentifier: "org.example.addon")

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
        XCTAssertEqual(plan.bootstrapLoadOrderText, "org.example.core\norg.example.addon\n")
    }


    func testRequestedPermissionsAreDeniedUntilGrantedForRuntimePlan() throws {
        let root = makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let frameworks = root.appendingPathComponent("Frameworks", isDirectory: true)
        try FileManager.default.createDirectory(at: frameworks, withIntermediateDirectories: true)
        let framework = frameworks.appendingPathComponent("NetworkMod.framework", isDirectory: true)
        try makeFramework(at: framework, name: "NetworkMod", bundleIdentifier: "org.example.network")
        let manifest = ModManifest(
            id: "org.example.network",
            name: "Network Mod",
            version: "1.0.0",
            requestedPermissions: [ModPermissionID.outboundNetwork]
        )
        let config = ModActivationConfiguration(enabledModIDs: [manifest.id])
        XCTAssertThrowsError(try ModRuntimeLoadPlanBuilder.build(
            configuration: config,
            installedManifests: [manifest.id: manifest],
            embeddedFrameworkURLs: [manifest.id: framework],
            appFrameworksDirectory: frameworks
        )) { error in
            XCTAssertEqual(
                error as? ModRuntimeLoadPlanError,
                .permissionDenied(modID: manifest.id, permissions: [ModPermissionID.outboundNetwork])
            )
        }

        let permissionStore = ModPermissionStore(fileURL: root.appendingPathComponent("permissions.json"))
        try permissionStore.grant(ModPermissionID.outboundNetwork, to: manifest.id)
        let plan = try ModRuntimeLoadPlanBuilder.build(
            configuration: config,
            installedManifests: [manifest.id: manifest],
            embeddedFrameworkURLs: [manifest.id: framework],
            appFrameworksDirectory: frameworks,
            permissionStore: permissionStore
        )
        XCTAssertEqual(plan.dependencyFirstModIDs, [manifest.id])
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

    private func makeFramework(at root: URL, name: String, bundleIdentifier: String) throws {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let plist: [String: Any] = [
            "CFBundlePackageType": "FMWK",
            "CFBundleIdentifier": bundleIdentifier,
            "CFBundleExecutable": name
        ]
        let plistData = try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
        try plistData.write(to: root.appendingPathComponent("Info.plist"))
        try makeMachO(installName: "@rpath/\(name).framework/\(name)")
            .write(to: root.appendingPathComponent(name))
    }

    private func makeMachO(installName: String) -> Data {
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
