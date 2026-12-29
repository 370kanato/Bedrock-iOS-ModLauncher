import Foundation
import ZIPFoundation

public enum BeModPackageBuilderError: Error, LocalizedError, Equatable {
    case outputMustBeBemod
    case outputParentMustExist
    case outputAlreadyExists
    case outputInsideSourcePackage
    case unsafeOutputParent
    case unsafeOutputTarget
    case verificationFailed

    public var errorDescription: String? {
        switch self {
        case .outputMustBeBemod: return "Package output must use the .bemod extension"
        case .outputParentMustExist: return "Package output parent directory must already exist"
        case .outputAlreadyExists: return "Package output already exists"
        case .outputInsideSourcePackage: return "Package output cannot be created inside the source package"
        case .unsafeOutputParent: return "Package output parent is not a safe directory"
        case .unsafeOutputTarget: return "Package output path is a symbolic link"
        case .verificationFailed: return "The generated .bemod archive did not pass package verification"
        }
    }
}

/// Builds a distributable .bemod ZIP from an already-authored package directory.
/// The source package is validated before archiving and the produced archive is
/// re-opened through the same ZIP preflight and package inspector used at install.
public enum BeModPackageBuilder {
    @discardableResult
    public static func build(
        from packageDirectory: URL,
        to outputURL: URL,
        fileManager: FileManager = .default
    ) throws -> InstallableModManifest {
        let source = packageDirectory.standardizedFileURL
        let output = outputURL.standardizedFileURL
        guard output.pathExtension.lowercased() == "bemod" else {
            throw BeModPackageBuilderError.outputMustBeBemod
        }

        let sourceInspection = try InstallableModPackageInspector.inspect(extractedPackageAt: source)
        let sourcePrefix = source.path.hasSuffix("/") ? source.path : source.path + "/"
        guard output.path != source.path, !output.path.hasPrefix(sourcePrefix) else {
            throw BeModPackageBuilderError.outputInsideSourcePackage
        }

        let outputParent = output.deletingLastPathComponent()
        guard let parentValues = try? outputParent.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey]) else {
            throw BeModPackageBuilderError.outputParentMustExist
        }
        guard parentValues.isSymbolicLink != true else {
            throw BeModPackageBuilderError.unsafeOutputParent
        }
        guard parentValues.isDirectory == true else {
            throw BeModPackageBuilderError.outputParentMustExist
        }
        // fileExists(atPath:) follows links and returns false for a dangling
        // symlink. Inspect the output entry itself before treating it as absent.
        if let outputValues = try? output.resourceValues(forKeys: [.isSymbolicLinkKey]),
           outputValues.isSymbolicLink == true {
            throw BeModPackageBuilderError.unsafeOutputTarget
        }
        guard !fileManager.fileExists(atPath: output.path) else {
            throw BeModPackageBuilderError.outputAlreadyExists
        }

        let stagingArchive = outputParent.appendingPathComponent(
            ".bemod-build-\(UUID().uuidString).bemod",
            isDirectory: false
        )
        defer {
            if fileManager.fileExists(atPath: stagingArchive.path) {
                try? fileManager.removeItem(at: stagingArchive)
            }
        }

        do {
            try fileManager.zipItem(at: source, to: stagingArchive, shouldKeepParent: false)
        } catch {
            throw BeModPackageBuilderError.verificationFailed
        }

        let verificationRoot = fileManager.temporaryDirectory.appendingPathComponent(
            ".bemod-build-verify-\(UUID().uuidString)",
            isDirectory: true
        )
        try fileManager.createDirectory(
            at: verificationRoot,
            withIntermediateDirectories: false,
            attributes: [.posixPermissions: 0o700]
        )
        defer { try? fileManager.removeItem(at: verificationRoot) }

        let verificationDestination = verificationRoot.appendingPathComponent("package", isDirectory: true)
        let verified: InstallableModPackageInspection
        do {
            verified = try InstallableModArchiveInstaller.install(
                archiveAt: stagingArchive,
                to: verificationDestination,
                fileManager: fileManager
            )
        } catch {
            throw BeModPackageBuilderError.verificationFailed
        }
        guard verified.manifest == sourceInspection.manifest else {
            throw BeModPackageBuilderError.verificationFailed
        }

        try fileManager.setAttributes([.posixPermissions: 0o600], ofItemAtPath: stagingArchive.path)
        try fileManager.moveItem(at: stagingArchive, to: output)
        return sourceInspection.manifest
    }
}
