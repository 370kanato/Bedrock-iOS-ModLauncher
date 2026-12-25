import Foundation

public enum MachOInspectionError: Error, Equatable, CustomStringConvertible {
    case emptyFile, unsupportedMagic, malformedFatHeader, malformedSlice, fatArchitectureMismatch
    case arm64SliceMissing, notDynamicLibrary, invalidLoadCommand, invalidDylibName, malformedSymbolTable, exportedSymbolMissing(String)

    public var description: String {
        switch self {
        case .emptyFile: return "Mach-O file is empty"
        case .unsupportedMagic: return "Unsupported Mach-O or universal-binary magic"
        case .malformedFatHeader: return "Malformed universal-binary header"
        case .malformedSlice: return "Malformed Mach-O slice"
        case .fatArchitectureMismatch: return "Universal-binary architecture table does not match its Mach-O slice"
        case .arm64SliceMissing: return "No arm64 architecture slice was found"
        case .notDynamicLibrary: return "Framework executable is not a MH_DYLIB image"
        case .invalidLoadCommand: return "Mach-O contains an invalid load command"
        case .invalidDylibName: return "Mach-O contains an invalid dylib name"
        case .malformedSymbolTable: return "Mach-O symbol table is malformed"
        case .exportedSymbolMissing(let name): return "Required exported symbol is missing: \(name)"
        }
    }
}

public struct MachODylibInfo: Equatable, Sendable {
    public let installName: String?
    public let dependencies: [String]
    public let exportedSymbols: Set<String>
}

public struct MachOFrameworkInspection: Equatable, Sendable {
    public let architectures: [String]
    public let arm64: MachODylibInfo
}

/// Read-only parser. It does not validate code signatures, Team IDs,
/// provisioning profiles. Exported C symbols are read from LC_SYMTAB.
public enum MachOFrameworkInspector {
    private static let fatMagic: UInt32 = 0xcafebabe
    private static let fatMagic64: UInt32 = 0xcafebabf
    private static let cpuTypeARM64: UInt32 = 0x0100000c
    private static let fileTypeDylib: UInt32 = 6
    private static let lcLoadDylib: UInt32 = 0x0000000c
    private static let lcIDDylib: UInt32 = 0x0000000d
    private static let lcLoadWeakDylib: UInt32 = 0x80000018
    private static let lcReexportDylib: UInt32 = 0x8000001f
    private static let lcLoadUpwardDylib: UInt32 = 0x80000023
    private static let lcSymtab: UInt32 = 0x2


    public static func inspect(data: Data, requiringExportedSymbol symbol: String? = nil) throws -> MachOFrameworkInspection {
        guard !data.isEmpty else { throw MachOInspectionError.emptyFile }
        let magic = try readBE32(data, at: 0)
        let slices: [(declaredCPU: UInt32?, data: Data)]
        if magic == fatMagic || magic == fatMagic64 {
            slices = try parseFat(data, is64: magic == fatMagic64)
        } else {
            slices = [(nil, data)]
        }

        var names: [String] = []
        var arm64Info: MachODylibInfo?
        for slice in slices {
            let parsed = try parseThin(slice.data)
            if let declaredCPU = slice.declaredCPU, declaredCPU != parsed.cpuType {
                throw MachOInspectionError.fatArchitectureMismatch
            }
            let name = architectureName(parsed.cpuType)
            if !names.contains(name) { names.append(name) }
            if parsed.cpuType == cpuTypeARM64 { arm64Info = parsed.info }
        }
        guard let arm64Info else { throw MachOInspectionError.arm64SliceMissing }
        if let symbol, !arm64Info.exportedSymbols.contains("_" + symbol) {
            throw MachOInspectionError.exportedSymbolMissing(symbol)
        }
        return MachOFrameworkInspection(architectures: names.sorted(), arm64: arm64Info)
    }

    private static func parseFat(_ data: Data, is64: Bool) throws -> [(declaredCPU: UInt32?, data: Data)] {
        guard data.count >= 8 else { throw MachOInspectionError.malformedFatHeader }
        let count = Int(try readBE32(data, at: 4))
        let entrySize = is64 ? 32 : 20
        guard count > 0, count <= 64, 8 + count * entrySize <= data.count else {
            throw MachOInspectionError.malformedFatHeader
        }
        let tableEnd = 8 + count * entrySize
        var slices: [(declaredCPU: UInt32?, data: Data)] = []
        for index in 0..<count {
            let base = 8 + index * entrySize
            let declaredCPU = try readBE32(data, at: base)
            let offset: UInt64
            let size: UInt64
            let alignment: UInt32
            if is64 {
                offset = try readBE64(data, at: base + 8)
                size = try readBE64(data, at: base + 16)
                alignment = try readBE32(data, at: base + 24)
            } else {
                offset = UInt64(try readBE32(data, at: base + 8))
                size = UInt64(try readBE32(data, at: base + 12))
                alignment = try readBE32(data, at: base + 16)
            }
            guard alignment <= 31 else { throw MachOInspectionError.malformedFatHeader }
            let alignmentMask = (UInt64(1) << alignment) - 1
            guard offset >= UInt64(tableEnd), (offset & alignmentMask) == 0,
                  size > 0, offset <= UInt64(data.count), size <= UInt64(data.count) - offset else {
                throw MachOInspectionError.malformedFatHeader
            }
            slices.append((declaredCPU, data.subdata(in: Int(offset)..<(Int(offset) + Int(size)))))
        }
        return slices
    }

    private static func parseThin(_ data: Data) throws -> (cpuType: UInt32, info: MachODylibInfo) {
        guard data.count >= 32 else { throw MachOInspectionError.malformedSlice }
        let rawMagic = try readBE32(data, at: 0)
        let littleEndian: Bool
        if rawMagic == 0xcffaedfe { littleEndian = true }
        else if rawMagic == 0xfeedfacf { littleEndian = false }
        else { throw MachOInspectionError.unsupportedMagic }

        let cpu = try read32(data, at: 4, littleEndian: littleEndian)
        let fileType = try read32(data, at: 12, littleEndian: littleEndian)
        let commandCount = Int(try read32(data, at: 16, littleEndian: littleEndian))
        let commandBytes = Int(try read32(data, at: 20, littleEndian: littleEndian))
        guard fileType == fileTypeDylib else { throw MachOInspectionError.notDynamicLibrary }
        guard commandCount <= 100_000, commandBytes <= data.count - 32 else {
            throw MachOInspectionError.malformedSlice
        }

        var cursor = 32
        let end = 32 + commandBytes
        var installName: String?
        var dependencies: [String] = []
        var symbolTable: (offset: Int, count: Int, stringsOffset: Int, stringsSize: Int)?
        for _ in 0..<commandCount {
            guard cursor + 8 <= end else { throw MachOInspectionError.invalidLoadCommand }
            let command = try read32(data, at: cursor, littleEndian: littleEndian)
            let size = Int(try read32(data, at: cursor + 4, littleEndian: littleEndian))
            guard size >= 8, cursor + size <= end else { throw MachOInspectionError.invalidLoadCommand }
            if command == lcSymtab {
                guard size >= 24 else { throw MachOInspectionError.malformedSymbolTable }
                let symoff = Int(try read32(data, at: cursor + 8, littleEndian: littleEndian))
                let nsyms = Int(try read32(data, at: cursor + 12, littleEndian: littleEndian))
                let stroff = Int(try read32(data, at: cursor + 16, littleEndian: littleEndian))
                let strsize = Int(try read32(data, at: cursor + 20, littleEndian: littleEndian))
                symbolTable = (symoff, nsyms, stroff, strsize)
            }
            if [lcIDDylib, lcLoadDylib, lcLoadWeakDylib, lcReexportDylib, lcLoadUpwardDylib].contains(command) {
                guard size >= 24 else { throw MachOInspectionError.invalidLoadCommand }
                let nameOffset = Int(try read32(data, at: cursor + 8, littleEndian: littleEndian))
                guard nameOffset >= 24, nameOffset < size else { throw MachOInspectionError.invalidDylibName }
                let name = try readCString(data, range: (cursor + nameOffset)..<(cursor + size))
                if command == lcIDDylib { installName = name }
                else { dependencies.append(name) }
            }
            cursor += size
        }
        guard cursor == end else { throw MachOInspectionError.invalidLoadCommand }
        let exportedSymbols = try parseExportedSymbols(data, table: symbolTable, littleEndian: littleEndian)
        return (cpu, MachODylibInfo(installName: installName, dependencies: dependencies, exportedSymbols: exportedSymbols))
    }

    private static func parseExportedSymbols(
        _ data: Data,
        table: (offset: Int, count: Int, stringsOffset: Int, stringsSize: Int)?,
        littleEndian: Bool
    ) throws -> Set<String> {
        guard let table else { return [] }
        let entrySize = 16
        guard table.count >= 0, table.count <= 2_000_000,
              table.offset >= 0, table.stringsOffset >= 0, table.stringsSize >= 0,
              table.offset <= data.count,
              table.count <= (data.count - table.offset) / entrySize,
              table.stringsOffset <= data.count,
              table.stringsSize <= data.count - table.stringsOffset else {
            throw MachOInspectionError.malformedSymbolTable
        }
        var result = Set<String>()
        for index in 0..<table.count {
            let entry = table.offset + index * entrySize
            let stringIndex = Int(try read32(data, at: entry, littleEndian: littleEndian))
            let type = data[entry + 4]
            let symbolType = type & 0x0e
            let isExternal = (type & 0x01) != 0
            guard isExternal, symbolType != 0, stringIndex > 0,
                  stringIndex < table.stringsSize else { continue }
            let start = table.stringsOffset + stringIndex
            let end = table.stringsOffset + table.stringsSize
            guard let terminator = data[start..<end].firstIndex(of: 0),
                  let name = String(data: data[start..<terminator], encoding: .utf8) else {
                throw MachOInspectionError.malformedSymbolTable
            }
            if !name.isEmpty { result.insert(name) }
        }
        return result
    }

    private static func architectureName(_ cpu: UInt32) -> String {
        switch cpu {
        case cpuTypeARM64: return "arm64"
        case 7: return "i386"
        case 0x01000007: return "x86_64"
        case 12: return "arm"
        default: return String(format: "cpu-0x%08x", cpu)
        }
    }

    private static func readCString(_ data: Data, range: Range<Int>) throws -> String {
        guard range.lowerBound >= 0, range.upperBound <= data.count, range.lowerBound < range.upperBound else {
            throw MachOInspectionError.invalidDylibName
        }
        let bytes = data[range]
        guard let zero = bytes.firstIndex(of: 0),
              let value = String(data: Data(bytes[..<zero]), encoding: .utf8), !value.isEmpty else {
            throw MachOInspectionError.invalidDylibName
        }
        return value
    }

    private static func read32(_ data: Data, at offset: Int, littleEndian: Bool) throws -> UInt32 {
        guard offset >= 0, offset + 4 <= data.count else { throw MachOInspectionError.malformedSlice }
        let b0 = UInt32(data[offset]), b1 = UInt32(data[offset + 1])
        let b2 = UInt32(data[offset + 2]), b3 = UInt32(data[offset + 3])
        return littleEndian
            ? (b0 | b1 << 8 | b2 << 16 | b3 << 24)
            : (b0 << 24 | b1 << 16 | b2 << 8 | b3)
    }

    private static func readBE32(_ data: Data, at offset: Int) throws -> UInt32 {
        try read32(data, at: offset, littleEndian: false)
    }

    private static func readBE64(_ data: Data, at offset: Int) throws -> UInt64 {
        (UInt64(try readBE32(data, at: offset)) << 32) | UInt64(try readBE32(data, at: offset + 4))
    }
}
