import Foundation

public enum BeModHostGameFingerprintError: Error, Equatable {
    case notMinecraftBedrockHost
    case missingBundleMetadata
    case executableUnavailable
    case unsafeExecutable
    case malformedExecutable
}

/// Computes the exact running host executable identity. It deliberately uses a
/// memory-mapped read for the Mach-O metadata and a streaming SHA-256 for the
/// full executable, avoiding a second full-size heap copy of the game binary.
public enum BeModHostGameFingerprintProvider {
    public static let minecraftBundleIdentifier = "com.mojang.minecraftpe"

    public static func currentHostFingerprint(
        bundle: Bundle = .main,
        fileManager: FileManager = .default
    ) throws -> BeModGameBuildFingerprint {
        guard bundle.bundleIdentifier == minecraftBundleIdentifier else {
            throw BeModHostGameFingerprintError.notMinecraftBedrockHost
        }
        guard let shortVersion = bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String,
              let buildVersion = bundle.object(forInfoDictionaryKey: "CFBundleVersion") as? String,
              let minimumOSVersion = bundle.object(forInfoDictionaryKey: "MinimumOSVersion") as? String,
              let executableURL = bundle.executableURL else {
            throw BeModHostGameFingerprintError.missingBundleMetadata
        }
        let standardized = executableURL.standardizedFileURL
        guard standardized.path.hasPrefix(bundle.bundleURL.standardizedFileURL.path + "/"),
              let values = try? standardized.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey]),
              values.isRegularFile == true, values.isSymbolicLink != true else {
            throw BeModHostGameFingerprintError.unsafeExecutable
        }
        guard fileManager.fileExists(atPath: standardized.path) else {
            throw BeModHostGameFingerprintError.executableUnavailable
        }

        do {
            let mapped = try Data(contentsOf: standardized, options: [.mappedIfSafe])
            let inspection = try MachOFrameworkInspector.inspectExecutable(data: mapped)
            let digest = try SHA256Hasher.hexDigest(fileAt: standardized)
            let fingerprint = BeModGameBuildFingerprint(
                bundleIdentifier: minecraftBundleIdentifier,
                shortVersion: shortVersion,
                buildVersion: buildVersion,
                minimumOSVersion: minimumOSVersion,
                architectures: inspection.architectures,
                arm64BuildUUIDs: inspection.arm64BuildUUIDs,
                executableSHA256: digest
            )
            guard fingerprint.isComplete else {
                throw BeModHostGameFingerprintError.malformedExecutable
            }
            return fingerprint
        } catch let error as BeModHostGameFingerprintError {
            throw error
        } catch {
            throw BeModHostGameFingerprintError.malformedExecutable
        }
    }
}
