import Foundation
import BedrockModCore
#if canImport(Darwin)
import Darwin
#else
import Glibc
#endif

private enum BeModPackageCLIError: Error, CustomStringConvertible {
    case usage
    case unsupportedCommand(String)

    var description: String {
        switch self {
        case .usage:
            return "Usage: bemod-package inspect <archive.bemod|archive.bedatapack|archive.zip>"
        case .unsupportedCommand(let command):
            return "Unsupported command: \(command)"
        }
    }
}

private func run() throws {
    let arguments = Array(CommandLine.arguments.dropFirst())
    guard arguments.count == 2 else { throw BeModPackageCLIError.usage }
    let command = arguments[0]
    guard command == "inspect" || command == "validate" else {
        throw BeModPackageCLIError.unsupportedCommand(command)
    }

    let archiveURL = URL(fileURLWithPath: arguments[1]).standardizedFileURL
    guard FileManager.default.fileExists(atPath: archiveURL.path) else {
        throw CocoaError(.fileNoSuchFile)
    }

    let temporaryRoot = FileManager.default.temporaryDirectory
        .appendingPathComponent("BeModPackageCLI-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(
        at: temporaryRoot,
        withIntermediateDirectories: false,
        attributes: [.posixPermissions: 0o700]
    )
    defer { try? FileManager.default.removeItem(at: temporaryRoot) }

    let report: [String: Any]
    if archiveURL.pathExtension.lowercased() == "bedatapack" {
        let extractionURL = temporaryRoot.appendingPathComponent("DataPackage", isDirectory: true)
        let inspected = try BeModDataPackageArchiveInspector.inspect(
            archiveAt: archiveURL,
            extractingTo: extractionURL
        )
        report = [
            "valid": true,
            "format": "bedatapack",
            "schemaVersion": inspected.manifest.schemaVersion,
            "id": inspected.manifest.id,
            "name": inspected.manifest.name,
            "version": inspected.manifest.version,
            "contentKind": inspected.manifest.content.kind,
            "fileCount": inspected.manifest.files.count,
            "sha256Verified": true,
            "appliedToMinecraft": false
        ]
    } else {
        let store = InstallableModPackageStore(
            rootURL: temporaryRoot.appendingPathComponent("Packages", isDirectory: true)
        )
        let installed = try store.install(archiveAt: archiveURL)
        let manifest = installed.manifest
        report = [
            "valid": true,
            "format": "bemod",
            "schemaVersion": manifest.schemaVersion,
            "id": manifest.id,
            "name": manifest.name,
            "version": manifest.version,
            "runtime": manifest.runtime.kind.rawValue,
            "entry": manifest.runtime.entry,
            "minecraftVersions": manifest.target.minecraftVersions,
            "apiRequirements": manifest.apiRequirements.map {
                ["id": $0.id, "version": $0.version, "optional": $0.optional] as [String: Any]
            },
            "permissions": manifest.permissions.map {
                ["id": $0.id, "reason": $0.reason] as [String: Any]
            }
        ]
    }
    let data = try JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys])
    guard let output = String(data: data, encoding: .utf8) else {
        throw CocoaError(.fileReadInapplicableStringEncoding)
    }
    print(output)
}

do {
    try run()
} catch {
    fputs("bemod-package: \(error.localizedDescription)\n", stderr)
    exit(EXIT_FAILURE)
}
