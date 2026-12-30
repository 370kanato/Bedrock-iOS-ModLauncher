import XCTest
@testable import BedrockModCore

final class MachOFrameworkInspectorTests: XCTestCase {
    func testExecutablePreservesDistinctArm64SliceSubtypes() throws {
        let first = makeMachO(cpu: 0x0100000c, cpuSubtype: 0, fileType: 2, installName: nil, dependencies: [])
        let second = makeMachO(cpu: 0x0100000c, cpuSubtype: 2, fileType: 2, installName: nil, dependencies: [])
        let fat = makeFat(slices: [(first, 0x0100000c, 0), (second, 0x0100000c, 2)], is64: false)
        let result = try MachOFrameworkInspector.inspectExecutable(data: fat)
        XCTAssertEqual(result.arm64Slices.map(\.cpuSubtype), [0, 2])
    }

    func testReadsExecutableArm64BuildUUID() throws {
        let data = makeMachO(cpu: 0x0100000c, fileType: 2, installName: nil, dependencies: [])
        let result = try MachOFrameworkInspector.inspectExecutable(data: data)
        XCTAssertEqual(result.arm64BuildUUIDs, ["00010203-0405-0607-0809-0A0B0C0D0E0F"])
    }

    func testReadsArm64BuildUUID() throws {
        let data = makeMachO(cpu: 0x0100000c, installName: "@rpath/Example.framework/Example", dependencies: [])
        let result = try MachOFrameworkInspector.inspect(data: data)
        XCTAssertEqual(result.arm64BuildUUIDs, ["00010203-0405-0607-0809-0A0B0C0D0E0F"])
    }

    func testRejectsMalformedUUIDLoadCommand() {
        var data = makeMachO(cpu: 0x0100000c, installName: "@rpath/Example.framework/Example", dependencies: [])
        data[36] = 16 // LC_UUID must be exactly 24 bytes.
        XCTAssertThrowsError(try MachOFrameworkInspector.inspect(data: data)) { error in
            XCTAssertEqual(error as? MachOInspectionError, .invalidLoadCommand)
        }
    }

    func testReadsArm64FrameworkInstallNameAndDependencies() throws {
        let data = makeMachO(cpu: 0x0100000c, installName: "@rpath/Example.framework/Example", dependencies: ["/System/Library/Frameworks/Foundation.framework/Foundation"], exportsModEntry: true)
        let result = try MachOFrameworkInspector.inspect(data: data)
        XCTAssertEqual(result.architectures, ["arm64"])
        XCTAssertEqual(result.arm64.installName, "@rpath/Example.framework/Example")
        XCTAssertEqual(result.arm64.dependencies, ["/System/Library/Frameworks/Foundation.framework/Foundation"])
    }

    func testRequiresExportedModEntrySymbol() throws {
        let data = makeMachO(cpu: 0x0100000c, installName: "@rpath/X.framework/X", dependencies: [], exportsModEntry: true)
        let result = try MachOFrameworkInspector.inspect(data: data, requiringExportedSymbol: "BIModGetRegistration")
        XCTAssertTrue(result.arm64.exportedSymbols.contains("_BIModGetRegistration"))
    }

    func testFindsEntrySymbolInDyldExportTrieWhenSymbolTableIsStripped() throws {
        let data = makeMachO(cpu: 0x0100000c, installName: "@rpath/X.framework/X", dependencies: [], exportsModEntryViaTrie: true)
        let result = try MachOFrameworkInspector.inspect(data: data, requiringExportedSymbol: "BIModGetRegistration")
        XCTAssertTrue(result.arm64.exportedSymbols.contains("_BIModGetRegistration"))
    }

    func testFindsEntrySymbolInDyldInfoOnlyExportTrie() throws {
        let data = makeMachO(cpu: 0x0100000c, installName: "@rpath/X.framework/X", dependencies: [], exportsModEntryViaTrie: true, usesDyldInfoOnly: true)
        let result = try MachOFrameworkInspector.inspect(data: data, requiringExportedSymbol: "BIModGetRegistration")
        XCTAssertTrue(result.arm64.exportedSymbols.contains("_BIModGetRegistration"))
    }

    func testRejectsMissingExportedModEntrySymbol() {
        let data = makeMachO(cpu: 0x0100000c, installName: "@rpath/X.framework/X", dependencies: [])
        XCTAssertThrowsError(try MachOFrameworkInspector.inspect(data: data, requiringExportedSymbol: "BIModGetRegistration")) { error in
            XCTAssertEqual(error as? MachOInspectionError, .exportedSymbolMissing("BIModGetRegistration"))
        }
    }

    func testRejectsNonDylibMachO() {
        let data = makeMachO(cpu: 0x0100000c, fileType: 2, installName: nil, dependencies: [])
        XCTAssertThrowsError(try MachOFrameworkInspector.inspect(data: data)) { error in
            XCTAssertEqual(error as? MachOInspectionError, .notDynamicLibrary)
        }
    }

    func testRejectsMissingArm64() {
        let data = makeMachO(cpu: 0x01000007, installName: "@rpath/X.framework/X", dependencies: [])
        XCTAssertThrowsError(try MachOFrameworkInspector.inspect(data: data)) { error in
            XCTAssertEqual(error as? MachOInspectionError, .arm64SliceMissing)
        }
    }

    func testRejectsTruncatedLoadCommand() {
        var data = makeMachO(cpu: 0x0100000c, installName: nil, dependencies: ["/System/Library/Frameworks/Foundation.framework/Foundation"])
        data[36] = 0xff
        XCTAssertThrowsError(try MachOFrameworkInspector.inspect(data: data))
    }

    func testReadsFat32Arm64Slice() throws {
        let thin = makeMachO(cpu: 0x0100000c, installName: "@rpath/X.framework/X", dependencies: [])
        let fat = makeFat(thin: thin, cpu: 0x0100000c, is64: false)
        let result = try MachOFrameworkInspector.inspect(data: fat)
        XCTAssertEqual(result.architectures, ["arm64"])
    }

    func testReadsFat64Arm64Slice() throws {
        let thin = makeMachO(cpu: 0x0100000c, installName: "@rpath/X.framework/X", dependencies: [])
        let fat = makeFat(thin: thin, cpu: 0x0100000c, is64: true)
        let result = try MachOFrameworkInspector.inspect(data: fat)
        XCTAssertEqual(result.architectures, ["arm64"])
    }

    func testRejectsFatArchitectureTableMismatch() {
        let thin = makeMachO(cpu: 0x0100000c, installName: "@rpath/X.framework/X", dependencies: [])
        let fat = makeFat(thin: thin, cpu: 0x01000007, is64: false)
        XCTAssertThrowsError(try MachOFrameworkInspector.inspect(data: fat)) { error in
            XCTAssertEqual(error as? MachOInspectionError, .fatArchitectureMismatch)
        }
    }

    func testRejectsFatSliceOverlappingHeader() {
        let thin = makeMachO(cpu: 0x0100000c, installName: "@rpath/X.framework/X", dependencies: [])
        var fat = makeFat(thin: thin, cpu: 0x0100000c, is64: false)
        fat[16] = 0
        fat[17] = 0
        fat[18] = 0
        fat[19] = 0
        XCTAssertThrowsError(try MachOFrameworkInspector.inspect(data: fat))
    }

    func testAllowsDistinctArm64FatSubtypes() throws {
        let first = makeMachO(cpu: 0x0100000c, cpuSubtype: 0, installName: "@rpath/X.framework/X", dependencies: [], exportsModEntry: true)
        let second = makeMachO(cpu: 0x0100000c, cpuSubtype: 2, installName: "@rpath/X.framework/X", dependencies: [], exportsModEntry: true)
        let fat = makeFat(slices: [(first, 0x0100000c, 0), (second, 0x0100000c, 2)], is64: false)
        let result = try MachOFrameworkInspector.inspect(data: fat, requiringExportedSymbol: "BIModGetRegistration")
        XCTAssertEqual(result.architectures, ["arm64"])
        XCTAssertEqual(result.arm64Slices.map(\.cpuSubtype), [0, 2])
        XCTAssertEqual(result.arm64Slices.map(\.buildUUID), ["00010203-0405-0607-0809-0A0B0C0D0E0F", "00010203-0405-0607-0809-0A0B0C0D0E0F"])
        XCTAssertTrue(result.arm64.exportedSymbols.contains("_BIModGetRegistration"))
    }

    func testRejectsDuplicateFatArchitecturePair() {
        let first = makeMachO(cpu: 0x0100000c, installName: "@rpath/X.framework/X", dependencies: [])
        let second = makeMachO(cpu: 0x0100000c, installName: "@rpath/X.framework/X", dependencies: [])
        let fat = makeFat(slices: [(first, 0x0100000c, 0), (second, 0x0100000c, 0)], is64: false)
        XCTAssertThrowsError(try MachOFrameworkInspector.inspect(data: fat)) { error in
            XCTAssertEqual(error as? MachOInspectionError, .malformedFatHeader)
        }
    }

    func testRejectsFatCPUSubtypeMismatch() {
        let thin = makeMachO(cpu: 0x0100000c, cpuSubtype: 2, installName: "@rpath/X.framework/X", dependencies: [])
        let fat = makeFat(thin: thin, cpu: 0x0100000c, is64: false)
        XCTAssertThrowsError(try MachOFrameworkInspector.inspect(data: fat)) { error in
            XCTAssertEqual(error as? MachOInspectionError, .fatArchitectureMismatch)
        }
    }

    func testRejectsOverlappingFatSlices() {
        let first = makeMachO(cpu: 0x0100000c, installName: "@rpath/X.framework/X", dependencies: [])
        let second = makeMachO(cpu: 0x01000007, installName: "@rpath/X.framework/X", dependencies: [])
        let fat = makeFat(slices: [(first, 0x0100000c, 0), (second, 0x01000007, 0)], is64: false, overlapSecondSlice: true)
        XCTAssertThrowsError(try MachOFrameworkInspector.inspect(data: fat)) { error in
            XCTAssertEqual(error as? MachOInspectionError, .malformedFatHeader)
        }
    }

    func testRejectsNonzeroFat64ReservedField() {
        let thin = makeMachO(cpu: 0x0100000c, installName: "@rpath/X.framework/X", dependencies: [])
        let fat = makeFat(slices: [(thin, 0x0100000c, 0)], is64: true, reservedValue: 1)
        XCTAssertThrowsError(try MachOFrameworkInspector.inspect(data: fat)) { error in
            XCTAssertEqual(error as? MachOInspectionError, .malformedFatHeader)
        }
    }

    func testRequiresRegistrationExportInEveryArm64Subtype() {
        let first = makeMachO(cpu: 0x0100000c, cpuSubtype: 0, installName: "@rpath/X.framework/X", dependencies: [], exportsModEntry: true)
        let second = makeMachO(cpu: 0x0100000c, cpuSubtype: 2, installName: "@rpath/X.framework/X", dependencies: [])
        let fat = makeFat(slices: [(first, 0x0100000c, 0), (second, 0x0100000c, 2)], is64: false)
        XCTAssertThrowsError(try MachOFrameworkInspector.inspect(data: fat, requiringExportedSymbol: "BIModGetRegistration")) { error in
            XCTAssertEqual(error as? MachOInspectionError, .exportedSymbolMissing("BIModGetRegistration"))
        }
    }

    func testRejectsDifferentDependenciesAcrossArm64Subtypes() {
        let first = makeMachO(cpu: 0x0100000c, cpuSubtype: 0, installName: "@rpath/X.framework/X", dependencies: [])
        let second = makeMachO(cpu: 0x0100000c, cpuSubtype: 2, installName: "@rpath/X.framework/X", dependencies: ["/System/Library/Frameworks/Foundation.framework/Foundation"])
        let fat = makeFat(slices: [(first, 0x0100000c, 0), (second, 0x0100000c, 2)], is64: false)
        XCTAssertThrowsError(try MachOFrameworkInspector.inspect(data: fat)) { error in
            XCTAssertEqual(error as? MachOInspectionError, .fatArchitectureMismatch)
        }
    }


    func testReadsMainExecutableExportedSymbolsFromSymbolTable() throws {
        let data = makeMachO(
            cpu: 0x0100000c, fileType: 2, installName: nil,
            dependencies: [], exportsModEntry: true
        )
        let symbols = try MachOFrameworkInspector.inspectExecutableExports(data: data)
        XCTAssertTrue(symbols.contains("_BIModGetRegistration"))
    }

    func testReadsMainExecutableExportedSymbolsFromDyldTrie() throws {
        let data = makeMachO(
            cpu: 0x0100000c, fileType: 2, installName: nil,
            dependencies: [], exportsModEntryViaTrie: true
        )
        let symbols = try MachOFrameworkInspector.inspectExecutableExports(data: data)
        XCTAssertTrue(symbols.contains("_BIModGetRegistration"))
    }

    func testExecutableExportsAreIntersectedAcrossArm64Subtypes() throws {
        let first = makeMachO(
            cpu: 0x0100000c, cpuSubtype: 0, fileType: 2, installName: nil,
            dependencies: [], exportsModEntry: true
        )
        let second = makeMachO(
            cpu: 0x0100000c, cpuSubtype: 2, fileType: 2, installName: nil,
            dependencies: []
        )
        let fat = makeFat(slices: [(first, 0x0100000c, 0), (second, 0x0100000c, 2)], is64: false)
        let symbols = try MachOFrameworkInspector.inspectExecutableExports(data: fat)
        XCTAssertFalse(symbols.contains("_BIModGetRegistration"))
    }

    func testExecutableExportInspectorRejectsDylibInput() {
        let data = makeMachO(
            cpu: 0x0100000c, fileType: 6,
            installName: "@rpath/X.framework/X", dependencies: []
        )
        XCTAssertThrowsError(try MachOFrameworkInspector.inspectExecutableExports(data: data)) { error in
            XCTAssertEqual(error as? MachOInspectionError, .notExecutable)
        }
    }

    func testInspectsArm64MainExecutable() throws {
        let result = try MachOFrameworkInspector.inspectExecutable(data: makeExecutable(cpu: 0x0100000c))
        XCTAssertEqual(result.architectures, ["arm64"])
    }

    func testReadsExecutableDependenciesRunPathsAndSignaturePresence() throws {
        let result = try MachOFrameworkInspector.inspectExecutable(data: makeExecutableWithMetadata())
        XCTAssertEqual(result.arm64Dependencies, ["@rpath/Example.framework/Example"])
        XCTAssertEqual(result.arm64RunPaths, ["@executable_path/Frameworks"])
        XCTAssertTrue(result.hasCodeSignature)
    }

    func testInspectsAllArm64ExecutableSubtypes() throws {
        let first = makeExecutableWithMetadata(cpuSubtype: 0)
        let second = makeExecutableWithMetadata(cpuSubtype: 2)
        let fat = makeFat(slices: [(first, 0x0100000c, 0), (second, 0x0100000c, 2)], is64: false)
        let result = try MachOFrameworkInspector.inspectExecutable(data: fat)
        XCTAssertEqual(result.architectures, ["arm64"])
        XCTAssertEqual(result.arm64Dependencies, ["@rpath/Example.framework/Example"])
        XCTAssertEqual(result.arm64RunPaths, ["@executable_path/Frameworks"])
        XCTAssertTrue(result.hasCodeSignature)
    }

    func testRejectsDifferentExecutableDependenciesAcrossArm64Subtypes() {
        let first = makeExecutableWithMetadata(cpuSubtype: 0)
        let second = makeExecutable(cpu: 0x0100000c, cpuSubtype: 2)
        let fat = makeFat(slices: [(first, 0x0100000c, 0), (second, 0x0100000c, 2)], is64: false)
        XCTAssertThrowsError(try MachOFrameworkInspector.inspectExecutable(data: fat)) { error in
            XCTAssertEqual(error as? MachOInspectionError, .fatArchitectureMismatch)
        }
    }

    func testRejectsDylibAsIPAExecutable() {
        XCTAssertThrowsError(try MachOFrameworkInspector.inspectExecutable(data: makeExecutable(cpu: 0x0100000c, fileType: 6))) { error in
            XCTAssertEqual(error as? MachOInspectionError, .notExecutable)
        }
    }

    func testRejectsMalformedLoadCommandsInIPAExecutable() {
        var data = makeExecutable(cpu: 0x0100000c)
        data[16] = 1
        XCTAssertThrowsError(try MachOFrameworkInspector.inspectExecutable(data: data)) { error in
            XCTAssertEqual(error as? MachOInspectionError, .invalidLoadCommand)
        }
    }

    func testRejectsIPAExecutableWithoutArm64() {
        XCTAssertThrowsError(try MachOFrameworkInspector.inspectExecutable(data: makeExecutable(cpu: 0x01000007))) { error in
            XCTAssertEqual(error as? MachOInspectionError, .arm64SliceMissing)
        }
    }

    private func makeExecutableWithMetadata(cpuSubtype: UInt32 = 0) -> Data {
        var commands = Data()
        commands.append(dylibCommand(cmd: 0x0c, name: "@rpath/Example.framework/Example"))
        commands.append(rpathCommand("@executable_path/Frameworks"))
        let signatureOffset = UInt32(32 + commands.count + 16)
        appendLE32(0x1d, to: &commands)
        appendLE32(16, to: &commands)
        appendLE32(signatureOffset, to: &commands)
        appendLE32(4, to: &commands)

        var data = Data()
        appendLE32(0xfeedfacf, to: &data)
        appendLE32(0x0100000c, to: &data)
        appendLE32(cpuSubtype, to: &data)
        appendLE32(2, to: &data)
        appendLE32(3, to: &data)
        appendLE32(UInt32(commands.count), to: &data)
        appendLE32(0, to: &data)
        appendLE32(0, to: &data)
        data.append(commands)
        data.append(contentsOf: [1, 2, 3, 4])
        return data
    }

    private func rpathCommand(_ path: String) -> Data {
        var string = Data(path.utf8)
        string.append(0)
        let size = (12 + string.count + 7) & ~7
        var data = Data()
        appendLE32(0x8000001c, to: &data)
        appendLE32(UInt32(size), to: &data)
        appendLE32(12, to: &data)
        data.append(string)
        while data.count < size { data.append(0) }
        return data
    }

    private func makeExecutable(cpu: UInt32, cpuSubtype: UInt32 = 0, fileType: UInt32 = 2) -> Data {
        var data = Data()
        appendLE32(0xfeedfacf, to: &data)
        appendLE32(cpu, to: &data)
        appendLE32(cpuSubtype, to: &data)
        appendLE32(fileType, to: &data)
        appendLE32(0, to: &data)
        appendLE32(0, to: &data)
        appendLE32(0, to: &data)
        appendLE32(0, to: &data)
        return data
    }

    private func makeFat(thin: Data, cpu: UInt32, is64: Bool) -> Data {
        makeFat(slices: [(thin, cpu, 0)], is64: is64)
    }

    private func makeFat(
        slices: [(Data, UInt32, UInt32)],
        is64: Bool,
        overlapSecondSlice: Bool = false,
        reservedValue: UInt32 = 0
    ) -> Data {
        let entrySize = is64 ? 32 : 20
        let tableEnd = 8 + entrySize * slices.count
        let alignment: UInt32 = is64 ? 3 : 2
        let alignmentUnit = 1 << Int(alignment)
        var offsets: [Int] = []
        var nextOffset = (tableEnd + alignmentUnit - 1) & ~(alignmentUnit - 1)
        for index in slices.indices {
            if index == 1 && overlapSecondSlice {
                offsets.append(offsets[0])
            } else {
                offsets.append(nextOffset)
            }
            nextOffset = (offsets[index] + slices[index].0.count + alignmentUnit - 1) & ~(alignmentUnit - 1)
        }
        var data = Data()
        appendBE32(is64 ? 0xcafebabf : 0xcafebabe, to: &data)
        appendBE32(UInt32(slices.count), to: &data)
        for index in slices.indices {
            let (thin, cpu, subtype) = slices[index]
            appendBE32(cpu, to: &data)
            appendBE32(subtype, to: &data)
            if is64 {
                appendBE64(UInt64(offsets[index]), to: &data)
                appendBE64(UInt64(thin.count), to: &data)
                appendBE32(alignment, to: &data)
                appendBE32(reservedValue, to: &data)
            } else {
                appendBE32(UInt32(offsets[index]), to: &data)
                appendBE32(UInt32(thin.count), to: &data)
                appendBE32(alignment, to: &data)
            }
        }
        let totalSize = zip(offsets, slices).map { $0.0 + $0.1.0.count }.max() ?? data.count
        data.append(Data(repeating: 0, count: totalSize - data.count))
        for index in slices.indices {
            let start = offsets[index]
            let end = start + slices[index].0.count
            data.replaceSubrange(start..<end, with: slices[index].0)
        }
        return data
    }

    private func appendBE32(_ value: UInt32, to data: inout Data) {
        data.append(UInt8((value >> 24) & 0xff))
        data.append(UInt8((value >> 16) & 0xff))
        data.append(UInt8((value >> 8) & 0xff))
        data.append(UInt8(value & 0xff))
    }

    private func appendBE64(_ value: UInt64, to data: inout Data) {
        appendBE32(UInt32(value >> 32), to: &data)
        appendBE32(UInt32(value & 0xffffffff), to: &data)
    }

    private func makeMachO(
        cpu: UInt32,
        cpuSubtype: UInt32 = 0,
        fileType: UInt32 = 6,
        installName: String?,
        dependencies: [String],
        exportsModEntry: Bool = false,
        exportsModEntryViaTrie: Bool = false,
        usesDyldInfoOnly: Bool = false
    ) -> Data {
        var commands = Data()
        appendLE32(0x1b, to: &commands) // LC_UUID
        appendLE32(24, to: &commands)
        commands.append(contentsOf: (0...15).map { UInt8($0) })
        if let installName { commands.append(dylibCommand(cmd: 0x0d, name: installName)) }
        for dependency in dependencies { commands.append(dylibCommand(cmd: 0x0c, name: dependency)) }

        var symbolBytes = Data()
        var stringBytes = Data()
        var trieBytes = Data()
        if exportsModEntry {
            let symbolOffset = UInt32(32 + commands.count + 24)
            let stringsOffset = symbolOffset + 16
            stringBytes.append(0)
            stringBytes.append(Data("_BIModGetRegistration".utf8))
            stringBytes.append(0)
            appendLE32(1, to: &symbolBytes)
            symbolBytes.append(0x0f) // N_SECT | N_EXT
            symbolBytes.append(1)
            symbolBytes.append(contentsOf: [0, 0])
            appendLE32(0x1000, to: &symbolBytes)
            appendLE32(0, to: &symbolBytes)
            appendLE32(0x2, to: &commands)
            appendLE32(24, to: &commands)
            appendLE32(symbolOffset, to: &commands)
            appendLE32(1, to: &commands)
            appendLE32(stringsOffset, to: &commands)
            appendLE32(UInt32(stringBytes.count), to: &commands)
        }

        if exportsModEntryViaTrie {
            trieBytes.append(0) // root terminal size
            trieBytes.append(1) // one child
            trieBytes.append(Data("_BIModGetRegistration".utf8))
            trieBytes.append(0)
            trieBytes.append(UInt8(trieBytes.count + 1))
            trieBytes.append(2) // terminal payload size
            trieBytes.append(0) // regular export
            trieBytes.append(0) // address
            trieBytes.append(0) // no children
            if usesDyldInfoOnly {
                let trieOffset = UInt32(32 + commands.count + 48)
                appendLE32(0x80000022, to: &commands)
                appendLE32(48, to: &commands)
                for _ in 0..<8 { appendLE32(0, to: &commands) }
                appendLE32(trieOffset, to: &commands)
                appendLE32(UInt32(trieBytes.count), to: &commands)
            } else {
                let trieOffset = UInt32(32 + commands.count + 16)
                appendLE32(0x80000033, to: &commands)
                appendLE32(16, to: &commands)
                appendLE32(trieOffset, to: &commands)
                appendLE32(UInt32(trieBytes.count), to: &commands)
            }
        }

        var data = Data()
        appendLE32(0xfeedfacf, to: &data)
        appendLE32(cpu, to: &data)
        appendLE32(cpuSubtype, to: &data)
        appendLE32(fileType, to: &data)
        appendLE32(UInt32(1 + (installName == nil ? 0 : 1) + dependencies.count + (exportsModEntry ? 1 : 0) + (exportsModEntryViaTrie ? 1 : 0)), to: &data)
        appendLE32(UInt32(commands.count), to: &data)
        appendLE32(0, to: &data)
        appendLE32(0, to: &data)
        data.append(commands)
        data.append(symbolBytes)
        data.append(stringBytes)
        data.append(trieBytes)
        return data
    }

    private func dylibCommand(cmd: UInt32, name: String) -> Data {
        var string = Data(name.utf8)
        string.append(0)
        let commandSize = (24 + string.count + 7) & ~7
        var data = Data()
        appendLE32(cmd, to: &data)
        appendLE32(UInt32(commandSize), to: &data)
        appendLE32(24, to: &data)
        appendLE32(0, to: &data)
        appendLE32(0, to: &data)
        appendLE32(0, to: &data)
        data.append(string)
        while data.count < commandSize { data.append(0) }
        return data
    }

    private func appendLE32(_ value: UInt32, to data: inout Data) {
        data.append(UInt8(value & 0xff))
        data.append(UInt8((value >> 8) & 0xff))
        data.append(UInt8((value >> 16) & 0xff))
        data.append(UInt8((value >> 24) & 0xff))
    }
}
