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


    func testIncompatibleOptionalDependencyIsSkipped() throws {
        let core = ModManifest(id: "org.example.core", name: "Core", version: "2.0.0")
        let mod = ModManifest(
            id: "org.example.mod", name: "Mod", version: "1.0.0",
            dependencies: [ModDependency(id: core.id, version: "<2.0.0", optional: true)]
        )
        let result = try ModDependencyResolver.resolve(
            enabledModIDs: [mod.id], manifests: [mod.id: mod, core.id: core]
        )
        XCTAssertEqual(result.map(\\.id), [mod.id])
    }

    func testOptionalDependencyPresentIsIncludedInDependencyOrder() throws {
        let core = ModManifest(id: "org.example.core", name: "Core", version: "1.2.0")
        let mod = ModManifest(
            id: "org.example.mod", name: "Mod", version: "1.0.0",
            dependencies: [ModDependency(id: core.id, version: "^1.0.0", optional: true)]
        )
        let result = try ModDependencyResolver.resolve(
            enabledModIDs: [mod.id], manifests: [mod.id: mod, core.id: core]
        )
        XCTAssertEqual(result.map(\.id), [core.id, mod.id])
    }

    func testMalformedUnselectedCatalogManifestIsRejected() {
        let enabled = ModManifest(id: "org.example.enabled", name: "Enabled", version: "1.0.0")
        let malformed = ModManifest(
            id: "org.example.unselected", name: "Unselected", version: "01.0.0"
        )
        XCTAssertThrowsError(try ModDependencyResolver.resolve(
            enabledModIDs: [enabled.id],
            manifests: [enabled.id: enabled, malformed.id: malformed]
        ))
    }

    func testMalformedRequirementInUnselectedCatalogEntryIsRejected() {
        let enabled = ModManifest(id: "org.example.enabled", name: "Enabled", version: "1.0.0")
        let malformed = ModManifest(
            id: "org.example.unselected", name: "Unselected", version: "1.0.0",
            dependencies: [ModDependency(id: "org.example.core", version: "bad-range")]
        )
        XCTAssertThrowsError(try ModDependencyResolver.resolve(
            enabledModIDs: [enabled.id],
            manifests: [enabled.id: enabled, malformed.id: malformed]
        ))
    }

    func testResolverOutputIsDeterministicAcrossRootInputOrder() throws {
        let core = ModManifest(id: "org.example.core", name: "Core", version: "1.0.0")
        let alpha = ModManifest(id: "org.example.alpha", name: "Alpha", version: "1.0.0")
        let beta = ModManifest(id: "org.example.beta", name: "Beta", version: "1.0.0")
        let catalog = [core.id: core, alpha.id: alpha, beta.id: beta]
        let first = try ModDependencyResolver.resolve(
            enabledModIDs: [beta.id, alpha.id], manifests: catalog
        )
        let second = try ModDependencyResolver.resolve(
            enabledModIDs: [alpha.id, beta.id], manifests: catalog
        )
        XCTAssertEqual(first.map(\.id), second.map(\.id))
    }

    func testConflictIsRejected() {
        let a = ModManifest(id: "org.example.a", name: "A", version: "1.0.0", conflicts: ["org.example.b"])
        let b = ModManifest(id: "org.example.b", name: "B", version: "1.0.0")
        XCTAssertThrowsError(try ModDependencyResolver.resolve(enabledModIDs: [a.id, b.id], manifests: [a.id: a, b.id: b]))
    }
}
