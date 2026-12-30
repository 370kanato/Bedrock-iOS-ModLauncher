import Foundation
import CryptoKit
import XCTest
@testable import BedrockModCore

private final class FakeDataPackageAdapter: BeModDataPackageResourceAdapter, @unchecked Sendable {
    let evidence: BeModGameAdapterEvidence
    var active = true
    var applied = false
    var rolledBack = false

    init(fingerprint: BeModGameBuildFingerprint) {
        evidence = BeModGameAdapterEvidence(
            adapterVersion: "1.0.0",
            fingerprint: fingerprint,
            textSegmentSHA256: String(repeating: "1", count: 64),
            symbolEvidenceSHA256: String(repeating: "2", count: 64),
            layoutEvidenceSHA256: String(repeating: "3", count: 64),
            threadContractID: "test.thread.contract",
            lifetimeContractID: "test.lifetime.contract",
            reversibleTransactionTestID: "test.rollback.positive",
            positiveCompatibilityTestID: "test.compatible.positive",
            negativeCompatibilityTestID: "test.compatible.negative"
        )
    }
    func stage(package: InstalledBeModDataPackage) throws -> String { "stage-token-1" }
    func apply(stagingToken: String, package: InstalledBeModDataPackage) throws { applied = true }
    func isActive(package: InstalledBeModDataPackage) throws -> Bool { active }
    func rollback(stagingToken: String) throws { rolledBack = true }
}

final class BeModDataPackageApplicationCoordinatorTests: XCTestCase {
    private func fingerprint(hash: String = String(repeating: "a", count: 64)) -> BeModGameBuildFingerprint {
        BeModGameBuildFingerprint(
            bundleIdentifier: "com.mojang.minecraftpe",
            shortVersion: "1.26.71",
            buildVersion: "1267100",
            minimumOSVersion: "15.0",
            architectures: ["arm64"],
            arm64BuildUUIDs: ["01234567-89AB-CDEF-0123-456789ABCDEF"],
            executableSHA256: hash
        )
    }

    private func makeInstalledPackage(in root: URL) throws -> InstalledBeModDataPackage {
        let package = root.appendingPathComponent("language", isDirectory: true)
        let resource = package.appendingPathComponent("Resources/texts/en_US.lang")
        try FileManager.default.createDirectory(at: resource.deletingLastPathComponent(), withIntermediateDirectories: true)
        let payload = Data("example.key=hello".utf8)
        try payload.write(to: resource)
        let digest = SHA256.hash(data: payload).map { String(format: "%02x", $0) }.joined()
        let manifest = """
        {
          "schemaVersion": 1,
          "id": "org.example.language",
          "name": "Example Language",
          "version": "1.0.0",
          "target": {"platform":"ios","game":"minecraft-bedrock","minecraftVersions":["1.26.71"]},
          "content": {"root":"Resources","kind":"localization"},
          "files": [{"path":"Resources/texts/en_US.lang","sha256":"\(digest)","size":\(payload.count)}]
        }
        """
        try Data(manifest.utf8).write(to: package.appendingPathComponent("bedatapack.json"))
        let inspection = try BeModDataPackageInspector.inspect(extractedPackageAt: package)
        return InstalledBeModDataPackage(
            manifest: inspection.manifest,
            packageURL: package,
            resourceURL: inspection.resourceURL
        )
    }

    func testMatchingBuildStagesAppliesAndRecordsActiveReceipt() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("BeModDataApply-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: root) }
        let package = try makeInstalledPackage(in: root)
        let target = fingerprint()
        let adapter = FakeDataPackageAdapter(fingerprint: target)
        let receiptStore = BeModDataPackageApplicationReceiptStore(fileURL: root.appendingPathComponent("receipts.json"))
        let coordinator = BeModDataPackageApplicationCoordinator(receiptStore: receiptStore)

        let receipt = try coordinator.apply(package: package, candidateFingerprint: target, adapter: adapter)
        XCTAssertEqual(receipt.status, .active)
        XCTAssertTrue(adapter.applied)
        XCTAssertFalse(adapter.rolledBack)
        XCTAssertEqual(try receiptStore.receipt(packageID: "org.example.language", version: "1.0.0")?.status, .active)
    }

    func testUnknownBuildFailsClosedBeforeAdapterIsCalled() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("BeModDataApply-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: root) }
        let package = try makeInstalledPackage(in: root)
        let supported = fingerprint()
        let candidate = fingerprint(hash: String(repeating: "b", count: 64))
        let adapter = FakeDataPackageAdapter(fingerprint: supported)
        let store = BeModDataPackageApplicationReceiptStore(fileURL: root.appendingPathComponent("receipts.json"))
        let coordinator = BeModDataPackageApplicationCoordinator(receiptStore: store)

        XCTAssertThrowsError(try coordinator.apply(package: package, candidateFingerprint: candidate, adapter: adapter))
        XCTAssertFalse(adapter.applied)
        XCTAssertEqual(try store.receipt(packageID: "org.example.language", version: "1.0.0")?.failureCode, "game.build.incompatible")
    }

    func testFailedActivationRollsBackStagedResources() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("BeModDataApply-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: root) }
        let package = try makeInstalledPackage(in: root)
        let target = fingerprint()
        let adapter = FakeDataPackageAdapter(fingerprint: target)
        adapter.active = false
        let store = BeModDataPackageApplicationReceiptStore(fileURL: root.appendingPathComponent("receipts.json"))
        let coordinator = BeModDataPackageApplicationCoordinator(receiptStore: store)

        XCTAssertThrowsError(try coordinator.apply(package: package, candidateFingerprint: target, adapter: adapter))
        XCTAssertTrue(adapter.applied)
        XCTAssertTrue(adapter.rolledBack)
        XCTAssertEqual(try store.receipt(packageID: "org.example.language", version: "1.0.0")?.status, .failed)
    }
}
