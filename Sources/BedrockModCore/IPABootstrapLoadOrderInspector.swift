import Foundation
import ZIPFoundation

public enum IPABootstrapLoadOrderError: Error, Equatable, CustomStringConvertible {
    case fileTooLarge
    case invalidUTF8
    case invalidModID(String)
    case duplicateModID(String)
    case tooManyMods
    case frameworkNotEmbedded(String)
    case ambiguousFramework(String)
    case missingRegistrationSymbol(String)
    case teamIdentifierMismatch(String)
    case invalidFrameworkCodeResources(String)
    case invalidFileEntry
    case entryChecksumMismatch

    public var description: String {
        switch self {
        case .fileTooLarge: return "Bootstrap load-order file exceeds the size limit"
        case .invalidUTF8: return "Bootstrap load-order file is not valid UTF-8"
        case .invalidModID(let id): return "Invalid MOD ID in Bootstrap load-order file: \(id)"
        case .duplicateModID(let id): return "Duplicate MOD ID in Bootstrap load-order file: \(id)"
        case .tooManyMods: return "Bootstrap load-order file contains more than 32 MODs"
        case .frameworkNotEmbedded(let id): return "Bootstrap load-order MOD has no matching embedded Framework: \(id)"
        case .ambiguousFramework(let id): return "Multiple embedded Frameworks claim the same MOD ID: \(id)"
        case .missingRegistrationSymbol(let id): return "Embedded Framework does not export BIModGetRegistration: \(id)"
        case .teamIdentifierMismatch(let id): return "Embedded MOD Framework Team ID does not match the host app: \(id)"
        case .invalidFrameworkCodeResources(let id): return "Embedded MOD Framework CodeResources is missing or malformed: \(id)"
        case .invalidFileEntry: return "Bootstrap load-order path is not a regular ZIP file entry"
        case .entryChecksumMismatch: return "Bootstrap load-order ZIP entry CRC32 does not match its central directory"
        }
    }
}

/// Reads the immutable startup selection embedded in the signed IPA.
/// The launcher must regenerate this file and re-sign/reinstall to change startup selection.
public enum IPABootstrapLoadOrderInspector {
    public static let relativePath = "BedrockIOSMods/load-order.txt"
    public static let maximumFileBytes: UInt64 = 8 * 1024
    public static let maximumMods = 32
    private static let idExpression = try! NSRegularExpression(pattern: "^[a-z0-9]+([.-][a-z0-9]+)+$")

    public static func inspect(
        archive: Archive,
        appBundlePath: String,
        entriesByPath: [String: Entry],
        embeddedFrameworks: [IPAEmbeddedFrameworkSummary],
        requireSignedFrameworks: Bool = true
    ) throws -> [String]? {
        let path = appBundlePath + "/" + relativePath
        guard let entry = entriesByPath[path] else { return nil }
        guard entry.type == .file else { throw IPABootstrapLoadOrderError.invalidFileEntry }
        guard entry.uncompressedSize <= maximumFileBytes else { throw IPABootstrapLoadOrderError.fileTooLarge }

        var data = Data()
        let checksum = try archive.extract(entry, consumer: { chunk in
            let (next, overflow) = data.count.addingReportingOverflow(chunk.count)
            guard !overflow, UInt64(next) <= maximumFileBytes else {
                throw IPABootstrapLoadOrderError.fileTooLarge
            }
            data.append(chunk)
        })
        guard checksum == entry.checksum else {
            throw IPABootstrapLoadOrderError.entryChecksumMismatch
        }
        guard UInt64(data.count) == entry.uncompressedSize else {
            throw IPABootstrapLoadOrderError.invalidFileEntry
        }
        guard let text = String(data: data, encoding: .utf8) else {
            throw IPABootstrapLoadOrderError.invalidUTF8
        }

        let ids = text.components(separatedBy: .newlines).filter { !$0.isEmpty }
        guard ids.count <= maximumMods else { throw IPABootstrapLoadOrderError.tooManyMods }
        var seen = Set<String>()
        for id in ids {
            let range = NSRange(id.startIndex..<id.endIndex, in: id)
            guard id.utf8.count <= 128,
                  idExpression.firstMatch(in: id, range: range)?.range == range else {
                throw IPABootstrapLoadOrderError.invalidModID(id)
            }
            guard seen.insert(id).inserted else {
                throw IPABootstrapLoadOrderError.duplicateModID(id)
            }
            let matches = embeddedFrameworks.filter {
                $0.bundleIdentifier == id && $0.inspectionError == nil
            }
            guard !matches.isEmpty else {
                throw IPABootstrapLoadOrderError.frameworkNotEmbedded(id)
            }
            guard matches.count == 1 else {
                throw IPABootstrapLoadOrderError.ambiguousFramework(id)
            }
            guard matches[0].hasModRegistrationExport else {
                throw IPABootstrapLoadOrderError.missingRegistrationSymbol(id)
            }
            if requireSignedFrameworks {
                guard matches[0].teamIdentifierMatchesHost == true else {
                    throw IPABootstrapLoadOrderError.teamIdentifierMismatch(id)
                }
                guard matches[0].hasCodeResources,
                      matches[0].codeResourcesIsValidPropertyList == true else {
                    throw IPABootstrapLoadOrderError.invalidFrameworkCodeResources(id)
                }
            }
        }
        return ids
    }
}
