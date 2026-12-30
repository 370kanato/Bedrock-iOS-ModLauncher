import Foundation
import BedrockModCore

struct FrameworkReport: Encodable {
    let bundlePath: String
    let bundleIdentifier: String?
    let installName: String?
    let hasModRegistrationExport: Bool
    let isReferencedByMainExecutable: Bool
    let teamIdentifierMatchesHost: Bool?
    let hasCodeResources: Bool
    let inspectionError: String?
}

struct Arm64SliceIdentityReport: Encodable {
    let cpuSubtype: UInt32
    let buildUUID: String?
}

struct SliceReadinessReport: Encodable {
    let architecture: String
    let encrypted: Bool
    let headerPaddingBytes: Int
    let requiredLoadCommandBytes: Int
    let hasHeaderRoom: Bool
}

struct IPAInspectionReport: Encodable {
    let schemaVersion: Int
    let inputFileName: String
    let bundleIdentifier: String
    let executableName: String
    let shortVersion: String?
    let buildVersion: String?
    let minimumOSVersion: String?
    let mainExecutableSHA256: String
    let mainExecutableExportedSymbolCount: Int
    let mainExecutableExportedSymbols: [String]
    let architectures: [String]
    let arm64SliceIdentities: [Arm64SliceIdentityReport]
    let arm64Dependencies: [String]
    let arm64RunPaths: [String]
    let hasCodeSignatureBlob: Bool
    let embeddedFrameworkCount: Int
    let embeddedFrameworks: [FrameworkReport]
    let bootstrapLoadCommandPresent: Bool
    let bootstrapFrameworkRunPathPresent: Bool
    let bootstrapBundleLayoutReadyForSigning: Bool
    let bootstrapBundleLayoutLooksComplete: Bool
    let bootstrapLoadOrder: [String]?
    let signingOrder: [String]
    let patchReadiness: [SliceReadinessReport]?
    let patchReadinessError: String?
    let canInsertIntoAllSlices: Bool
    let note: String
}

@main
enum BedrockIPAInspect {
    static func main() {
        do {
            guard CommandLine.arguments.count == 2 else {
                fputs("Usage: bedrock-ipa-inspect <input.ipa>\n", stderr)
                exit(EXIT_FAILURE)
            }
            let input = URL(fileURLWithPath: CommandLine.arguments[1]).standardizedFileURL
            let attributes = try FileManager.default.attributesOfItem(atPath: input.path)
            guard attributes[.type] as? FileAttributeType == .typeRegular else {
                throw NSError(domain: "BedrockIPAInspect", code: 2, userInfo: [
                    NSLocalizedDescriptionKey: "Input IPA must be a regular file"
                ])
            }

            let result = try IPAArchiveInspector.inspect(ipaAt: input, requireSignedFrameworks: false)
            let report = IPAInspectionReport(
                schemaVersion: 1,
                inputFileName: input.lastPathComponent,
                bundleIdentifier: result.bundleIdentifier,
                executableName: result.executableName,
                shortVersion: result.shortVersion,
                buildVersion: result.buildVersion,
                minimumOSVersion: result.minimumOSVersion,
                mainExecutableSHA256: result.mainExecutableSHA256,
                mainExecutableExportedSymbolCount: result.mainExecutableExportedSymbols.count,
                mainExecutableExportedSymbols: result.mainExecutableExportedSymbols,
                architectures: result.mainExecutable.architectures,
                arm64SliceIdentities: result.mainExecutable.arm64Slices.map {
                    Arm64SliceIdentityReport(cpuSubtype: $0.cpuSubtype, buildUUID: $0.buildUUID)
                },
                arm64Dependencies: result.mainExecutable.arm64Dependencies,
                arm64RunPaths: result.mainExecutable.arm64RunPaths,
                hasCodeSignatureBlob: result.mainExecutable.hasCodeSignature,
                embeddedFrameworkCount: result.embeddedFrameworks.frameworks.count,
                embeddedFrameworks: result.embeddedFrameworks.frameworks.map {
                    FrameworkReport(
                        bundlePath: $0.bundlePath,
                        bundleIdentifier: $0.bundleIdentifier,
                        installName: $0.installName,
                        hasModRegistrationExport: $0.hasModRegistrationExport,
                        isReferencedByMainExecutable: $0.isReferencedByMainExecutable,
                        teamIdentifierMatchesHost: $0.teamIdentifierMatchesHost,
                        hasCodeResources: $0.hasCodeResources,
                        inspectionError: $0.inspectionError
                    )
                },
                bootstrapLoadCommandPresent: result.bootstrapLoadCommandPresent,
                bootstrapFrameworkRunPathPresent: result.bootstrapFrameworkRunPathPresent,
                bootstrapBundleLayoutReadyForSigning: result.bootstrapBundleLayoutReadyForSigning,
                bootstrapBundleLayoutLooksComplete: result.bootstrapBundleLayoutLooksComplete,
                bootstrapLoadOrder: result.bootstrapLoadOrder,
                signingOrder: result.signingPlan.orderedPaths,
                patchReadiness: result.bootstrapPatchReadiness?.slices.map {
                    SliceReadinessReport(
                        architecture: $0.architecture,
                        encrypted: $0.encrypted,
                        headerPaddingBytes: $0.headerPaddingBytes,
                        requiredLoadCommandBytes: $0.requiredLoadCommandBytes,
                        hasHeaderRoom: $0.hasHeaderRoom
                    )
                },
                patchReadinessError: result.bootstrapPatchReadinessError,
                canInsertIntoAllSlices: result.bootstrapPatchReadiness?.canInsertIntoAllSlices ?? false,
                note: "Read-only structural inspection. The executable SHA-256 and Mach-O UUIDs identify this exact binary but do not prove adapter symbols, layouts, thread safety, code-signature validity, or on-device runtime behavior. This tool does not decrypt binaries, modify or re-sign the IPA."
            )
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            let data = try encoder.encode(report)
            FileHandle.standardOutput.write(data)
            FileHandle.standardOutput.write(Data([0x0A]))
        } catch {
            fputs("IPA inspection failed: \(error)\n", stderr)
            exit(EXIT_FAILURE)
        }
    }
}
