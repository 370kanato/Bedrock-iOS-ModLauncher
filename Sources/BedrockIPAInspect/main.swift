import Foundation
import BedrockModCore

struct IPAInspectionReport: Encodable {
    let schemaVersion: Int
    let inputFileName: String
    let bundleIdentifier: String
    let executableName: String
    let shortVersion: String?
    let buildVersion: String?
    let minimumOSVersion: String?
    let architectures: [String]
    let arm64Dependencies: [String]
    let arm64RunPaths: [String]
    let hasCodeSignatureBlob: Bool
    let embeddedFrameworkCount: Int
    let bootstrapLoadCommandPresent: Bool
    let bootstrapFrameworkRunPathPresent: Bool
    let bootstrapBundleLayoutReadyForSigning: Bool
    let bootstrapBundleLayoutLooksComplete: Bool
    let bootstrapLoadOrder: [String]?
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
            var isDirectory: ObjCBool = false
            guard FileManager.default.fileExists(atPath: input.path, isDirectory: &isDirectory),
                  !isDirectory.boolValue else {
                throw NSError(domain: "BedrockIPAInspect", code: 2, userInfo: [
                    NSLocalizedDescriptionKey: "Input IPA does not exist or is not a regular file"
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
                architectures: result.mainExecutable.architectures,
                arm64Dependencies: result.mainExecutable.arm64Dependencies,
                arm64RunPaths: result.mainExecutable.arm64RunPaths,
                hasCodeSignatureBlob: result.mainExecutable.hasCodeSignature,
                embeddedFrameworkCount: result.embeddedFrameworks.frameworks.count,
                bootstrapLoadCommandPresent: result.bootstrapLoadCommandPresent,
                bootstrapFrameworkRunPathPresent: result.bootstrapFrameworkRunPathPresent,
                bootstrapBundleLayoutReadyForSigning: result.bootstrapBundleLayoutReadyForSigning,
                bootstrapBundleLayoutLooksComplete: result.bootstrapBundleLayoutLooksComplete,
                bootstrapLoadOrder: result.bootstrapLoadOrder,
                note: "Read-only structural inspection. This does not verify signature cryptography, decrypt binaries, modify the IPA, or prove on-device runtime behavior."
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
