import Foundation

public enum MachOInspectionError: Error, Equatable, CustomStringConvertible {
    case emptyFile, unsupportedMagic, malformedFatHeader, malformedSlice, fatArchitectureMismatch
    case arm64SliceMissing, notDynamicLibrary, notExecutable, invalidLoadCommand, invalidDylibName, malformedSymbolTable, exportedSymbolMissing(String)

    public var description: String {
        switch self {
        case .emptyFile: return "Mach-O file is empty"
        case .unsupportedMagic: return "Unsupported Mach-O or universal-binary magic"
        case .malformedFatHeader: return "Malformed universal-binary header"
        case .malformedSlice: return "Malformed Mach-O slice"
        case .fatArchitectureMismatch: return "Universal-binary architecture table does not match its Mach-O slice"
        case .arm64SliceMissing: return "No arm64 architecture slice was found"
        case .notDynamicLibrary: return "Framework executable is not a MH_DYLIB image"
        case .notExecutable: return "IPA main executable is not a MH_EXECUTE image"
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

public struct MachOArm64SliceIdentity: Equatable, Sendable {
    /// Raw Mach-O CPU subtype value from the slice header.
    public let cpuSubtype: UInt32
    /// LC_UUID formatted as an uppercase canonical UUID, or nil when absent.
    public let buildUUID: String?
}

public struct MachOExecutableInspection: Equatable, Sendable {
    public let architectures: [String]
    public let arm64Slices: [MachOArm64SliceIdentity]
    /// Convenience projection in slice-table order. Missing UUIDs remain nil.
    public var arm64BuildUUIDs: [String?] { arm64Slices.map(\.buildUUID) }
    public let arm64Dependencies: [String]
    public let arm64RunPaths: [String]
    public let hasCodeSignature: Bool
}

public struct MachOFrameworkInspection: Equatable, Sendable {
    public let architectures: [String]
    public let arm64Slices: [MachOArm64SliceIdentity]
    /// Convenience projection in slice-table order. Missing UUIDs remain nil.
    public var arm64BuildUUIDs: [String?] { arm64Slices.map(\.buildUUID) }
    public let arm64: MachODylibInfo
}

/// Read-only parser. It does not validate code signatures, Team IDs,
/// provisioning profiles. Exported symbols are read from LC_SYMTAB and the dyld export trie.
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
    private static let lcDyldInfo: UInt32 = 0x22
    private static let lcDyldInfoOnly: UInt32 = 0x80000022
    private static let lcDyldExportsTrie: UInt32 = 0x80000033
    private static let lcRPath: UInt32 = 0x8000001c
    private static let lcCodeSignature: UInt32 = 0x1d
    private static let lcUUID: UInt32 = 0x1b
    private static let maximumEvidenceSymbols = 100_000


    public static func inspect(data: Data, requiringExportedSymbol symbol: String? = nil) throws -> MachOFrameworkInspection {
        guard !data.isEmpty else { throw MachOInspectionError.emptyFile }
        let magic = try readBE32(data, at: 0)
        let slices: [(declaredCPU: UInt32?, declaredSubtype: UInt32?, data: Data)]
        if magic == fatMagic || magic == fatMagic64 {
            slices = try parseFat(data, is64: magic == fatMagic64)
        } else {
            slices = [(nil, nil, data)]
        }

        var names: [String] = []
        var arm64Infos: [MachODylibInfo] = []
        var arm64Slices: [MachOArm64SliceIdentity] = []
        for slice in slices {
            let parsed = try parseThin(slice.data)
            if let declaredCPU = slice.declaredCPU,
               let declaredSubtype = slice.declaredSubtype,
               (declaredCPU != parsed.cpuType || declaredSubtype != parsed.cpuSubtype) {
                throw MachOInspectionError.fatArchitectureMismatch
            }
            let name = architectureName(parsed.cpuType)
            if !names.contains(name) { names.append(name) }
            if parsed.cpuType == cpuTypeARM64 {
                arm64Infos.append(parsed.info)
                arm64Slices.append(MachOArm64SliceIdentity(cpuSubtype: parsed.cpuSubtype, buildUUID: parsed.buildUUID))
            }
        }
        guard let firstArm64 = arm64Infos.first else {
            throw MachOInspectionError.arm64SliceMissing
        }
        guard arm64Infos.allSatisfy({
            $0.installName == firstArm64.installName &&
            $0.dependencies == firstArm64.dependencies
        }) else {
            throw MachOInspectionError.fatArchitectureMismatch
        }
        if let symbol, !arm64Infos.allSatisfy({ $0.exportedSymbols.contains("_" + symbol) }) {
            throw MachOInspectionError.exportedSymbolMissing(symbol)
        }
        var commonExports = firstArm64.exportedSymbols
        for info in arm64Infos.dropFirst() {
            commonExports.formIntersection(info.exportedSymbols)
        }
        let arm64Info = MachODylibInfo(
            installName: firstArm64.installName,
            dependencies: firstArm64.dependencies,
            exportedSymbols: commonExports
        )
        return MachOFrameworkInspection(architectures: names.sorted(), arm64Slices: arm64Slices, arm64: arm64Info)
    }

    public static func inspectExecutable(data: Data) throws -> MachOExecutableInspection {
        guard !data.isEmpty else { throw MachOInspectionError.emptyFile }
        let magic = try readBE32(data, at: 0)
        let slices: [(declaredCPU: UInt32?, declaredSubtype: UInt32?, data: Data)]
        if magic == fatMagic || magic == fatMagic64 {
            slices = try parseFat(data, is64: magic == fatMagic64)
        } else {
            slices = [(nil, nil, data)]
        }

        var names = Set<String>()
        var arm64Headers: [(cpuSubtype: UInt32, dependencies: [String], runPaths: [String], hasCodeSignature: Bool, buildUUID: String?)] = []
        for slice in slices {
            let header = try parseThinHeader(slice.data)
            if let declaredCPU = slice.declaredCPU,
               let declaredSubtype = slice.declaredSubtype,
               (declaredCPU != header.cpuType || declaredSubtype != header.cpuSubtype) {
                throw MachOInspectionError.fatArchitectureMismatch
            }
            guard header.fileType == 2 else { throw MachOInspectionError.notExecutable }
            names.insert(architectureName(header.cpuType))
            if header.cpuType == cpuTypeARM64 {
                arm64Headers.append((header.cpuSubtype, header.dependencies, header.runPaths, header.hasCodeSignature, header.buildUUID))
            }
        }
        guard let firstArm64 = arm64Headers.first else {
            throw MachOInspectionError.arm64SliceMissing
        }
        guard arm64Headers.allSatisfy({
            $0.dependencies == firstArm64.dependencies &&
            $0.runPaths == firstArm64.runPaths &&
            $0.hasCodeSignature == firstArm64.hasCodeSignature
        }) else {
            throw MachOInspectionError.fatArchitectureMismatch
        }
        return MachOExecutableInspection(
            architectures: names.sorted(),
            arm64Slices: arm64Headers.map { MachOArm64SliceIdentity(cpuSubtype: $0.cpuSubtype, buildUUID: $0.buildUUID) },
            arm64Dependencies: firstArm64.dependencies,
            arm64RunPaths: firstArm64.runPaths,
            hasCodeSignature: firstArm64.hasCodeSignature
        )
    }

    /// Reads the common exported-symbol set from every arm64 main-executable slice.
    /// This is symbol evidence only; it does not establish safe hook semantics or layouts.
    public static func inspectExecutableExports(data: Data) throws -> [String] {
        guard !data.isEmpty else { throw MachOInspectionError.emptyFile }
        let magic = try readBE32(data, at: 0)
        let slices: [(declaredCPU: UInt32?, declaredSubtype: UInt32?, data: Data)]
        if magic == fatMagic || magic == fatMagic64 {
            slices = try parseFat(data, is64: magic == fatMagic64)
        } else {
            slices = [(nil, nil, data)]
        }
        var arm64Exports: [Set<String>] = []
        for slice in slices {
            let parsed = try parseThin(slice.data, expectedFileType: 2)
            if let declaredCPU = slice.declaredCPU,
               let declaredSubtype = slice.declaredSubtype,
               (declaredCPU != parsed.cpuType || declaredSubtype != parsed.cpuSubtype) {
                throw MachOInspectionError.fatArchitectureMismatch
            }
            if parsed.cpuType == cpuTypeARM64 {
                guard parsed.info.exportedSymbols.count <= maximumEvidenceSymbols else {
                    throw MachOInspectionError.malformedSymbolTable
                }
                arm64Exports.append(parsed.info.exportedSymbols)
            }
        }
        guard let first = arm64Exports.first else { throw MachOInspectionError.arm64SliceMissing }
        var common = first
        for exports in arm64Exports.dropFirst() { common.formIntersection(exports) }
        return common.sorted()
    }

    private static func parseThinHeader(_ data: Data) throws -> (cpuType: UInt32, cpuSubtype: UInt32, fileType: UInt32, dependencies: [String], runPaths: [String], hasCodeSignature: Bool, buildUUID: String?) {
        guard data.count >= 32 else { throw MachOInspectionError.malformedSlice }
        let rawMagic = try readBE32(data, at: 0)
        let littleEndian: Bool
        if rawMagic == 0xcffaedfe { littleEndian = true }
        else if rawMagic == 0xfeedfacf { littleEndian = false }
        else { throw MachOInspectionError.unsupportedMagic }
        let cpuType = try read32(data, at: 4, littleEndian: littleEndian)
        let cpuSubtype = try read32(data, at: 8, littleEndian: littleEndian)
        let fileType = try read32(data, at: 12, littleEndian: littleEndian)
        let commandCount = Int(try read32(data, at: 16, littleEndian: littleEndian))
        let commandBytes = Int(try read32(data, at: 20, littleEndian: littleEndian))
        guard commandCount <= 100_000, commandBytes <= data.count - 32 else {
            throw MachOInspectionError.malformedSlice
        }
        var cursor = 32
        let end = 32 + commandBytes
        var dependencies: [String] = []
        var runPaths: [String] = []
        var hasCodeSignature = false
        var buildUUID: String?
        for _ in 0..<commandCount {
            guard cursor + 8 <= end else { throw MachOInspectionError.invalidLoadCommand }
            let command = try read32(data, at: cursor, littleEndian: littleEndian)
            let commandSize = Int(try read32(data, at: cursor + 4, littleEndian: littleEndian))
            guard commandSize >= 8, commandSize % 8 == 0, commandSize <= end - cursor else {
                throw MachOInspectionError.invalidLoadCommand
            }
            if [lcLoadDylib, lcLoadWeakDylib, lcReexportDylib, lcLoadUpwardDylib].contains(command) {
                guard commandSize >= 24 else { throw MachOInspectionError.invalidLoadCommand }
                let nameOffset = Int(try read32(data, at: cursor + 8, littleEndian: littleEndian))
                guard nameOffset >= 24, nameOffset < commandSize else {
                    throw MachOInspectionError.invalidDylibName
                }
                dependencies.append(try readCString(data, range: (cursor + nameOffset)..<(cursor + commandSize)))
            } else if command == lcRPath {
                guard commandSize >= 12 else { throw MachOInspectionError.invalidLoadCommand }
                let pathOffset = Int(try read32(data, at: cursor + 8, littleEndian: littleEndian))
                guard pathOffset >= 12, pathOffset < commandSize else {
                    throw MachOInspectionError.invalidDylibName
                }
                runPaths.append(try readCString(data, range: (cursor + pathOffset)..<(cursor + commandSize)))
            } else if command == lcUUID {
                guard commandSize == 24, buildUUID == nil else { throw MachOInspectionError.invalidLoadCommand }
                buildUUID = formatUUID(data, at: cursor + 8)
            } else if command == lcCodeSignature {
                guard commandSize >= 16 else { throw MachOInspectionError.invalidLoadCommand }
                let dataOffset = Int(try read32(data, at: cursor + 8, littleEndian: littleEndian))
                let dataSize = Int(try read32(data, at: cursor + 12, littleEndian: littleEndian))
                guard dataOffset <= data.count, dataSize <= data.count - dataOffset,
                      dataSize == 0 || dataOffset >= end else {
                    throw MachOInspectionError.invalidLoadCommand
                }
                hasCodeSignature = dataSize > 0
            }
            cursor += commandSize
        }
        guard cursor == end else { throw MachOInspectionError.invalidLoadCommand }
        return (cpuType, cpuSubtype, fileType, dependencies, runPaths, hasCodeSignature, buildUUID)
    }

    private static func parseFat(_ data: Data, is64: Bool) throws -> [(declaredCPU: UInt32?, declaredSubtype: UInt32?, data: Data)] {
        guard data.count >= 8 else { throw MachOInspectionError.malformedFatHeader }
        let count = Int(try readBE32(data, at: 4))
        let entrySize = is64 ? 32 : 20
        guard count > 0, count <= 64, count <= (data.count - 8) / entrySize else {
            throw MachOInspectionError.malformedFatHeader
        }
        let tableEnd = 8 + count * entrySize
        var slices: [(declaredCPU: UInt32?, declaredSubtype: UInt32?, data: Data)] = []
        var seenArchitectures = Set<UInt64>()
        var sliceRanges: [Range<UInt64>] = []
        for index in 0..<count {
            let base = 8 + index * entrySize
            let declaredCPU = try readBE32(data, at: base)
            let declaredSubtype = try readBE32(data, at: base + 4)
            let offset: UInt64
            let size: UInt64
            let alignment: UInt32
            let reservedIsValid: Bool
            if is64 {
                offset = try readBE64(data, at: base + 8)
                size = try readBE64(data, at: base + 16)
                alignment = try readBE32(data, at: base + 24)
                reservedIsValid = try readBE32(data, at: base + 28) == 0
            } else {
                offset = UInt64(try readBE32(data, at: base + 8))
                size = UInt64(try readBE32(data, at: base + 12))
                alignment = try readBE32(data, at: base + 16)
                reservedIsValid = true
            }
            let architectureKey = (UInt64(declaredCPU) << 32) | UInt64(declaredSubtype)
            guard seenArchitectures.insert(architectureKey).inserted,
                  reservedIsValid, alignment <= 31 else {
                throw MachOInspectionError.malformedFatHeader
            }
            let alignmentMask = (UInt64(1) << alignment) - 1
            guard offset >= UInt64(tableEnd), (offset & alignmentMask) == 0,
                  size >= 32, offset <= UInt64(data.count),
                  size <= UInt64(data.count) - offset else {
                throw MachOInspectionError.malformedFatHeader
            }
            let range = offset..<(offset + size)
            guard sliceRanges.allSatisfy({
                range.upperBound <= $0.lowerBound || range.lowerBound >= $0.upperBound
            }) else {
                throw MachOInspectionError.malformedFatHeader
            }
            sliceRanges.append(range)
            slices.append((
                declaredCPU,
                declaredSubtype,
                data.subdata(in: Int(offset)..<Int(offset + size))
            ))
        }
        return slices
    }

    private static func parseThin(_ data: Data, expectedFileType: UInt32 = fileTypeDylib) throws -> (cpuType: UInt32, cpuSubtype: UInt32, info: MachODylibInfo, buildUUID: String?) {
        guard data.count >= 32 else { throw MachOInspectionError.malformedSlice }
        let rawMagic = try readBE32(data, at: 0)
        let littleEndian: Bool
        if rawMagic == 0xcffaedfe { littleEndian = true }
        else if rawMagic == 0xfeedfacf { littleEndian = false }
        else { throw MachOInspectionError.unsupportedMagic }

        let cpu = try read32(data, at: 4, littleEndian: littleEndian)
        let cpuSubtype = try read32(data, at: 8, littleEndian: littleEndian)
        let fileType = try read32(data, at: 12, littleEndian: littleEndian)
        let commandCount = Int(try read32(data, at: 16, littleEndian: littleEndian))
        let commandBytes = Int(try read32(data, at: 20, littleEndian: littleEndian))
        guard fileType == expectedFileType else {
            throw expectedFileType == 2 ? MachOInspectionError.notExecutable : MachOInspectionError.notDynamicLibrary
        }
        guard commandCount <= 100_000, commandBytes <= data.count - 32 else {
            throw MachOInspectionError.malformedSlice
        }

        var cursor = 32
        let end = 32 + commandBytes
        var installName: String?
        var dependencies: [String] = []
        var symbolTable: (offset: Int, count: Int, stringsOffset: Int, stringsSize: Int)?
        var exportTrie: (offset: Int, size: Int)?
        var buildUUID: String?
        for _ in 0..<commandCount {
            guard cursor + 8 <= end else { throw MachOInspectionError.invalidLoadCommand }
            let command = try read32(data, at: cursor, littleEndian: littleEndian)
            let size = Int(try read32(data, at: cursor + 4, littleEndian: littleEndian))
            guard size >= 8, size % 8 == 0, cursor + size <= end else { throw MachOInspectionError.invalidLoadCommand }
            if command == lcUUID {
                guard size == 24, buildUUID == nil else { throw MachOInspectionError.invalidLoadCommand }
                buildUUID = formatUUID(data, at: cursor + 8)
            }
            if command == lcDyldExportsTrie {
                guard size >= 16 else { throw MachOInspectionError.invalidLoadCommand }
                exportTrie = (
                    Int(try read32(data, at: cursor + 8, littleEndian: littleEndian)),
                    Int(try read32(data, at: cursor + 12, littleEndian: littleEndian))
                )
            }
            if command == lcDyldInfo || command == lcDyldInfoOnly {
                guard size >= 48 else { throw MachOInspectionError.invalidLoadCommand }
                exportTrie = (
                    Int(try read32(data, at: cursor + 40, littleEndian: littleEndian)),
                    Int(try read32(data, at: cursor + 44, littleEndian: littleEndian))
                )
            }
            if command == lcSymtab {
                guard size >= 24 else { throw MachOInspectionError.malformedSymbolTable }
                let symoff = Int(try read32(data, at: cursor + 8, littleEndian: littleEndian))
                let nsyms = Int(try read32(data, at: cursor + 12, littleEndian: littleEndian))
                let stroff = Int(try read32(data, at: cursor + 16, littleEndian: littleEndian))
                let strsize = Int(try read32(data, at: cursor + 20, littleEndian: littleEndian))
                guard case nil = symbolTable else { throw MachOInspectionError.malformedSymbolTable }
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
        if let symbolTable {
            guard symbolTable.offset >= end, symbolTable.stringsOffset >= end else {
                throw MachOInspectionError.malformedSymbolTable
            }
        }
        if let exportTrie, exportTrie.size > 0, exportTrie.offset < end {
            throw MachOInspectionError.invalidLoadCommand
        }
        var exportedSymbols = try parseExportedSymbols(data, table: symbolTable, littleEndian: littleEndian)
        if let exportTrie {
            exportedSymbols.formUnion(try parseExportTrie(data, offset: exportTrie.offset, size: exportTrie.size))
        }
        return (cpu, cpuSubtype, MachODylibInfo(installName: installName, dependencies: dependencies, exportedSymbols: exportedSymbols), buildUUID)
    }

    private static func formatUUID(_ data: Data, at offset: Int) -> String {
        let bytes = Array(data[offset..<(offset + 16)])
        let hex = bytes.map { String(format: "%02X", $0) }
        return "\(hex[0])\(hex[1])\(hex[2])\(hex[3])-\(hex[4])\(hex[5])-\(hex[6])\(hex[7])-\(hex[8])\(hex[9])-\(hex[10])\(hex[11])\(hex[12])\(hex[13])\(hex[14])\(hex[15])"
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
              table.stringsSize <= data.count - table.stringsOffset,
              table.count <= (Int.max - table.offset) / entrySize,
              table.stringsOffset >= table.offset + table.count * entrySize else {
            throw MachOInspectionError.malformedSymbolTable
        }
        var result = Set<String>()
        for index in 0..<table.count {
            let entry = table.offset + index * entrySize
            let stringIndex = Int(try read32(data, at: entry, littleEndian: littleEndian))
            let type = data[entry + 4]
            let symbolType = type & 0x0e
            let section = data[entry + 5]
            let isExternal = (type & 0x01) != 0
            let isPrivateExternal = (type & 0x10) != 0
            guard isExternal, !isPrivateExternal, symbolType == 0x0e, section != 0, stringIndex > 0,
                  stringIndex < table.stringsSize else { continue }
            let start = table.stringsOffset + stringIndex
            let end = table.stringsOffset + table.stringsSize
            guard let terminator = data[start..<end].firstIndex(of: 0),
                  let name = String(data: data[start..<terminator], encoding: .utf8) else {
                throw MachOInspectionError.malformedSymbolTable
            }
            if !name.isEmpty {
                result.insert(name)
                guard result.count <= maximumEvidenceSymbols else { throw MachOInspectionError.malformedSymbolTable }
            }
        }
        return result
    }

    private static func parseExportTrie(_ data: Data, offset: Int, size: Int) throws -> Set<String> {
        guard offset >= 0, size >= 0, offset <= data.count, size <= data.count - offset else {
            throw MachOInspectionError.invalidLoadCommand
        }
        guard size > 0 else { return [] }
        let end = offset + size
        var symbols = Set<String>()
        var visited = Set<Int>()
        var nodeCount = 0

        func readULEB(_ cursor: inout Int, limit: Int) throws -> UInt64 {
            var value: UInt64 = 0
            var shift: UInt64 = 0
            for _ in 0..<10 {
                guard cursor < limit else { throw MachOInspectionError.invalidLoadCommand }
                let byte = data[cursor]
                cursor += 1
                let payload = UInt64(byte & 0x7f)
                guard shift < 64, payload <= (UInt64.max >> shift) else {
                    throw MachOInspectionError.invalidLoadCommand
                }
                value |= payload << shift
                if (byte & 0x80) == 0 { return value }
                shift += 7
            }
            throw MachOInspectionError.invalidLoadCommand
        }

        func readCString(_ cursor: inout Int, limit: Int) throws -> String {
            let start = cursor
            while cursor < limit, data[cursor] != 0 { cursor += 1 }
            guard cursor < limit,
                  let value = String(data: data[start..<cursor], encoding: .utf8) else {
                throw MachOInspectionError.invalidLoadCommand
            }
            cursor += 1
            return value
        }

        func visit(_ relativeOffset: Int, prefix: String, depth: Int) throws {
            guard depth <= 128, relativeOffset >= 0, relativeOffset < size else {
                throw MachOInspectionError.invalidLoadCommand
            }
            if visited.contains(relativeOffset) { return }
            nodeCount += 1
            guard nodeCount <= 100_000 else { throw MachOInspectionError.invalidLoadCommand }
            visited.insert(relativeOffset)

            var cursor = offset + relativeOffset
            let terminalSizeRaw = try readULEB(&cursor, limit: end)
            guard terminalSizeRaw <= UInt64(Int.max) else { throw MachOInspectionError.invalidLoadCommand }
            let terminalSize = Int(terminalSizeRaw)
            guard terminalSize <= end - cursor else { throw MachOInspectionError.invalidLoadCommand }
            let terminalEnd = cursor + terminalSize
            if terminalSize > 0 {
                let flags = try readULEB(&cursor, limit: terminalEnd)
                if (flags & 0x08) != 0 {
                    _ = try readULEB(&cursor, limit: terminalEnd)
                    _ = try readCString(&cursor, limit: terminalEnd)
                } else {
                    _ = try readULEB(&cursor, limit: terminalEnd)
                    if (flags & 0x10) != 0 { _ = try readULEB(&cursor, limit: terminalEnd) }
                }
                guard cursor == terminalEnd else { throw MachOInspectionError.invalidLoadCommand }
                if (flags & 0x08) == 0, (flags & 0x03) == 0 { symbols.insert(prefix) }
            }
            cursor = terminalEnd
            guard cursor < end else { throw MachOInspectionError.invalidLoadCommand }
            let childCount = Int(data[cursor])
            cursor += 1
            for _ in 0..<childCount {
                let edge = try readCString(&cursor, limit: end)
                guard !edge.isEmpty else { throw MachOInspectionError.invalidLoadCommand }
                let childOffsetRaw = try readULEB(&cursor, limit: end)
                guard childOffsetRaw <= UInt64(Int.max) else { throw MachOInspectionError.invalidLoadCommand }
                try visit(Int(childOffsetRaw), prefix: prefix + edge, depth: depth + 1)
            }
        }

        try visit(0, prefix: "", depth: 0)
        return symbols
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
