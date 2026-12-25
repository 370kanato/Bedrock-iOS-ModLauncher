import XCTest
@testable import BedrockModCore

final class MachOFrameworkInspectorTests: XCTestCase {
    func testReadsArm64FrameworkInstallNameAndDependencies() throws {
        let data = makeMachO(cpu: 0x0100000c, installName: "@rpath/Example.framework/Example", dependencies: ["/System/Library/Frameworks/Foundation.framework/Foundation"])
        let result = try MachOFrameworkInspector.inspect(data: data)
        XCTAssertEqual(result.architectures, ["arm64"])
        XCTAssertEqual(result.arm64.installName, "@rpath/Example.framework/Example")
        XCTAssertEqual(result.arm64.dependencies, ["/System/Library/Frameworks/Foundation.framework/Foundation"])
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

    private func makeMachO(cpu: UInt32, fileType: UInt32 = 6, installName: String?, dependencies: [String]) -> Data {
        var commands = Data()
        if let installName { commands.append(dylibCommand(cmd: 0x0d, name: installName)) }
        for dependency in dependencies { commands.append(dylibCommand(cmd: 0x0c, name: dependency)) }
        var data = Data()
        appendLE32(0xfeedfacf, to: &data)
        appendLE32(cpu, to: &data)
        appendLE32(0, to: &data)
        appendLE32(fileType, to: &data)
        appendLE32(UInt32((installName == nil ? 0 : 1) + dependencies.count), to: &data)
        appendLE32(UInt32(commands.count), to: &data)
        appendLE32(0, to: &data)
        appendLE32(0, to: &data)
        data.append(commands)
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
