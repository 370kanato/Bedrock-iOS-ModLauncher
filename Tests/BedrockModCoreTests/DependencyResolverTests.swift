import XCTest
@testable import BedrockModCore

final class DependencyResolverTests: XCTestCase {
    func testDependenciesAreOrderedBeforeRoot() throws {
        let core = ModManifest(id: "org.example.core", name: "Core", version: "1.2.0")
        let addon = ModManifest(
            id: "org.example.addon", name: "Addon", version: "2.0.0",
            dependencies: [ModDependency(id: core.id, version: ">=1.0.0,<2.0.0")]
        )
        let result = try ModDependencyResolver.resolve(
            enabledModIDs: [addon.id], manifests: [core.id: core, addon.id: addon]
        )
        XCTAssertEqual(result.map(\.id), [core.id, addon.id])
    }

    func testMissingRequiredDependencyFails() {
        let mod = ModManifest(
            id: "org.example.mod", name: "Mod", version: "1.0.0",
            dependencies: [ModDependency(id: "org.example.missing", version: "1.0.0")]
        )
        XCTAssertThrowsError(try ModDependencyResolver.resolve(
            enabledModIDs: [mod.id], manifests: [mod.id: mod]
        ))
    }

    func testOptionalMissingDependencyIsSkipped() throws {
        let mod = ModManifest(
            id: "org.example.mod", name: "Mod", version: "1.0.0",
            dependencies: [ModDependency(id: "org.example.optional", version: "1.0.0", optional: true)]
        )
        let result = try ModDependencyResolver.resolve(enabledModIDs: [mod.id], manifests: [mod.id: mod])
        XCTAssertEqual(result.map(\.id), [mod.id])
    }

    func testCycleIsRejected() {
        let a = ModManifest(id: "org.example.a", name: "A", version: "1.0.0", dependencies: [ModDependency(id: "org.example.b", version: "1.0.0")])
        let b = ModManifest(id: "org.example.b", name: "B", version: "1.0.0", dependencies: [ModDependency(id: "org.example.a", version: "1.0.0")])
        XCTAssertThrowsError(try ModDependencyResolver.resolve(enabledModIDs: [a.id], manifests: [a.id: a, b.id: b]))
    }

    func testCaretRequirementRespectsZeroMajorSemverRules() throws {
        let core = ModManifest(id: "org.example.core", name: "Core", version: "0.2.9")
        let mod = ModManifest(id: "org.example.mod", name: "Mod", version: "1.0.0", dependencies: [ModDependency(id: core.id, version: "^0.2.3")])
        XCTAssertNoThrow(try ModDependencyResolver.resolve(enabledModIDs: [mod.id], manifests: [core.id: core, mod.id: mod]))
    }

    func testCaretRequirementRejectsNextZeroMinor() {
        let core = ModManifest(id: "org.example.core", name: "Core", version: "0.3.0")
        let mod = ModManifest(id: "org.example.mod", name: "Mod", version: "1.0.0", dependencies: [ModDependency(id: core.id, version: "^0.2.3")])
        XCTAssertThrowsError(try ModDependencyResolver.resolve(enabledModIDs: [mod.id], manifests: [core.id: core, mod.id: mod]))
    }

    func testIncompatibleDependencyVersionFails() {
        let core = ModManifest(id: "org.example.core", name: "Core", version: "2.0.0")
        let mod = ModManifest(id: "org.example.mod", name: "Mod", version: "1.0.0", dependencies: [ModDependency(id: core.id, version: "<2.0.0")])
        XCTAssertThrowsError(try ModDependencyResolver.resolve(enabledModIDs: [mod.id], manifests: [core.id: core, mod.id: mod]))
    }

    func testDependencyResolverUsesSemVerPrereleaseOrdering() throws {
        let core = ModManifest(id: "org.example.core", name: "Core", version: "1.2.0-rc.2")
        let mod = ModManifest(
            id: "org.example.mod", name: "Mod", version: "1.0.0",
            dependencies: [ModDependency(id: core.id, version: ">=1.2.0-rc.1,<1.2.0")]
        )
        XCTAssertNoThrow(try ModDependencyResolver.resolve(
            enabledModIDs: [mod.id], manifests: [core.id: core, mod.id: mod]
        ))
    }

    func testDependencyResolverRejectsMalformedSemVer() {
        let mod = ModManifest(id: "org.example.mod", name: "Mod", version: "01.2.3")
        XCTAssertThrowsError(try ModDependencyResolver.resolve(
            enabledModIDs: [mod.id], manifests: [mod.id: mod]
        ))
    }

    func testMissingEnabledModFails() {
        XCTAssertThrowsError(try ModDependencyResolver.resolve(enabledModIDs: ["org.example.absent"], manifests: [:]))
    }

    func testManifestIDMustMatchCatalogKey() {
        let mod = ModManifest(id: "org.example.actual", name: "Mod", version: "1.0.0")
        XCTAssertThrowsError(try ModDependencyResolver.resolve(enabledModIDs: [mod.id], manifests: ["org.example.other": mod]))
    }

    func testManifestValidatorDecodesSampleMetadata() throws {
        let json = """
        {"schemaVersion":1,"id":"org.example.sample","name":"Sample","version":"1.0.0","dependencies":[],"conflicts":[]}
        """.data(using: .utf8)!
        let manifest = try ModManifestValidator.decode(json)
        XCTAssertEqual(manifest.id, "org.example.sample")
    }

    func testManifestValidatorRejectsDuplicateDependencies() {
        let manifest = ModManifest(
            id: "org.example.mod", name: "Mod", version: "1.0.0",
            dependencies: [
                ModDependency(id: "org.example.core", version: "1.0.0"),
                ModDependency(id: "org.example.core", version: "1.0.0")
            ]
        )
        XCTAssertThrowsError(try ModManifestValidator.validate(manifest))
    }

    func testConflictIsRejected() {
        let a = ModManifest(id: "org.example.a", name: "A", version: "1.0.0", conflicts: ["org.example.b"])
        let b = ModManifest(id: "org.example.b", name: "B", version: "1.0.0")
        XCTAssertThrowsError(try ModDependencyResolver.resolve(enabledModIDs: [a.id, b.id], manifests: [a.id: a, b.id: b]))
    }
}
