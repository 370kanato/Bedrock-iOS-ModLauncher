import Foundation
import XCTest
@testable import BedrockModCore
#if canImport(CryptoKit)
import CryptoKit
#endif

final class BeModArtifactDownloaderTests: XCTestCase {
    #if canImport(CryptoKit)
    func testRejectsStagingDirectoryWhoseParentIsSymlink() async throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("BeModDownloaderTests-\(UUID().uuidString)", isDirectory: true)
        let realParent = root.appendingPathComponent("real-parent", isDirectory: true)
        let linkedParent = root.appendingPathComponent("linked-parent", isDirectory: true)
        try FileManager.default.createDirectory(at: realParent, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: linkedParent, withDestinationURL: realParent)
        defer { try? FileManager.default.removeItem(at: root) }

        let artifact = BeModReleaseManifest.Artifact(
            url: URL(string: "https://example.org/mod.bemod")!,
            size: 1,
            sha256: String(repeating: "a", count: 64),
            format: "bemod"
        )
        let downloader = BeModArtifactDownloader()
        do {
            _ = try await downloader.download(
                artifact: artifact,
                to: linkedParent.appendingPathComponent("staging", isDirectory: true)
            )
            XCTFail("Expected a symlinked staging parent to be rejected")
        } catch {
            XCTAssertEqual(error as? BeModArtifactDownloadError, .invalidStagingDirectory)
        }
        XCTAssertFalse(FileManager.default.fileExists(
            atPath: realParent.appendingPathComponent("staging").path
        ))
    }

    func testRejectsStagingDirectoryThatIsSymlink() async throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("BeModDownloaderTests-\(UUID().uuidString)", isDirectory: true)
        let realDirectory = root.appendingPathComponent("real-staging", isDirectory: true)
        let linkedDirectory = root.appendingPathComponent("linked-staging", isDirectory: true)
        try FileManager.default.createDirectory(at: realDirectory, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: linkedDirectory, withDestinationURL: realDirectory)
        defer { try? FileManager.default.removeItem(at: root) }

        let artifact = BeModReleaseManifest.Artifact(
            url: URL(string: "https://example.org/mod.bemod")!,
            size: 1,
            sha256: String(repeating: "a", count: 64),
            format: "bemod"
        )
        let downloader = BeModArtifactDownloader()
        do {
            _ = try await downloader.download(artifact: artifact, to: linkedDirectory)
            XCTFail("Expected a symlinked staging directory to be rejected")
        } catch {
            XCTAssertEqual(error as? BeModArtifactDownloadError, .invalidStagingDirectory)
        }
    }
    #endif

    #if canImport(CryptoKit)
    func testRejectsCredentialBearingArtifactURLBeforeNetworkAccess() async throws {
        let artifact = BeModReleaseManifest.Artifact(
            url: URL(string: "https://user:password@example.org/mod.bemod")!,
            size: 1,
            sha256: String(repeating: "a", count: 64),
            format: "bemod"
        )
        let downloader = BeModArtifactDownloader()
        do {
            _ = try await downloader.download(
                artifact: artifact,
                to: FileManager.default.temporaryDirectory
                    .appendingPathComponent("BeModDownloaderTests-\(UUID().uuidString)", isDirectory: true)
            )
            XCTFail("Expected credential-bearing artifact URL to be rejected")
        } catch {
            XCTAssertEqual(error as? BeModArtifactDownloadError, .invalidArtifactURL)
        }
    }
    #endif

}
