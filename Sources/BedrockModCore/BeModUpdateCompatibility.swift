import Foundation

/// Semantic Versioning 2.0.0 value used by the update and compatibility planners.
/// Build metadata is retained for display but does not affect precedence.
public struct BeModVersion: Hashable, Comparable, Sendable, CustomStringConvertible {
    public let major: UInt64
    public let minor: UInt64
    public let patch: UInt64
    public let prerelease: [String]
    public let buildMetadata: [String]

    public var description: String {
        var value = "\(major).\(minor).\(patch)"
        if !prerelease.isEmpty { value += "-" + prerelease.joined(separator: ".") }
        if !buildMetadata.isEmpty { value += "+" + buildMetadata.joined(separator: ".") }
        return value
    }

    public init?(_ rawValue: String) {
        guard !rawValue.isEmpty, rawValue == rawValue.trimmingCharacters(in: .whitespacesAndNewlines) else { return nil }
        let buildParts = rawValue.split(separator: "+", omittingEmptySubsequences: false)
        guard buildParts.count <= 2 else { return nil }
        let beforeBuild = String(buildParts[0])
        let metadata = buildParts.count == 2 ? String(buildParts[1]) : nil
        if let metadata, !Self.validIdentifiers(metadata, numericLeadingZeroForbidden: false) { return nil }

        let prereleaseParts = beforeBuild.split(separator: "-", maxSplits: 1, omittingEmptySubsequences: false)
        guard let core = prereleaseParts.first else { return nil }
        let coreParts = core.split(separator: ".", omittingEmptySubsequences: false)
        guard coreParts.count == 3,
              coreParts.allSatisfy({ Self.validNumericCore(String($0)) }),
              let major = UInt64(coreParts[0]),
              let minor = UInt64(coreParts[1]),
              let patch = UInt64(coreParts[2]) else { return nil }

        let pre = prereleaseParts.count == 2 ? String(prereleaseParts[1]) : nil
        if let pre, !Self.validIdentifiers(pre, numericLeadingZeroForbidden: true) { return nil }

        self.major = major
        self.minor = minor
        self.patch = patch
        self.prerelease = pre.map { $0.split(separator: ".").map(String.init) } ?? []
        self.buildMetadata = metadata.map { $0.split(separator: ".").map(String.init) } ?? []
    }

    public static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.major == rhs.major && lhs.minor == rhs.minor && lhs.patch == rhs.patch &&
        lhs.prerelease == rhs.prerelease
    }

    public func hash(into hasher: inout Hasher) {
        hasher.combine(major)
        hasher.combine(minor)
        hasher.combine(patch)
        hasher.combine(prerelease)
    }

    public static func < (lhs: Self, rhs: Self) -> Bool {
        if lhs.major != rhs.major { return lhs.major < rhs.major }
        if lhs.minor != rhs.minor { return lhs.minor < rhs.minor }
        if lhs.patch != rhs.patch { return lhs.patch < rhs.patch }
        if lhs.prerelease.isEmpty { return false }
        if rhs.prerelease.isEmpty { return true }

        for index in 0..<min(lhs.prerelease.count, rhs.prerelease.count) {
            let left = lhs.prerelease[index]
            let right = rhs.prerelease[index]
            if left == right { continue }
            let leftNumeric = left.allSatisfy(\.isNumber)
            let rightNumeric = right.allSatisfy(\.isNumber)
            if leftNumeric && rightNumeric {
                if left.count != right.count { return left.count < right.count }
                return left < right
            }
            if leftNumeric != rightNumeric { return leftNumeric }
            return left < right
        }
        return lhs.prerelease.count < rhs.prerelease.count
    }

    private static func validNumericCore(_ value: String) -> Bool {
        guard !value.isEmpty, value.allSatisfy(\.isNumber) else { return false }
        return value == "0" || !value.hasPrefix("0")
    }

    private static func validIdentifiers(_ value: String, numericLeadingZeroForbidden: Bool) -> Bool {
        let identifiers = value.split(separator: ".", omittingEmptySubsequences: false)
        guard !identifiers.isEmpty else { return false }
        return identifiers.allSatisfy { part in
            guard !part.isEmpty,
                  part.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-") }) else { return false }
            let string = String(part)
            if numericLeadingZeroForbidden && string.allSatisfy(\.isNumber) && string.count > 1 && string.hasPrefix("0") {
                return false
            }
            return true
        }
    }
}

public enum BeModVersionRequirementError: Error, Equatable, CustomStringConvertible {
    case invalidExpression(String)

    public var description: String {
        switch self {
        case .invalidExpression(let value): return "Invalid version requirement: \(value)"
        }
    }
}

/// A deterministic requirement expression. Supported clauses: exact, >, >=, <, <=, ^, ~.
/// Multiple clauses are comma-separated and all must match.
public struct BeModVersionRequirement: Sendable {
    private enum OperatorKind: Sendable { case equal, greater, greaterOrEqual, less, lessOrEqual, caret, tilde }
    private struct Clause: Sendable {
        let operation: OperatorKind
        let version: BeModVersion
    }
    private let clauses: [Clause]

    public init(_ expression: String) throws {
        let parts = expression.split(separator: ",", omittingEmptySubsequences: false)
        guard !parts.isEmpty else { throw BeModVersionRequirementError.invalidExpression(expression) }
        var parsed: [Clause] = []
        for part in parts {
            let raw = part.trimmingCharacters(in: .whitespaces)
            let operation: OperatorKind
            let versionText: String
            if raw.hasPrefix(">=") { operation = .greaterOrEqual; versionText = String(raw.dropFirst(2)) }
            else if raw.hasPrefix("<=") { operation = .lessOrEqual; versionText = String(raw.dropFirst(2)) }
            else if raw.hasPrefix(">") { operation = .greater; versionText = String(raw.dropFirst()) }
            else if raw.hasPrefix("<") { operation = .less; versionText = String(raw.dropFirst()) }
            else if raw.hasPrefix("^") { operation = .caret; versionText = String(raw.dropFirst()) }
            else if raw.hasPrefix("~") { operation = .tilde; versionText = String(raw.dropFirst()) }
            else { operation = .equal; versionText = raw }
            guard let version = BeModVersion(versionText.trimmingCharacters(in: .whitespaces)) else {
                throw BeModVersionRequirementError.invalidExpression(expression)
            }
            parsed.append(Clause(operation: operation, version: version))
        }
        clauses = parsed
    }

    public func contains(_ candidate: BeModVersion) -> Bool {
        clauses.allSatisfy { clause in
            let v = clause.version
            switch clause.operation {
            case .equal: return candidate == v
            case .greater: return candidate > v
            case .greaterOrEqual: return candidate >= v
            case .less: return candidate < v
            case .lessOrEqual: return candidate <= v
            case .caret:
                if v.major > 0 { return candidate.major == v.major && candidate >= v }
                if v.minor > 0 { return candidate.major == 0 && candidate.minor == v.minor && candidate >= v }
                return candidate.major == 0 && candidate.minor == 0 && candidate.patch == v.patch && candidate >= v
            case .tilde:
                return candidate.major == v.major && candidate.minor == v.minor && candidate >= v
            }
        }
    }
}

public struct BeModCompatibilityContext: Sendable {
    public let hostVersion: BeModVersion
    public let apiVersion: BeModVersion
    public let minecraftBuild: String

    public init(hostVersion: BeModVersion, apiVersion: BeModVersion, minecraftBuild: String) {
        self.hostVersion = hostVersion
        self.apiVersion = apiVersion
        self.minecraftBuild = minecraftBuild
    }
}

public struct BeModUpdateCandidate: Sendable {
    public let componentID: String
    public let version: BeModVersion
    public let minimumHostVersion: BeModVersion?
    public let maximumHostVersion: BeModVersion?
    public let requiredAPIVersion: BeModVersion?
    /// Empty means the candidate supports every Minecraft build.
    public let supportedMinecraftBuilds: Set<String>

    public init(
        componentID: String,
        version: BeModVersion,
        minimumHostVersion: BeModVersion? = nil,
        maximumHostVersion: BeModVersion? = nil,
        requiredAPIVersion: BeModVersion? = nil,
        supportedMinecraftBuilds: Set<String> = []
    ) {
        self.componentID = componentID
        self.version = version
        self.minimumHostVersion = minimumHostVersion
        self.maximumHostVersion = maximumHostVersion
        self.requiredAPIVersion = requiredAPIVersion
        self.supportedMinecraftBuilds = supportedMinecraftBuilds
    }
}

public enum BeModCompatibilityFailure: Equatable, Sendable {
    case hostTooOld(required: String, actual: String)
    case hostTooNew(maximum: String, actual: String)
    case apiTooOld(required: String, actual: String)
    case unsupportedMinecraftBuild(String)
}

/// Pure compatibility decision. It performs no downloads, file writes, or activation.
public enum BeModUpdateCompatibilityPlanner {
    public static func failures(
        for candidate: BeModUpdateCandidate,
        in context: BeModCompatibilityContext
    ) -> [BeModCompatibilityFailure] {
        var failures: [BeModCompatibilityFailure] = []
        if let minimum = candidate.minimumHostVersion, context.hostVersion < minimum {
            failures.append(.hostTooOld(required: minimum.description, actual: context.hostVersion.description))
        }
        if let maximum = candidate.maximumHostVersion, context.hostVersion > maximum {
            failures.append(.hostTooNew(maximum: maximum.description, actual: context.hostVersion.description))
        }
        if let requiredAPI = candidate.requiredAPIVersion, context.apiVersion < requiredAPI {
            failures.append(.apiTooOld(required: requiredAPI.description, actual: context.apiVersion.description))
        }
        if !candidate.supportedMinecraftBuilds.isEmpty &&
            !candidate.supportedMinecraftBuilds.contains(context.minecraftBuild) {
            failures.append(.unsupportedMinecraftBuild(context.minecraftBuild))
        }
        return failures
    }

    public static func isCompatible(
        _ candidate: BeModUpdateCandidate,
        in context: BeModCompatibilityContext
    ) -> Bool {
        failures(for: candidate, in: context).isEmpty
    }
}
