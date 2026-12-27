import Foundation

public enum MachOPatchReadinessError: Error, Equatable, CustomStringConvertible {
    case malformedHeader, malformedLoadCommand, malformedSegment, unsupportedImage
    case arm64SliceMissing, malformedUniversalBinary
    public var description: String {
        switch self {
        case .malformedHeader: return "Mach-O header is malformed"
        case .malformedLoadCommand: return "Mach-O load commands are malformed"
        case .malformedSegment: return "Mach-O segment or section table is malformed"
        case .unsupportedImage: return "Only 64-bit arm64 MH_EXECUTE images are supported"
        case .arm64SliceMissing: return "Universal binary has no arm64 slice"
        case .malformedUniversalBinary: return "Universal-binary architecture table is malformed"
        }
    }
}

public struct MachOSlicePatchReadiness: Equatable, Sendable {
    public let architecture: String
    public let headerPaddingBytes: Int
    public let requiredLoadCommandBytes: Int
    public let encrypted: Bool
    public let paddingIsZero: Bool
    public let signatureRange: Range<Int>?
    public let signatureDoesNotOverlapInsertion: Bool
    public let commandEnd: Int
    public var insertionRange: Range<Int> { commandEnd..<(commandEnd + requiredLoadCommandBytes) }
    public var hasHeaderRoom: Bool {
        !encrypted && headerPaddingBytes >= requiredLoadCommandBytes &&
        paddingIsZero && signatureDoesNotOverlapInsertion
    }
}

public struct MachOPatchReadiness: Equatable, Sendable {
    public let slices: [MachOSlicePatchReadiness]
    public var arm64: MachOSlicePatchReadiness? { slices.first { $0.architecture == "arm64" } }
    public var canInsertIntoAllSlices: Bool { !slices.isEmpty && slices.allSatisfy(\.hasHeaderRoom) }
}

/// Conservative, read-only preflight. A positive result is not proof an IPA can be patched or re-signed.
public enum MachOPatchReadinessInspector {
    private static let fatMagic: UInt32 = 0xcafebabe
    private static let fatMagic64: UInt32 = 0xcafebabf
    private static let cpuARM64: UInt32 = 0x0100000c
    private static let lcSegment64: UInt32 = 0x19
    private static let lcEncryptionInfo64: UInt32 = 0x2c
    private static let lcCodeSignature: UInt32 = 0x1d

    public static func inspect(data: Data, requiredLoadCommandBytes: Int) throws -> MachOPatchReadiness {
        guard requiredLoadCommandBytes > 0, requiredLoadCommandBytes <= 4096 else {
            throw MachOPatchReadinessError.malformedLoadCommand
        }
        let alignedRequired = (requiredLoadCommandBytes + 7) & ~7
        guard data.count >= 4 else { throw MachOPatchReadinessError.malformedHeader }
        let magic = try be32(data, 0)
        let slices: [(UInt32, UInt32, Data)]
        if magic == fatMagic || magic == fatMagic64 {
            slices = try fatSlices(data, is64: magic == fatMagic64)
        } else {
            slices = [(try le32(data, 4), try le32(data, 8), data)]
        }
        var results: [MachOSlicePatchReadiness] = []
        for (declaredCPU, declaredSubtype, slice) in slices {
            let parsed = try inspectThin(slice, requiredBytes: alignedRequired)
            guard parsed.cpu == declaredCPU, parsed.cpuSubtype == declaredSubtype else { throw MachOPatchReadinessError.malformedUniversalBinary }
            results.append(MachOSlicePatchReadiness(
                architecture: architectureName(parsed.cpu),
                headerPaddingBytes: parsed.padding,
                requiredLoadCommandBytes: alignedRequired,
                encrypted: parsed.encrypted,
                paddingIsZero: parsed.paddingIsZero,
                signatureRange: parsed.signatureRange,
                signatureDoesNotOverlapInsertion: parsed.signatureDoesNotOverlapInsertion,
                commandEnd: parsed.commandEnd
            ))
        }
        guard results.contains(where: { $0.architecture == "arm64" }) else {
            throw MachOPatchReadinessError.arm64SliceMissing
        }
        return MachOPatchReadiness(slices: results.sorted { $0.architecture < $1.architecture })
    }

    private static func inspectThin(_ data: Data, requiredBytes: Int) throws -> (cpu: UInt32, cpuSubtype: UInt32, padding: Int, encrypted: Bool, paddingIsZero: Bool, signatureRange: Range<Int>?, signatureDoesNotOverlapInsertion: Bool, commandEnd: Int) {
        guard data.count >= 32, try be32(data, 0) == 0xcffaedfe else {
            throw MachOPatchReadinessError.unsupportedImage
        }
        let cpu = try le32(data, 4)
        let cpuSubtype = try le32(data, 8)
        guard try le32(data, 12) == 2 else { throw MachOPatchReadinessError.unsupportedImage }
        let commandCount = Int(try le32(data, 16))
        let commandBytes = Int(try le32(data, 20))
        guard commandCount <= 100_000, commandBytes <= data.count - 32 else {
            throw MachOPatchReadinessError.malformedHeader
        }
        let commandEnd = 32 + commandBytes
        var cursor = 32
        var firstPayloadOffset: Int?
        var encrypted = false
        var signatureRange: Range<Int>?
        for _ in 0..<commandCount {
            guard cursor <= commandEnd - 8 else { throw MachOPatchReadinessError.malformedLoadCommand }
            let command = try le32(data, cursor)
            let size = Int(try le32(data, cursor + 4))
            guard size >= 8, size % 8 == 0, size <= commandEnd - cursor else {
                throw MachOPatchReadinessError.malformedLoadCommand
            }
            if command == lcSegment64 {
                guard size >= 72 else { throw MachOPatchReadinessError.malformedSegment }
                let fileOffset = try le64(data, cursor + 40)
                let fileSize = try le64(data, cursor + 48)
                let sectionCount = Int(try le32(data, cursor + 64))
                guard sectionCount <= 100_000, sectionCount <= (size - 72) / 80,
                      72 + sectionCount * 80 == size,
                      fileOffset <= UInt64(data.count),
                      fileSize <= UInt64(data.count) - fileOffset else {
                    throw MachOPatchReadinessError.malformedSegment
                }
                if fileSize > 0, fileOffset > 0 {
                    firstPayloadOffset = min(firstPayloadOffset ?? Int(fileOffset), Int(fileOffset))
                } else if fileSize > 0, fileOffset == 0, sectionCount == 0 {
                    // A file-backed __TEXT segment beginning at byte zero with no section
                    // metadata gives us no safe boundary for inserting into its contents.
                    firstPayloadOffset = commandEnd
                }
                for sectionIndex in 0..<sectionCount {
                    let section = cursor + 72 + sectionIndex * 80
                    let sectionSize = try le64(data, section + 40)
                    let offset = Int(try le32(data, section + 48))
                    if offset > 0 {
                        guard offset <= data.count,
                              UInt64(offset) >= fileOffset,
                              UInt64(offset) <= fileOffset + fileSize,
                              sectionSize <= fileOffset + fileSize - UInt64(offset),
                              sectionSize <= UInt64(data.count - offset) else {
                            throw MachOPatchReadinessError.malformedSegment
                        }
                        firstPayloadOffset = min(firstPayloadOffset ?? offset, offset)
                    }
                }
            } else if command == lcEncryptionInfo64 {
                guard size >= 24 else { throw MachOPatchReadinessError.malformedLoadCommand }
                encrypted = try le32(data, cursor + 16) != 0
            } else if command == lcCodeSignature {
                guard size >= 16 else { throw MachOPatchReadinessError.malformedLoadCommand }
                let offset = Int(try le32(data, cursor + 8))
                let byteCount = Int(try le32(data, cursor + 12))
                guard byteCount > 0, offset <= data.count,
                      byteCount <= data.count - offset else {
                    throw MachOPatchReadinessError.malformedLoadCommand
                }
                signatureRange = offset..<(offset + byteCount)
            }
            cursor += size
        }
        guard cursor == commandEnd else { throw MachOPatchReadinessError.malformedLoadCommand }
        let padding: Int
        if let firstPayloadOffset, firstPayloadOffset >= commandEnd {
            padding = firstPayloadOffset - commandEnd
        } else {
            padding = 0
        }
        let insertionEnd = commandEnd + requiredBytes
        let paddingIsZero = insertionEnd <= data.count &&
            data[commandEnd..<insertionEnd].allSatisfy { $0 == 0 }
        let insertionRange = commandEnd..<insertionEnd
        let signatureDoesNotOverlapInsertion = signatureRange.map {
            insertionRange.upperBound <= $0.lowerBound || insertionRange.lowerBound >= $0.upperBound
        } ?? true
        return (cpu, cpuSubtype, padding, encrypted, paddingIsZero,
                signatureRange, signatureDoesNotOverlapInsertion, commandEnd)
    }

    private static func fatSlices(_ data: Data, is64: Bool) throws -> [(UInt32, UInt32, Data)] {
        guard data.count >= 8 else { throw MachOPatchReadinessError.malformedUniversalBinary }
        let count = Int(try be32(data, 4))
        let entrySize = is64 ? 32 : 20
        guard count > 0, count <= 64, count <= (data.count - 8) / entrySize else {
            throw MachOPatchReadinessError.malformedUniversalBinary
        }
        let tableEnd = 8 + count * entrySize
        var result: [(UInt32, UInt32, Data)] = []
        var seenArchitectures = Set<UInt64>()
        var sliceRanges: [Range<UInt64>] = []
        for index in 0..<count {
            let base = 8 + index * entrySize
            let cpu = try be32(data, base)
            let cpuSubtype = try be32(data, base + 4)
            let offset: UInt64
            let size: UInt64
            let alignment = try be32(data, base + (is64 ? 24 : 16))
            if is64 {
                offset = try be64(data, base + 8)
                size = try be64(data, base + 16)
            } else {
                offset = UInt64(try be32(data, base + 8))
                size = UInt64(try be32(data, base + 12))
            }
            let architectureKey = (UInt64(cpu) << 32) | UInt64(cpuSubtype)
            let reservedIsValid: Bool
            if is64 {
                reservedIsValid = try be32(data, base + 28) == 0
            } else {
                reservedIsValid = true
            }
            guard seenArchitectures.insert(architectureKey).inserted,
                  reservedIsValid,
                  alignment <= 31, offset >= UInt64(tableEnd),
                  (offset & ((UInt64(1) << alignment) - 1)) == 0,
                  size >= 32, offset <= UInt64(data.count),
                  size <= UInt64(data.count) - offset else {
                throw MachOPatchReadinessError.malformedUniversalBinary
            }
            let range = offset..<(offset + size)
            guard sliceRanges.allSatisfy({ range.upperBound <= $0.lowerBound || range.lowerBound >= $0.upperBound }) else {
                throw MachOPatchReadinessError.malformedUniversalBinary
            }
            sliceRanges.append(range)
            result.append((cpu, cpuSubtype, data.subdata(in: Int(offset)..<Int(offset + size))))
        }
        return result
    }

    private static func architectureName(_ cpu: UInt32) -> String {
        switch cpu {
        case cpuARM64: return "arm64"
        case 0x01000007: return "x86_64"
        case 12: return "arm"
        case 7: return "i386"
        default: return String(format: "cpu-%08x", cpu)
        }
    }
    private static func be32(_ data: Data, _ offset: Int) throws -> UInt32 {
        guard offset >= 0, offset <= data.count - 4 else { throw MachOPatchReadinessError.malformedHeader }
        return data[offset..<(offset + 4)].reduce(UInt32(0)) { ($0 << 8) | UInt32($1) }
    }
    private static func le32(_ data: Data, _ offset: Int) throws -> UInt32 {
        guard offset >= 0, offset <= data.count - 4 else { throw MachOPatchReadinessError.malformedHeader }
        return data[offset..<(offset + 4)].enumerated().reduce(UInt32(0)) {
            $0 | (UInt32($1.element) << (8 * $1.offset))
        }
    }
    private static func le64(_ data: Data, _ offset: Int) throws -> UInt64 {
        guard offset >= 0, offset <= data.count - 8 else { throw MachOPatchReadinessError.malformedSegment }
        return data[offset..<(offset + 8)].enumerated().reduce(UInt64(0)) {
            $0 | (UInt64($1.element) << (8 * $1.offset))
        }
    }
    private static func be64(_ data: Data, _ offset: Int) throws -> UInt64 {
        guard offset >= 0, offset <= data.count - 8 else { throw MachOPatchReadinessError.malformedUniversalBinary }
        return data[offset..<(offset + 8)].reduce(UInt64(0)) { ($0 << 8) | UInt64($1) }
    }
}
