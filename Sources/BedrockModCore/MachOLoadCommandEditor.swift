import Foundation

public enum MachOLoadCommandEditError: Error, Equatable, CustomStringConvertible {
    case invalidInstallName
    case unsupportedImage
    case malformedHeader
    case malformedLoadCommand
    case malformedUniversalBinary
    case inconsistentExistingLoadCommand
    case missingFrameworkRunPath
    case insufficientHeaderPadding
    case encryptedImage
    case nonZeroHeaderPadding
    case tooManyLoadCommands

    public var description: String {
        switch self {
        case .invalidInstallName: return "Install name must be a safe @rpath Framework path"
        case .unsupportedImage: return "Only 64-bit MH_EXECUTE Mach-O images can be edited"
        case .malformedHeader: return "Mach-O header is malformed"
        case .malformedLoadCommand: return "Mach-O load-command table is malformed"
        case .malformedUniversalBinary: return "Universal Mach-O architecture table is malformed"
        case .inconsistentExistingLoadCommand: return "Load command exists in only some architecture slices"
        case .missingFrameworkRunPath: return "Main executable has no @executable_path/Frameworks or @loader_path/Frameworks run path"
        case .insufficientHeaderPadding: return "Mach-O header has insufficient padding for the new load command"
        case .encryptedImage: return "Encrypted Mach-O slices cannot be patched in this workflow"
        case .nonZeroHeaderPadding: return "Mach-O header padding contains non-zero bytes and will not be overwritten"
        case .tooManyLoadCommands: return "Mach-O load-command count or size would overflow"
        }
    }
}

public struct MachOLoadCommandEditResult: Equatable, Sendable {
    public let data: Data
    public let inserted: Bool
    public let requiresResign: Bool
    public let invalidatedExistingCodeSignature: Bool
}

/// Adds one LC_LOAD_DYLIB command without moving existing file data.
/// The result is unsigned/invalidated and MUST be re-signed before installation.
public enum MachOLoadCommandEditor {
    private static let fatMagic: UInt32 = 0xcafebabe
    private static let fatMagic64: UInt32 = 0xcafebabf
    private static let lcLoadDylib: UInt32 = 0x0c
    private static let lcLoadWeakDylib: UInt32 = 0x80000018
    private static let lcReexportDylib: UInt32 = 0x8000001f
    private static let lcLazyLoadDylib: UInt32 = 0x20
    private static let lcLoadUpwardDylib: UInt32 = 0x80000023
    private static let lcCodeSignature: UInt32 = 0x1d
    private static let lcRpath: UInt32 = 0x8000001c

    private struct Slice {
        let offset: Int
        let size: Int
        let cpuType: UInt32
        let cpuSubtype: UInt32
    }

    private struct SliceState {
        let slice: Slice
        let alreadyPresent: Bool
        let hasCodeSignature: Bool
        let hasFrameworkRunPath: Bool
    }

    public static func addDylibLoadCommand(
        to input: Data,
        installName: String
    ) throws -> MachOLoadCommandEditResult {
        try validateInstallName(installName)
        let command = makeLoadCommand(installName)
        let slices = try locateSlices(in: input)
        let states = try slices.map { slice -> SliceState in
            let image = input.subdata(in: slice.offset..<(slice.offset + slice.size))
            let state = try inspectThin(image, installName: installName)
            guard state.cpuType == slice.cpuType, state.cpuSubtype == slice.cpuSubtype else {
                throw MachOLoadCommandEditError.malformedUniversalBinary
            }
            return SliceState(slice: slice, alreadyPresent: state.alreadyPresent, hasCodeSignature: state.hasCodeSignature, hasFrameworkRunPath: state.hasFrameworkRunPath)
        }

        guard states.allSatisfy(\.hasFrameworkRunPath) else {
            throw MachOLoadCommandEditError.missingFrameworkRunPath
        }

        let presentCount = states.filter(\.alreadyPresent).count
        if presentCount == states.count {
            return MachOLoadCommandEditResult(
                data: input,
                inserted: false,
                requiresResign: false,
                invalidatedExistingCodeSignature: false
            )
        }
        guard presentCount == 0 else {
            throw MachOLoadCommandEditError.inconsistentExistingLoadCommand
        }

        do {
            let readiness = try MachOPatchReadinessInspector.inspect(
                data: input,
                requiredLoadCommandBytes: command.count
            )
            if readiness.slices.contains(where: \.encrypted) {
                throw MachOLoadCommandEditError.encryptedImage
            }
            // Report the precise refusal reason before the combined readiness flag.
            // This keeps non-zero bytes distinct from genuinely insufficient space.
            if readiness.slices.contains(where: { $0.headerPaddingBytes < $0.requiredLoadCommandBytes }) {
                throw MachOLoadCommandEditError.insufficientHeaderPadding
            }
            if readiness.slices.contains(where: { !$0.paddingIsZero }) {
                throw MachOLoadCommandEditError.nonZeroHeaderPadding
            }
            guard readiness.slices.allSatisfy({ $0.signatureDoesNotOverlapInsertion }) else {
                throw MachOLoadCommandEditError.insufficientHeaderPadding
            }
        } catch let error as MachOLoadCommandEditError {
            throw error
        } catch let error as MachOPatchReadinessError {
            switch error {
            case .malformedHeader: throw MachOLoadCommandEditError.malformedHeader
            case .malformedLoadCommand, .malformedSegment: throw MachOLoadCommandEditError.malformedLoadCommand
            case .unsupportedImage, .arm64SliceMissing: throw MachOLoadCommandEditError.unsupportedImage
            case .malformedUniversalBinary: throw MachOLoadCommandEditError.malformedUniversalBinary
            }
        }

        var output = input
        for state in states {
            let range = state.slice.offset..<(state.slice.offset + state.slice.size)
            let originalSlice = output.subdata(in: range)
            let patchedSlice = try patchThin(originalSlice, command: command)
            guard patchedSlice.count == originalSlice.count else {
                throw MachOLoadCommandEditError.malformedHeader
            }
            output.replaceSubrange(range, with: patchedSlice)
        }

        let signaturePresent = states.contains(where: \.hasCodeSignature)
        return MachOLoadCommandEditResult(
            data: output,
            inserted: true,
            requiresResign: true,
            invalidatedExistingCodeSignature: signaturePresent
        )
    }

    private static func validateInstallName(_ value: String) throws {
        guard value.utf8.count >= 16, value.utf8.count <= 1024,
              value.hasPrefix("@rpath/"),
              !value.contains("\\"),
              !value.unicodeScalars.contains(where: { $0.value == 0 || CharacterSet.controlCharacters.contains($0) }) else {
            throw MachOLoadCommandEditError.invalidInstallName
        }
        let components = value.dropFirst("@rpath/".count).split(separator: "/", omittingEmptySubsequences: false)
        guard components.count == 2 else { throw MachOLoadCommandEditError.invalidInstallName }
        let framework = String(components[0])
        let executable = String(components[1])
        let suffix = ".framework"
        guard framework.hasSuffix(suffix),
              framework.count > suffix.count,
              !executable.isEmpty,
              [framework, executable].allSatisfy({ component in
                  let bytes = component.utf8
                  return bytes.allSatisfy {
                      (65...90).contains($0) || (97...122).contains($0) ||
                      (48...57).contains($0) || $0 == 46 || $0 == 95 || $0 == 45
                  } && !component.contains("..") && component != "." && component != ".."
              }) else {
            throw MachOLoadCommandEditError.invalidInstallName
        }
    }

    private static func makeLoadCommand(_ installName: String) -> Data {
        var name = Data(installName.utf8)
        name.append(0)
        let commandSize = (24 + name.count + 7) & ~7
        var command = Data()
        appendLE32(lcLoadDylib, to: &command)
        appendLE32(UInt32(commandSize), to: &command)
        appendLE32(24, to: &command)
        appendLE32(0, to: &command)
        appendLE32(0, to: &command)
        appendLE32(0, to: &command)
        command.append(name)
        while command.count < commandSize { command.append(0) }
        return command
    }

    private static func locateSlices(in data: Data) throws -> [Slice] {
        guard data.count >= 4 else { throw MachOLoadCommandEditError.malformedHeader }
        let magic = try be32(data, 0)
        if magic != fatMagic && magic != fatMagic64 {
            let cpu = try le32(data, 4)
            let subtype = try le32(data, 8)
            return [Slice(offset: 0, size: data.count, cpuType: cpu, cpuSubtype: subtype)]
        }

        guard data.count >= 8 else { throw MachOLoadCommandEditError.malformedUniversalBinary }
        let count = Int(try be32(data, 4))
        let entrySize = magic == fatMagic64 ? 32 : 20
        guard count > 0, count <= 64, count <= (data.count - 8) / entrySize else {
            throw MachOLoadCommandEditError.malformedUniversalBinary
        }
        let tableEnd = 8 + count * entrySize
        var slices: [Slice] = []
        var seenArchitectures = Set<UInt64>()
        for index in 0..<count {
            let base = 8 + index * entrySize
            let cpu = try be32(data, base)
            let cpuSubtype = try be32(data, base + 4)
            let alignment = try be32(data, base + (magic == fatMagic64 ? 24 : 16))
            let offset: UInt64
            let size: UInt64
            if magic == fatMagic64 {
                offset = try be64(data, base + 8)
                size = try be64(data, base + 16)
            } else {
                offset = UInt64(try be32(data, base + 8))
                size = UInt64(try be32(data, base + 12))
            }
            let architectureKey = (UInt64(cpu) << 32) | UInt64(cpuSubtype)
            let reservedIsValid: Bool
            if magic == fatMagic64 {
                reservedIsValid = try be32(data, base + 28) == 0
            } else {
                reservedIsValid = true
            }
            guard seenArchitectures.insert(architectureKey).inserted,
                  reservedIsValid,
                  alignment <= 31,
                  offset >= UInt64(tableEnd),
                  (offset & ((UInt64(1) << alignment) - 1)) == 0,
                  size >= 32,
                  offset <= UInt64(data.count),
                  size <= UInt64(data.count) - offset else {
                throw MachOLoadCommandEditError.malformedUniversalBinary
            }
            let lower = Int(offset)
            let upper = Int(offset + size)
            if slices.contains(where: { lower < $0.offset + $0.size && $0.offset < upper }) {
                throw MachOLoadCommandEditError.malformedUniversalBinary
            }
            slices.append(Slice(offset: lower, size: Int(size), cpuType: cpu, cpuSubtype: cpuSubtype))
        }
        return slices
    }

    private static func inspectThin(
        _ data: Data,
        installName: String
    ) throws -> (cpuType: UInt32, cpuSubtype: UInt32, alreadyPresent: Bool, hasCodeSignature: Bool, hasFrameworkRunPath: Bool) {
        guard data.count >= 32, try be32(data, 0) == 0xcffaedfe else {
            throw MachOLoadCommandEditError.unsupportedImage
        }
        let cpu = try le32(data, 4)
        let cpuSubtype = try le32(data, 8)
        guard try le32(data, 12) == 2 else { throw MachOLoadCommandEditError.unsupportedImage }
        let commandCount = try le32(data, 16)
        let commandBytes = Int(try le32(data, 20))
        guard commandCount <= 100_000, commandBytes <= data.count - 32 else {
            throw MachOLoadCommandEditError.malformedHeader
        }
        let commandEnd = 32 + commandBytes
        var cursor = 32
        var alreadyPresent = false
        var hasCodeSignature = false
        var hasFrameworkRunPath = false
        for _ in 0..<commandCount {
            guard cursor <= commandEnd - 8 else { throw MachOLoadCommandEditError.malformedLoadCommand }
            let command = try le32(data, cursor)
            let size = Int(try le32(data, cursor + 4))
            guard size >= 8, size % 8 == 0, size <= commandEnd - cursor else {
                throw MachOLoadCommandEditError.malformedLoadCommand
            }
            if command == lcCodeSignature {
                guard size >= 16 else { throw MachOLoadCommandEditError.malformedLoadCommand }
                let signatureOffset = try le32(data, cursor + 8)
                let signatureSize = try le32(data, cursor + 12)
                guard signatureSize > 0,
                      UInt64(signatureOffset) >= UInt64(commandEnd),
                      UInt64(signatureOffset) <= UInt64(data.count),
                      UInt64(signatureSize) <= UInt64(data.count) - UInt64(signatureOffset) else {
                    throw MachOLoadCommandEditError.malformedLoadCommand
                }
                hasCodeSignature = true
            }
            if command == lcRpath {
                guard size >= 12 else { throw MachOLoadCommandEditError.malformedLoadCommand }
                let pathOffset = Int(try le32(data, cursor + 8))
                guard pathOffset >= 12, pathOffset < size,
                      let terminator = data[(cursor + pathOffset)..<(cursor + size)].firstIndex(of: 0),
                      let path = String(data: data[(cursor + pathOffset)..<terminator], encoding: .utf8) else {
                    throw MachOLoadCommandEditError.malformedLoadCommand
                }
                if path == "@executable_path/Frameworks" || path == "@loader_path/Frameworks" {
                    hasFrameworkRunPath = true
                }
            }
            if command == lcLoadDylib || command == lcLoadWeakDylib ||
                command == lcReexportDylib || command == lcLazyLoadDylib ||
                command == lcLoadUpwardDylib {
                guard size >= 24 else { throw MachOLoadCommandEditError.malformedLoadCommand }
                let nameOffset = Int(try le32(data, cursor + 8))
                guard nameOffset >= 24, nameOffset < size else {
                    throw MachOLoadCommandEditError.malformedLoadCommand
                }
                let start = cursor + nameOffset
                let end = cursor + size
                guard let terminator = data[start..<end].firstIndex(of: 0),
                      let name = String(data: data[start..<terminator], encoding: .utf8) else {
                    throw MachOLoadCommandEditError.malformedLoadCommand
                }
                if name == installName { alreadyPresent = true }
            }
            cursor += size
        }
        guard cursor == commandEnd else { throw MachOLoadCommandEditError.malformedLoadCommand }
        return (cpu, cpuSubtype, alreadyPresent, hasCodeSignature, hasFrameworkRunPath)
    }

    private static func patchThin(_ input: Data, command: Data) throws -> Data {
        guard input.count >= 32, try be32(input, 0) == 0xcffaedfe else {
            throw MachOLoadCommandEditError.unsupportedImage
        }
        let commandCount = try le32(input, 16)
        let commandBytes = Int(try le32(input, 20))
        guard commandCount < UInt32.max,
              commandBytes <= input.count - 32,
              command.count <= Int(UInt32.max) - commandBytes else {
            throw MachOLoadCommandEditError.tooManyLoadCommands
        }
        let commandEnd = 32 + commandBytes
        let newEnd = commandEnd + command.count
        guard newEnd <= input.count else { throw MachOLoadCommandEditError.insufficientHeaderPadding }
        guard input[commandEnd..<newEnd].allSatisfy({ $0 == 0 }) else {
            throw MachOLoadCommandEditError.nonZeroHeaderPadding
        }

        var output = input
        output.replaceSubrange(commandEnd..<newEnd, with: command)
        writeLE32(commandCount + 1, to: &output, at: 16)
        writeLE32(UInt32(commandBytes + command.count), to: &output, at: 20)
        return output
    }

    private static func appendLE32(_ value: UInt32, to data: inout Data) {
        data.append(UInt8(value & 0xff))
        data.append(UInt8((value >> 8) & 0xff))
        data.append(UInt8((value >> 16) & 0xff))
        data.append(UInt8((value >> 24) & 0xff))
    }

    private static func writeLE32(_ value: UInt32, to data: inout Data, at offset: Int) {
        for index in 0..<4 {
            data[offset + index] = UInt8((value >> (8 * index)) & 0xff)
        }
    }

    private static func be32(_ data: Data, _ offset: Int) throws -> UInt32 {
        guard offset >= 0, offset <= data.count - 4 else { throw MachOLoadCommandEditError.malformedHeader }
        return data[offset..<(offset + 4)].reduce(UInt32(0)) { ($0 << 8) | UInt32($1) }
    }

    private static func le32(_ data: Data, _ offset: Int) throws -> UInt32 {
        guard offset >= 0, offset <= data.count - 4 else { throw MachOLoadCommandEditError.malformedHeader }
        return data[offset..<(offset + 4)].enumerated().reduce(UInt32(0)) {
            $0 | (UInt32($1.element) << (8 * $1.offset))
        }
    }

    private static func be64(_ data: Data, _ offset: Int) throws -> UInt64 {
        guard offset >= 0, offset <= data.count - 8 else { throw MachOLoadCommandEditError.malformedUniversalBinary }
        return data[offset..<(offset + 8)].reduce(UInt64(0)) { ($0 << 8) | UInt64($1) }
    }
}
