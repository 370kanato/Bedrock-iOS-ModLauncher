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
    case templateUnavailable
    case unsafeProjectDestination
    case projectAlreadyExists

    var description: String {
        switch self {
        case .usage:
            return "Usage: bemod-package init <project-directory> | build <project-directory> | test <project-directory> | doctor | inspect <archive> | validate <archive> | pack <package-directory> <output.bemod>"
        case .unsupportedCommand(let command):
            return "Unsupported command: \(command)"
        case .templateUnavailable:
            return "The bundled WASM SDK template is unavailable"
        case .unsafeProjectDestination:
            return "Project destination parent is missing, unsafe, or a symbolic link"
        case .projectAlreadyExists:
            return "Project destination already exists; refusing to overwrite it"
        }
    }
}

private func initializeWasmProject(at destination: URL) throws {
    let fileManager = FileManager.default
    let target = destination.standardizedFileURL
    let parent = target.deletingLastPathComponent()
    guard target.lastPathComponent != ".", target.lastPathComponent != "..",
          let parentValues = try? parent.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey]),
          parentValues.isDirectory == true, parentValues.isSymbolicLink != true else {
        throw BeModPackageCLIError.unsafeProjectDestination
    }
    var ancestor = parent
    while ancestor.path != ancestor.deletingLastPathComponent().path {
        if (try? fileManager.destinationOfSymbolicLink(atPath: ancestor.path)) != nil {
            throw BeModPackageCLIError.unsafeProjectDestination
        }
        ancestor = ancestor.deletingLastPathComponent()
    }
    if (try? fileManager.destinationOfSymbolicLink(atPath: target.path)) != nil ||
        fileManager.fileExists(atPath: target.path) {
        throw BeModPackageCLIError.projectAlreadyExists
    }

    guard let resources = Bundle.module.resourceURL else {
        throw BeModPackageCLIError.templateUnavailable
    }
    let template = resources.appendingPathComponent("wasm-v1", isDirectory: true)
    guard let values = try? template.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey]),
          values.isDirectory == true, values.isSymbolicLink != true else {
        throw BeModPackageCLIError.templateUnavailable
    }

    let staging = parent.appendingPathComponent(".bemod-init-\(UUID().uuidString)", isDirectory: true)
    guard !fileManager.fileExists(atPath: staging.path) else {
        throw BeModPackageCLIError.unsafeProjectDestination
    }
    do {
        try fileManager.copyItem(at: template, to: staging)
        let buildScript = staging.appendingPathComponent("build.sh")
        try fileManager.setAttributes([.posixPermissions: 0o700], ofItemAtPath: buildScript.path)
        try fileManager.moveItem(at: staging, to: target)
    } catch {
        try? fileManager.removeItem(at: staging)
        throw error
    }
}


#if !os(iOS)
private func runTool(_ executable: String, arguments: [String], directory: URL? = nil) throws -> Int32 {
    let process = Process()
    process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
    process.arguments = [executable] + arguments
    process.currentDirectoryURL = directory
    process.standardInput = FileHandle.standardInput
    process.standardOutput = FileHandle.standardOutput
    process.standardError = FileHandle.standardError
    try process.run()
    process.waitUntilExit()
    return process.terminationStatus
}

#else
private func runTool(_ executable: String, arguments: [String], directory: URL? = nil) throws -> Int32 { 1 }
#endif

private func validatedProjectDirectory(_ rawPath: String) throws -> URL {
    let directory = URL(fileURLWithPath: rawPath).standardizedFileURL
    guard let values = try? directory.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey]),
          values.isDirectory == true, values.isSymbolicLink != true else {
        throw BeModPackageCLIError.unsafeProjectDestination
    }
    return directory
}

private func runProjectCommand(_ command: String, projectPath: String) throws {
    let project = try validatedProjectDirectory(projectPath)
    switch command {
    case "build":
        let script = project.appendingPathComponent("build.sh")
        guard let values = try? script.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey]),
              values.isRegularFile == true, values.isSymbolicLink != true else {
            throw BeModPackageCLIError.templateUnavailable
        }
        let status = try runTool("sh", arguments: [script.path], directory: project)
        guard status == 0 else { throw NSError(domain: "BeModPackageCLI", code: Int(status),
            userInfo: [NSLocalizedDescriptionKey: "Project build script exited with status \(status)."]) }
    case "test":
        let script = project.appendingPathComponent("mock-host/mock_host.py")
        guard let values = try? script.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey]),
              values.isRegularFile == true, values.isSymbolicLink != true else {
            throw BeModPackageCLIError.templateUnavailable
        }
        let status = try runTool("python3", arguments: [script.path, "--self-test"], directory: project)
        guard status == 0 else { throw NSError(domain: "BeModPackageCLI", code: Int(status),
            userInfo: [NSLocalizedDescriptionKey: "Mock Host self-test exited with status \(status)."]) }
    default:
        throw BeModPackageCLIError.unsupportedCommand(command)
    }
}

private func runDoctor() throws {
    var missing: [String] = []
    for tool in ["clang", "python3"] {
        let status = try runTool("sh", arguments: ["-c", "command -v \(tool) >/dev/null 2>&1"])
        if status != 0 { missing.append(tool) }
    }
    if missing.isEmpty {
        print("BeMod SDK prerequisites found: clang, python3")
        print("Confirm clang supports --target=wasm32-unknown-unknown before building a MOD.")
    } else {
        print("Missing SDK prerequisites: \(missing.joined(separator: ", "))")
        print("Install the missing tools, then run bemod-package doctor again.")
    }
}

private func run() throws {
    let arguments = Array(CommandLine.arguments.dropFirst())
    guard let command = arguments.first else { throw BeModPackageCLIError.usage }

    if command == "init" {
        guard arguments.count == 2 else { throw BeModPackageCLIError.usage }
        let destination = URL(fileURLWithPath: arguments[1]).standardizedFileURL
        try initializeWasmProject(at: destination)
        let report: [String: Any] = [
            "created": true,
            "template": "wasm-v1",
            "projectDirectory": destination.path,
            "nextStep": "Edit mod.json, then run bemod-package build . and bemod-package test ."
        ]
        let data = try JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys])
        guard let output = String(data: data, encoding: .utf8) else {
            throw CocoaError(.fileReadInapplicableStringEncoding)
        }
        print(output)
        return
    }

    if command == "build" || command == "test" {
        guard arguments.count == 2 else { throw BeModPackageCLIError.usage }
        try runProjectCommand(command, projectPath: arguments[1])
        return
    }

    if command == "doctor" {
        guard arguments.count == 1 else { throw BeModPackageCLIError.usage }
        try runDoctor()
        return
    }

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
    if (try? FileManager.default.destinationOfSymbolicLink(atPath: archiveURL.path)) != nil {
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
