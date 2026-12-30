import Foundation

public enum MachOCanonicalExecutableHashError: Error, Equatable {
    case unsupportedImage
    case malformedHeader
    case malformedLoadCommands
    case missingCodeSignature
    case duplicateCodeSignature
    case malformedCodeSignature
    case missingLinkedit
    case duplicateLinkedit
    case malformedLinkedit
}

/// Computes the BeMod v1 signature-independent identity for a thin arm64
/// MH_EXECUTE image. The signature blob is excluded; only LC_CODE_SIGNATURE's
/// dataoff/datasize and __LINKEDIT's vmsize/filesize are normalized. All other
/// bytes remain covered by SHA-256.
///
/// This profile must be checked against a real pre-sign / SideStore-signed
/// binary pair before any game adapter is admitted. It is an identity
/// consistency check, not a replacement for iOS code-signature validation.
public enum MachOCanonicalExecutableHasher {
    private static let magic: [UInt8] = [0xcf, 0xfa, 0xed, 0xfe]
    private static let cpuARM64: UInt32 = 0x0100000c
    private static let fileTypeExecute: UInt32 = 2
    private static let lcSegment64: UInt32 = 0x19
    private static let lcCodeSignature: UInt32 = 0x1d

    public static func hexDigest(_ data: Data) throws -> String {
        guard data.count >= 32,
              Array(data.prefix(4)) == magic,
              try readLE32(data, 4) == cpuARM64,
              try readLE32(data, 12) == fileTypeExecute else {
            throw MachOCanonicalExecutableHashError.unsupportedImage
        }

        let commandCount = Int(try readLE32(data, 16))
        let commandBytes = Int(try readLE32(data, 20))
        guard commandCount <= 100_000,
              commandBytes <= data.count - 32 else {
            throw MachOCanonicalExecutableHashError.malformedHeader
        }
        let commandEnd = 32 + commandBytes
        var cursor = 32
        var signatureCommandOffset: Int?
        var signatureOffset: Int?
        var signatureSize: Int?
        var linkeditCommandOffset: Int?
        var linkeditFileOffset: UInt64?
        var linkeditFileSize: UInt64?

        for _ in 0..<commandCount {
            guard cursor <= commandEnd - 8 else {
                throw MachOCanonicalExecutableHashError.malformedLoadCommands
            }
            let command = try readLE32(data, cursor)
            let size = Int(try readLE32(data, cursor + 4))
            guard size >= 8, size % 8 == 0, size <= commandEnd - cursor else {
                throw MachOCanonicalExecutableHashError.malformedLoadCommands
            }

            if command == lcCodeSignature {
                guard size >= 16 else {
                    throw MachOCanonicalExecutableHashError.malformedCodeSignature
                }
                guard signatureCommandOffset == nil else {
                    throw MachOCanonicalExecutableHashError.duplicateCodeSignature
                }
                signatureCommandOffset = cursor
                signatureOffset = Int(try readLE32(data, cursor + 8))
                signatureSize = Int(try readLE32(data, cursor + 12))
            } else if command == lcSegment64 {
                guard size >= 72 else {
                    throw MachOCanonicalExecutableHashError.malformedLoadCommands
                }
                let nameBytes = data.subdata(in: (cursor + 8)..<(cursor + 24))
                let segmentName = String(decoding: nameBytes.prefix(while: { $0 != 0 }), as: UTF8.self)
                if segmentName == "__LINKEDIT" {
                    guard linkeditCommandOffset == nil else {
                        throw MachOCanonicalExecutableHashError.duplicateLinkedit
                    }
                    linkeditCommandOffset = cursor
                    linkeditFileOffset = try readLE64(data, cursor + 40)
                    linkeditFileSize = try readLE64(data, cursor + 48)
                }
            }
            cursor += size
        }

        guard cursor == commandEnd else {
            throw MachOCanonicalExecutableHashError.malformedLoadCommands
        }
        guard let signatureCommandOffset, let signatureOffset, let signatureSize else {
            throw MachOCanonicalExecutableHashError.missingCodeSignature
        }
        guard let linkeditCommandOffset, let linkeditFileOffset, let linkeditFileSize else {
            throw MachOCanonicalExecutableHashError.missingLinkedit
        }
        guard signatureSize >= 8,
              signatureOffset >= commandEnd,
              signatureOffset <= data.count,
              signatureSize == data.count - signatureOffset else {
            throw MachOCanonicalExecutableHashError.malformedCodeSignature
        }
        guard linkeditFileOffset <= UInt64(signatureOffset),
              linkeditFileOffset <= UInt64(data.count),
              linkeditFileSize == UInt64(data.count) - linkeditFileOffset,
              UInt64(signatureOffset) >= linkeditFileOffset else {
            throw MachOCanonicalExecutableHashError.malformedLinkedit
        }

        var canonical = data.subdata(in: 0..<signatureOffset)
        canonical.replaceSubrange(
            (signatureCommandOffset + 8)..<(signatureCommandOffset + 16),
            with: Data(repeating: 0, count: 8)
        )
        canonical.replaceSubrange(
            (linkeditCommandOffset + 32)..<(linkeditCommandOffset + 40),
            with: Data(repeating: 0, count: 8)
        )
        canonical.replaceSubrange(
            (linkeditCommandOffset + 48)..<(linkeditCommandOffset + 56),
            with: Data(repeating: 0, count: 8)
        )
        return SHA256Hasher.hexDigest(canonical)
    }

    private static func readLE32(_ data: Data, _ offset: Int) throws -> UInt32 {
        guard offset >= 0, offset <= data.count - 4 else {
            throw MachOCanonicalExecutableHashError.malformedHeader
        }
        return UInt32(data[offset]) |
            (UInt32(data[offset + 1]) << 8) |
            (UInt32(data[offset + 2]) << 16) |
            (UInt32(data[offset + 3]) << 24)
    }

    private static func readLE64(_ data: Data, _ offset: Int) throws -> UInt64 {
        let low = UInt64(try readLE32(data, offset))
        let high = UInt64(try readLE32(data, offset + 4))
        return low | (high << 32)
    }
}
