import Foundation

public enum MachOCodeSignatureLocationError: Error, Equatable, CustomStringConvertible {
    case malformedImage
    case arm64SliceMissing
    case malformedLoadCommands
    case malformedCodeSignatureCommand
    case duplicateCodeSignatureCommand

    public var description: String {
        switch self {
        case .malformedImage: return "Mach-O image or universal header is malformed"
        case .arm64SliceMissing: return "Mach-O image has no arm64 slice"
        case .malformedLoadCommands: return "Mach-O load-command table is malformed"
        case .malformedCodeSignatureCommand: return "LC_CODE_SIGNATURE points outside the Mach-O slice"
        case .duplicateCodeSignatureCommand: return "Mach-O contains multiple LC_CODE_SIGNATURE commands"
        }
    }
}

/// Locates the embedded LC_CODE_SIGNATURE blob in a thin or universal arm64 Mach-O.
/// The returned bytes still require cryptographic verification; location is not trust.
public enum MachOCodeSignatureBlobLocator {
    private static let fatMagic: UInt32 = 0xcafebabe
    private static let fatMagic64: UInt32 = 0xcafebabf
    private static let cpuARM64: UInt32 = 0x0100000c
    private static let lcCodeSignature: UInt32 = 0x1d

    public static func locate(in data: Data, expectedFileType: UInt32 = 2) throws -> Data? {
        guard data.count >= 4 else { throw MachOCodeSignatureLocationError.malformedImage }
        let magic = try be32(data, 0)
        let slice: Data
        if magic == fatMagic || magic == fatMagic64 {
            slice = try arm64Slice(data, is64: magic == fatMagic64)
        } else {
            slice = data
        }
        return try locateInThinArm64(slice, expectedFileType: expectedFileType)
    }

    private static func locateInThinArm64(_ data: Data, expectedFileType: UInt32) throws -> Data? {
        guard data.count >= 32, try be32(data, 0) == 0xcffaedfe,
              try le32(data, 4) == cpuARM64, try le32(data, 12) == expectedFileType else {
            throw MachOCodeSignatureLocationError.malformedImage
        }
        let count = Int(try le32(data, 16))
        let bytes = Int(try le32(data, 20))
        guard count <= 100_000, bytes <= data.count - 32 else {
            throw MachOCodeSignatureLocationError.malformedLoadCommands
        }
        let end = 32 + bytes
        var cursor = 32
        var signature: Range<Int>?
        for _ in 0..<count {
            guard cursor <= end - 8 else { throw MachOCodeSignatureLocationError.malformedLoadCommands }
            let command = try le32(data, cursor)
            let size = Int(try le32(data, cursor + 4))
            guard size >= 8, size % 8 == 0, size <= end - cursor else {
                throw MachOCodeSignatureLocationError.malformedLoadCommands
            }
            if command == lcCodeSignature {
                guard size >= 16 else { throw MachOCodeSignatureLocationError.malformedCodeSignatureCommand }
                guard signature == nil else { throw MachOCodeSignatureLocationError.duplicateCodeSignatureCommand }
                let offset = Int(try le32(data, cursor + 8))
                let length = Int(try le32(data, cursor + 12))
                guard length >= 8, offset >= end, offset <= data.count,
                      length <= data.count - offset else {
                    throw MachOCodeSignatureLocationError.malformedCodeSignatureCommand
                }
                signature = offset..<(offset + length)
            }
            cursor += size
        }
        guard cursor == end else { throw MachOCodeSignatureLocationError.malformedLoadCommands }
        guard let signature else { return nil }
        return data.subdata(in: signature)
    }

    private static func arm64Slice(_ data: Data, is64: Bool) throws -> Data {
        guard data.count >= 8 else { throw MachOCodeSignatureLocationError.malformedImage }
        let count = Int(try be32(data, 4))
        let entrySize = is64 ? 32 : 20
        guard count > 0, count <= 64, count <= (data.count - 8) / entrySize else {
            throw MachOCodeSignatureLocationError.malformedImage
        }
        let tableEnd = 8 + count * entrySize
        var selected: Data?
        for index in 0..<count {
            let base = 8 + index * entrySize
            let cpu = try be32(data, base)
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
            guard alignment <= 31, offset >= UInt64(tableEnd),
                  (offset & ((UInt64(1) << alignment) - 1)) == 0,
                  size >= 32, offset <= UInt64(data.count),
                  size <= UInt64(data.count) - offset else {
                throw MachOCodeSignatureLocationError.malformedImage
            }
            if cpu == cpuARM64 {
                guard selected == nil else { throw MachOCodeSignatureLocationError.malformedImage }
                selected = data.subdata(in: Int(offset)..<(Int(offset + size)))
            }
        }
        guard let selected else { throw MachOCodeSignatureLocationError.arm64SliceMissing }
        return selected
    }

    private static func be32(_ data: Data, _ offset: Int) throws -> UInt32 {
        guard offset >= 0, offset <= data.count - 4 else { throw MachOCodeSignatureLocationError.malformedImage }
        return data[offset..<(offset + 4)].reduce(UInt32(0)) { ($0 << 8) | UInt32($1) }
    }
    private static func le32(_ data: Data, _ offset: Int) throws -> UInt32 {
        guard offset >= 0, offset <= data.count - 4 else { throw MachOCodeSignatureLocationError.malformedImage }
        return data[offset..<(offset + 4)].enumerated().reduce(UInt32(0)) {
            $0 | (UInt32($1.element) << (8 * $1.offset))
        }
    }
    private static func be64(_ data: Data, _ offset: Int) throws -> UInt64 {
        guard offset >= 0, offset <= data.count - 8 else { throw MachOCodeSignatureLocationError.malformedImage }
        return data[offset..<(offset + 8)].reduce(UInt64(0)) { ($0 << 8) | UInt64($1) }
    }
}
