import Foundation

public enum CodeSignatureInspectionError: Error, Equatable, CustomStringConvertible {
    case malformedSuperBlob
    case malformedIndex
    case codeDirectoryMissing
    case malformedCodeDirectory
    case invalidIdentifier
    case invalidTeamIdentifier

    public var description: String {
        switch self {
        case .malformedSuperBlob: return "Embedded code-signature SuperBlob is malformed"
        case .malformedIndex: return "Embedded code-signature index is malformed"
        case .codeDirectoryMissing: return "Embedded signature contains no CodeDirectory"
        case .malformedCodeDirectory: return "CodeDirectory fields or hash slots are out of bounds"
        case .invalidIdentifier: return "CodeDirectory identifier is missing or malformed"
        case .invalidTeamIdentifier: return "CodeDirectory team identifier is malformed"
        }
    }
}

public struct CodeDirectorySummary: Equatable, Sendable {
    public let identifier: String
    public let teamIdentifier: String?
    public let flags: UInt32
    public let hashType: UInt8
    public let hashSize: UInt8
    public let pageSizeExponent: UInt8
    public let codeSlotCount: UInt32
    public let specialSlotCount: UInt32
    public let codeLimit: UInt64
    public let version: UInt32
}

public struct EmbeddedCodeSignatureSummary: Equatable, Sendable {
    public let codeDirectories: [CodeDirectorySummary]
    public let hasEntitlementsBlob: Bool
    public let hasDerEntitlementsBlob: Bool
    public let hasRequirementsBlob: Bool
    public let hasCmsSignatureBlob: Bool
}

/// Parses embedded signature metadata only. It does not verify hashes, CMS trust,
/// certificate chains, entitlements authorization, provisioning, or Team ID validity.
public enum CodeSignatureBlobInspector {
    private static let embeddedSignatureMagic: UInt32 = 0xfade0cc0
    private static let codeDirectoryMagic: UInt32 = 0xfade0c02
    private static let requirementsMagic: UInt32 = 0xfade0c01
    private static let entitlementsMagic: UInt32 = 0xfade7171
    private static let derEntitlementsMagic: UInt32 = 0xfade7172
    private static let cmsSignatureMagic: UInt32 = 0xfade0b01
    private static let slotCodeDirectory: UInt32 = 0

    public static func inspect(_ data: Data) throws -> EmbeddedCodeSignatureSummary {
        guard data.count >= 12, try be32(data, 0) == embeddedSignatureMagic else {
            throw CodeSignatureInspectionError.malformedSuperBlob
        }
        let length = Int(try be32(data, 4))
        let count = Int(try be32(data, 8))
        guard length >= 12, length <= data.count, count <= 4096,
              count <= (length - 12) / 8 else {
            throw CodeSignatureInspectionError.malformedSuperBlob
        }
        var codeDirectories: [CodeDirectorySummary] = []
        var hasPrimaryCodeDirectory = false
        var hasEntitlements = false
        var hasDerEntitlements = false
        var hasRequirements = false
        var hasCMS = false
        var seenOffsets = Set<Int>()
        var seenSlots = Set<UInt32>()
        var blobRanges: [Range<Int>] = []
        for index in 0..<count {
            let base = 12 + index * 8
            let slot = try be32(data, base)
            guard seenSlots.insert(slot).inserted else {
                throw CodeSignatureInspectionError.malformedIndex
            }
            let offset = Int(try be32(data, base + 4))
            guard offset >= 12 + count * 8, offset <= length - 8,
                  seenOffsets.insert(offset).inserted else {
                throw CodeSignatureInspectionError.malformedIndex
            }
            let magic = try be32(data, offset)
            let blobLength = Int(try be32(data, offset + 4))
            guard blobLength >= 8, blobLength <= length - offset, offset % 4 == 0 else {
                throw CodeSignatureInspectionError.malformedIndex
            }
            let blobRange = offset..<(offset + blobLength)
            guard blobRanges.allSatisfy({ blobRange.upperBound <= $0.lowerBound || blobRange.lowerBound >= $0.upperBound }) else {
                throw CodeSignatureInspectionError.malformedIndex
            }
            blobRanges.append(blobRange)
            switch magic {
            case codeDirectoryMagic:
                guard slot == slotCodeDirectory || (slot >= 0x1000 && slot <= 0x1005) else {
                    throw CodeSignatureInspectionError.malformedIndex
                }
                let directory = try parseCodeDirectory(data, offset: offset, length: blobLength)
                if slot == slotCodeDirectory {
                    hasPrimaryCodeDirectory = true
                    codeDirectories.insert(directory, at: 0)
                } else {
                    codeDirectories.append(directory)
                }
            case requirementsMagic:
                hasRequirements = true
            case entitlementsMagic:
                hasEntitlements = true
            case derEntitlementsMagic:
                hasDerEntitlements = true
            case cmsSignatureMagic:
                hasCMS = true
            default:
                break
            }
        }
        guard hasPrimaryCodeDirectory, !codeDirectories.isEmpty else {
            throw CodeSignatureInspectionError.codeDirectoryMissing
        }
        return EmbeddedCodeSignatureSummary(
            codeDirectories: codeDirectories,
            hasEntitlementsBlob: hasEntitlements,
            hasDerEntitlementsBlob: hasDerEntitlements,
            hasRequirementsBlob: hasRequirements,
            hasCmsSignatureBlob: hasCMS
        )
    }

    private static func parseCodeDirectory(_ data: Data, offset: Int, length: Int) throws -> CodeDirectorySummary {
        guard length >= 44 else { throw CodeSignatureInspectionError.malformedCodeDirectory }
        let version = try be32(data, offset + 8)
        let flags = try be32(data, offset + 12)
        let hashOffset = Int(try be32(data, offset + 16))
        let identOffset = Int(try be32(data, offset + 20))
        let specialSlots = try be32(data, offset + 24)
        let codeSlots = try be32(data, offset + 28)
        let codeLimit32 = UInt64(try be32(data, offset + 32))
        let hashSize = data[offset + 36]
        let hashType = data[offset + 37]
        let pageSize = data[offset + 39]
        let minimumHeaderSize: Int
        if version >= 0x20400 { minimumHeaderSize = 64 }
        else if version >= 0x20300 { minimumHeaderSize = 56 }
        else if version >= 0x20200 { minimumHeaderSize = 52 }
        else if version >= 0x20100 { minimumHeaderSize = 48 }
        else { minimumHeaderSize = 44 }
        guard length >= minimumHeaderSize, hashSize > 0, pageSize <= 31,
              identOffset >= minimumHeaderSize, identOffset < length,
              hashOffset >= minimumHeaderSize, hashOffset <= length else {
            throw CodeSignatureInspectionError.malformedCodeDirectory
        }
        let specialBytes = UInt64(specialSlots) * UInt64(hashSize)
        let codeBytes = UInt64(codeSlots) * UInt64(hashSize)
        guard UInt64(hashOffset) >= specialBytes,
              UInt64(hashOffset) - specialBytes >= UInt64(minimumHeaderSize),
              UInt64(hashOffset) + codeBytes <= UInt64(length) else {
            throw CodeSignatureInspectionError.malformedCodeDirectory
        }
        let hashStart = UInt64(hashOffset) - specialBytes
        let hashEnd = UInt64(hashOffset) + codeBytes
        let identifier = try cString(data, range: (offset + identOffset)..<(offset + length))
        guard !identifier.isEmpty, identifier.utf8.count <= 255 else {
            throw CodeSignatureInspectionError.invalidIdentifier
        }
        let teamIdentifier: String?
        if version >= 0x20200 {
            guard length >= 52 else { throw CodeSignatureInspectionError.malformedCodeDirectory }
            let teamOffset = Int(try be32(data, offset + 48))
            if teamOffset == 0 {
                teamIdentifier = nil
            } else {
                guard teamOffset >= minimumHeaderSize, teamOffset < length else {
                    throw CodeSignatureInspectionError.invalidTeamIdentifier
                }
                let teamOffset64 = UInt64(teamOffset)
                guard teamOffset64 < hashStart || teamOffset64 >= hashEnd else {
                    throw CodeSignatureInspectionError.invalidTeamIdentifier
                }
                let team = try cString(data, range: (offset + teamOffset)..<(offset + length))
                guard team.utf8.count == 10,
                      team.utf8.allSatisfy({
                          (65...90).contains($0) || (48...57).contains($0)
                      }) else {
                    throw CodeSignatureInspectionError.invalidTeamIdentifier
                }
                teamIdentifier = team
            }
        } else {
            teamIdentifier = nil
        }
        let identifierOffset = UInt64(identOffset)
        guard identifierOffset < hashStart || identifierOffset >= hashEnd else {
            throw CodeSignatureInspectionError.malformedCodeDirectory
        }
        let codeLimit: UInt64
        if version >= 0x20400 {
            guard length >= 64 else { throw CodeSignatureInspectionError.malformedCodeDirectory }
            let limit64 = try be64(data, offset + 56)
            codeLimit = limit64 == 0 ? codeLimit32 : limit64
        } else {
            codeLimit = codeLimit32
        }
        return CodeDirectorySummary(
            identifier: identifier,
            teamIdentifier: teamIdentifier,
            flags: flags,
            hashType: hashType,
            hashSize: hashSize,
            pageSizeExponent: pageSize,
            codeSlotCount: codeSlots,
            specialSlotCount: specialSlots,
            codeLimit: codeLimit,
            version: version
        )
    }

    private static func cString(_ data: Data, range: Range<Int>) throws -> String {
        guard range.lowerBound >= 0, range.upperBound <= data.count,
              let end = data[range].firstIndex(of: 0) else {
            throw CodeSignatureInspectionError.malformedCodeDirectory
        }
        guard let value = String(data: data[range.lowerBound..<end], encoding: .utf8) else {
            throw CodeSignatureInspectionError.malformedCodeDirectory
        }
        return value
    }

    private static func be32(_ data: Data, _ offset: Int) throws -> UInt32 {
        guard offset >= 0, offset <= data.count - 4 else {
            throw CodeSignatureInspectionError.malformedSuperBlob
        }
        return data[offset..<(offset + 4)].reduce(UInt32(0)) { ($0 << 8) | UInt32($1) }
    }

    private static func be64(_ data: Data, _ offset: Int) throws -> UInt64 {
        guard offset >= 0, offset <= data.count - 8 else {
            throw CodeSignatureInspectionError.malformedCodeDirectory
        }
        return data[offset..<(offset + 8)].reduce(UInt64(0)) { ($0 << 8) | UInt64($1) }
    }
}
