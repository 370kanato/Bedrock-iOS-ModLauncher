import Foundation

public enum BeModHostGameFingerprintError: Error, Equatable {
    case notMinecraftBedrockHost
    case missingBundleMetadata
    case executableUnavailable
    case unsafeExecutable
    case malformedExecutable
    case missingCanonicalFingerprint
    case unsupportedCanonicalFingerprintVersion
    case canonicalFingerprintMismatch
}

/// Computes the exact running host executable identity using the canonical
/// signature-independent digest emitted by the IPA packager. The canonical
/// digest is compared with the value sealed into the signed app Info.plist.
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
        guard let fingerprintVersion = bundle.object(
            forInfoDictionaryKey: "BeModCanonicalExecutableFingerprintVersion"
        ) as? NSNumber,
              fingerprintVersion.intValue == MachOCanonicalExecutableHasher.fingerprintVersion else {
            throw BeModHostGameFingerprintError.unsupportedCanonicalFingerprintVersion
        }
        guard let expectedCanonicalDigest = bundle.object(forInfoDictionaryKey: "BeModCanonicalExecutableSHA256") as? String,
              expectedCanonicalDigest.count == 64,
              expectedCanonicalDigest.allSatisfy({ $0.isHexDigit }) else {
            throw BeModHostGameFingerprintError.missingCanonicalFingerprint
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
            let bootstrapInstallName = "@rpath/BedrockBootstrap.framework/BedrockBootstrap"
            guard inspection.arm64Dependencies.filter({ $0 == bootstrapInstallName }).count == 1,
                  inspection.arm64RunPaths.contains("@executable_path/Frameworks") ||
                    inspection.arm64RunPaths.contains("@loader_path/Frameworks") else {
                throw BeModHostGameFingerprintError.malformedExecutable
            }
            let digest = try MachOCanonicalExecutableHasher.hexDigest(mapped)
            guard digest == expectedCanonicalDigest.lowercased() else {
                throw BeModHostGameFingerprintError.canonicalFingerprintMismatch
            }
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
