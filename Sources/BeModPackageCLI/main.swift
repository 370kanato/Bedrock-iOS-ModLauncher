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
            return "Usage: bemod-package inspect <archive.bemod|archive.bedatapack|archive.zip> | bemod-package pack <package-directory> <output.bemod>"
        case .unsupportedCommand(let command):
            return "Unsupported command: \(command)"
        }
    }
}

private func run() throws {
    let arguments = Array(CommandLine.arguments.dropFirst())
    guard let command = arguments.first else { throw BeModPackageCLIError.usage }

    if command == "pack" {
        guard arguments.count == 3 else { throw BeModPackageCLIError.usage }
        let sourceURL = URL(fileURLWithPath: arguments[1]).standardizedFileURL
        let outputURL = URL(fileURLWithPath: arguments[2]).standardizedFileURL
        let manifest = try BeModPackageBuilder.build(from: sourceURL, to: outputURL)
        let report: [String: Any] = [
            "valid": true,
            "format": "bemod",
            "id": manifest.id,
            "name": manifest.name,
            "version": manifest.version,
            "archive": outputURL.path
        ]
        let data = try JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys])
        guard let output = String(data: data, encoding: .utf8) else {
            throw CocoaError(.fileReadInapplicableStringEncoding)
        }
        print(output)
        return
    }

    guard command == "inspect" || command == "validate", arguments.count == 2 else {
        if command != "inspect" && command != "validate" {
            throw BeModPackageCLIError.unsupportedCommand(command)
        }
        throw BeModPackageCLIError.usage
    }

    let archiveURL = URL(fileURLWithPath: arguments[1]).standardizedFileURL
    // fileExists follows symbolic links and reports false for dangling links.
    // Reject the directory entry itself before checking whether it resolves.
    if let values = try? archiveURL.resourceValues(forKeys: [.isSymbolicLinkKey]),
       values.isSymbolicLink == true {
        throw CocoaError(.fileReadInvalidFileName)
    }
    guard let archiveValues = try? archiveURL.resourceValues(forKeys: [.isRegularFileKey]),
          archiveValues.isRegularFile == true else {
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
