import Foundation
import XCTest
@testable import BedrockModCore

final class MachOLoadCommandEditorTests: XCTestCase {
    private let bootstrapName = "@rpath/BedrockBootstrap.framework/BedrockBootstrap"

    func testInsertsLoadCommandIntoZeroHeaderPadding() throws {
        let input = makeExecutable(firstSectionOffset: 0x1000)
        let result = try MachOLoadCommandEditor.addDylibLoadCommand(to: input, installName: bootstrapName)
        XCTAssertTrue(result.inserted)
        XCTAssertTrue(result.requiresResign)
        XCTAssertFalse(result.invalidatedExistingCodeSignature)
        let inspection = try MachOFrameworkInspector.inspectExecutable(data: result.data)
        XCTAssertTrue(inspection.arm64Dependencies.contains(bootstrapName))
        XCTAssertEqual(readLE32(result.data, 16), 3)
        XCTAssertEqual(readLE32(result.data, 20), 192 + UInt32(commandSize(bootstrapName)))
    }

    func testPatchesFatBinarySliceWithoutChangingContainerSize() throws {
        let thin = makeExecutable(firstSectionOffset: 0x1000)
        var fat = Data()
        appendBE32(0xcafebabe, to: &fat)
        appendBE32(1, to: &fat)
        appendBE32(0x0100000c, to: &fat)
        appendBE32(0, to: &fat)
        appendBE32(32, to: &fat)
        appendBE32(UInt32(thin.count), to: &fat)
        appendBE32(2, to: &fat)
        fat.append(contentsOf: [0, 0, 0, 0])
        fat.append(thin)

        let result = try MachOLoadCommandEditor.addDylibLoadCommand(to: fat, installName: bootstrapName)
        XCTAssertEqual(result.data.count, fat.count)
        XCTAssertTrue(result.inserted)
        let inspection = try MachOFrameworkInspector.inspectExecutable(data: result.data)
        XCTAssertTrue(inspection.arm64Dependencies.contains(bootstrapName))
    }

    func testPatchesSameCPUTypeWithDistinctSubtypes() throws {
        let first = makeExecutable(firstSectionOffset: 0x1000)
        var second = first
        second[8] = 2
        var fat = Data()
        appendBE32(0xcafebabe, to: &fat)
        appendBE32(2, to: &fat)
        appendBE32(0x0100000c, to: &fat)
        appendBE32(0, to: &fat)
        appendBE32(48, to: &fat)
        appendBE32(UInt32(first.count), to: &fat)
        appendBE32(2, to: &fat)
        appendBE32(0x0100000c, to: &fat)
        appendBE32(2, to: &fat)
        appendBE32(UInt32(48 + first.count), to: &fat)
        appendBE32(UInt32(second.count), to: &fat)
        appendBE32(2, to: &fat)
        fat.append(first)
        fat.append(second)

        let result = try MachOLoadCommandEditor.addDylibLoadCommand(to: fat, installName: bootstrapName)
        XCTAssertTrue(result.inserted)
        XCTAssertTrue(result.requiresResign)
        XCTAssertEqual(result.data.count, fat.count)
    }

    func testRejectsDuplicateArchitectureSlices() {
        let thin = makeExecutable(firstSectionOffset: 0x1000)
        var fat = Data()
        appendBE32(0xcafebabe, to: &fat)
        appendBE32(2, to: &fat)
        for _ in 0..<2 {
            appendBE32(0x0100000c, to: &fat)
            appendBE32(0, to: &fat)
            appendBE32(UInt32(48 + (fat.count == 8 ? 0 : thin.count)), to: &fat)
            appendBE32(UInt32(thin.count), to: &fat)
            appendBE32(2, to: &fat)
        }
        fat.append(thin)
        fat.append(thin)
        XCTAssertThrowsError(try MachOLoadCommandEditor.addDylibLoadCommand(to: fat, installName: bootstrapName)) { error in
            XCTAssertEqual(error as? MachOLoadCommandEditError, .malformedUniversalBinary)
        }
    }

    func testSecondInsertionIsIdempotent() throws {
        let first = try MachOLoadCommandEditor.addDylibLoadCommand(
            to: makeExecutable(firstSectionOffset: 0x1000),
            installName: bootstrapName
        )
        let second = try MachOLoadCommandEditor.addDylibLoadCommand(to: first.data, installName: bootstrapName)
        XCTAssertFalse(second.inserted)
        XCTAssertFalse(second.requiresResign)
        XCTAssertEqual(second.data, first.data)
    }

    func testRejectsInsufficientHeaderPadding() throws {
        let longName = "@rpath/" + String(repeating: "a", count: 90) + ".framework/Bootstrap"
        XCTAssertThrowsError(try MachOLoadCommandEditor.addDylibLoadCommand(
            to: makeExecutable(firstSectionOffset: 0x100),
            installName: longName
        )) { error in
            XCTAssertEqual(error as? MachOLoadCommandEditError, .insufficientHeaderPadding)
        }
    }

    func testRejectsNonZeroHeaderPadding() throws {
        var input = makeExecutable(firstSectionOffset: 0x1000)
        input[230] = 0x7f
        XCTAssertThrowsError(try MachOLoadCommandEditor.addDylibLoadCommand(to: input, installName: bootstrapName)) { error in
            XCTAssertEqual(error as? MachOLoadCommandEditError, .nonZeroHeaderPadding)
        }
    }

    func testRejectsMissingFrameworkRunPath() throws {
        var input = makeExecutable(firstSectionOffset: 0x1000)
        let badPath = Data("@executable_path/Other".utf8) + Data([0])
        let padded = badPath + Data(repeating: 0, count: 28 - badPath.count)
        input.replaceSubrange(196..<224, with: padded)
        XCTAssertThrowsError(try MachOLoadCommandEditor.addDylibLoadCommand(to: input, installName: bootstrapName)) { error in
            XCTAssertEqual(error as? MachOLoadCommandEditError, .missingFrameworkRunPath)
        }
    }

    func testRejectsUnsafeInstallName() {
        XCTAssertThrowsError(try MachOLoadCommandEditor.addDylibLoadCommand(
            to: makeExecutable(firstSectionOffset: 0x1000),
            installName: "@rpath/../Bad.framework/Bad"
        ))
    }

    private func commandSize(_ name: String) -> Int {
        (24 + name.utf8.count + 1 + 7) & ~7
    }

    private func appendBE32(_ value: UInt32, to data: inout Data) {
        data.append(UInt8((value >> 24) & 0xff))
        data.append(UInt8((value >> 16) & 0xff))
        data.append(UInt8((value >> 8) & 0xff))
        data.append(UInt8(value & 0xff))
    }

    private func readLE32(_ data: Data, _ offset: Int) -> UInt32 {
        data[offset..<(offset + 4)].enumerated().reduce(UInt32(0)) {
            $0 | (UInt32($1.element) << (8 * $1.offset))
        }
    }

    private func makeExecutable(firstSectionOffset: Int) -> Data {
        var data = Data(repeating: 0, count: 0x1100)
        func put32(_ value: UInt32, _ offset: Int) {
            for index in 0..<4 { data[offset + index] = UInt8((value >> (8 * index)) & 0xff) }
        }
        func put64(_ value: UInt64, _ offset: Int) {
            for index in 0..<8 { data[offset + index] = UInt8((value >> (8 * index)) & 0xff) }
        }
        put32(0xfeedfacf, 0)
        put32(0x0100000c, 4)
        put32(2, 12)
        put32(2, 16)
        put32(192, 20)
        put32(0x19, 32)
        put32(152, 36)
        put64(0, 72)
        put64(UInt64(data.count), 80)
        put32(1, 96)
        put32(UInt32(firstSectionOffset), 152)
        put32(0x8000001c, 184)
        put32(40, 188)
        put32(12, 192)
        let runPath = Data("@executable_path/Frameworks".utf8) + Data([0])
        data.replaceSubrange(196..<(196 + runPath.count), with: runPath)
        return data
    }
}
