import XCTest
@testable import BedrockModCore

final class IPASigningPlanBuilderTests: XCTestCase {
    func testSignsDeepFrameworksThenExtensionsThenMainApp() throws {
        let plan = try IPASigningPlanBuilder.build(
            appBundlePath: "Payload/Game.app",
            frameworkPaths: [
                "Payload/Game.app/Frameworks/A.framework",
                "Payload/Game.app/PlugIns/Widget.appex/Frameworks/B.framework"
            ],
            dynamicLibraryPaths: ["Payload/Game.app/Frameworks/libhook.dylib"],
            appExtensionPaths: ["Payload/Game.app/PlugIns/Widget.appex"]
        )
        XCTAssertEqual(plan.orderedPaths, [
            "Payload/Game.app/PlugIns/Widget.appex/Frameworks/B.framework",
            "Payload/Game.app/Frameworks/A.framework",
            "Payload/Game.app/Frameworks/libhook.dylib",
            "Payload/Game.app/PlugIns/Widget.appex",
            "Payload/Game.app"
        ])
        XCTAssertEqual(plan.steps.last?.kind, .mainApp)
    }

    func testRejectsPathTraversal() {
        XCTAssertThrowsError(try IPASigningPlanBuilder.build(
            appBundlePath: "Payload/Game.app",
            frameworkPaths: ["Payload/Game.app/Frameworks/../Bad.framework"],
            dynamicLibraryPaths: [],
            appExtensionPaths: []
        ))
    }

    func testRejectsDuplicateSigningPath() {
        XCTAssertThrowsError(try IPASigningPlanBuilder.build(
            appBundlePath: "Payload/Game.app",
            frameworkPaths: ["Payload/Game.app/Frameworks/A.framework"],
            dynamicLibraryPaths: ["Payload/Game.app/Frameworks/A.framework"],
            appExtensionPaths: []
        ))
    }
}
