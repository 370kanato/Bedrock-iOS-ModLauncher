import Foundation

public enum ModActivationOrderCodecError: Error, Equatable {
    case tooLarge
    case tooManyMODs
    case invalidUTF8
    case embeddedNUL
    case invalidMODID(String)
    case duplicateMODID(String)
    case lineTooLong
}

/// Encodes the exact bounded line format consumed by the native C Bootstrap.
/// Empty data is a valid explicit "disable all" selection.
public enum ModActivationOrderCodec {
    public static let maximumBytes = 8 * 1024
    public static let maximumMODs = 32
    private static let idExpression = try! NSRegularExpression(
        pattern: "^[a-z0-9]+([.-][a-z0-9]+)+$"
    )

    public static func encode(dependencyFirstIDs: [String]) throws -> Data {
        guard dependencyFirstIDs.count <= maximumMODs else {
            throw ModActivationOrderCodecError.tooManyMODs
        }
        var seen = Set<String>()
        for id in dependencyFirstIDs {
            try validate(id)
            guard seen.insert(id).inserted else {
                throw ModActivationOrderCodecError.duplicateMODID(id)
            }
        }
        let text = dependencyFirstIDs.isEmpty
            ? ""
            : dependencyFirstIDs.joined(separator: "\n") + "\n"
        let data = Data(text.utf8)
        guard data.count <= maximumBytes else {
            throw ModActivationOrderCodecError.tooLarge
        }
        return data
    }

    public static func decode(_ data: Data) throws -> [String] {
        guard data.count <= maximumBytes else {
            throw ModActivationOrderCodecError.tooLarge
        }
        guard !data.contains(0) else {
            throw ModActivationOrderCodecError.embeddedNUL
        }
        guard let text = String(data: data, encoding: .utf8) else {
            throw ModActivationOrderCodecError.invalidUTF8
        }

        // Swift treats CRLF as one extended grapheme cluster, so normalize
        // it before splitting on LF to match the byte-oriented C parser.
        let normalizedText = text.replacingOccurrences(of: "\r\n", with: "\n")
        var result: [String] = []
        var seen = Set<String>()
        for rawLine in normalizedText.split(separator: "\n", omittingEmptySubsequences: false) {
            var line = String(rawLine)
            if line.hasSuffix("\r") { line.removeLast() }
            if line.isEmpty { continue }
            guard line.utf8.count < 256 else {
                throw ModActivationOrderCodecError.lineTooLong
            }
            try validate(line)
            guard seen.insert(line).inserted else {
                throw ModActivationOrderCodecError.duplicateMODID(line)
            }
            result.append(line)
            guard result.count <= maximumMODs else {
                throw ModActivationOrderCodecError.tooManyMODs
            }
        }
        return result
    }

    private static func validate(_ id: String) throws {
        let range = NSRange(id.startIndex..<id.endIndex, in: id)
        guard id.utf8.count <= 128,
              idExpression.firstMatch(in: id, range: range)?.range == range else {
            throw ModActivationOrderCodecError.invalidMODID(id)
        }
    }
}
