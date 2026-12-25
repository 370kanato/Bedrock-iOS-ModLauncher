import Foundation

public enum ModResolutionError: Error, Equatable, CustomStringConvertible {
    case missingMod(String)
    case invalidManifestID(expected: String, actual: String)
    case invalidVersion(modID: String, value: String)
    case missingDependency(modID: String, dependencyID: String)
    case incompatibleDependency(modID: String, dependencyID: String, required: String, actual: String)
    case dependencyCycle([String])
    case conflict(String, String)

    public var description: String {
        switch self {
        case .missingMod(let id): return "Enabled MOD not found: \(id)"
        case .invalidManifestID(let expected, let actual): return "Manifest key \(expected) does not match ID \(actual)"
        case .invalidVersion(let id, let value): return "Invalid semantic version for \(id): \(value)"
        case .missingDependency(let id, let dependency): return "\(id) requires missing dependency \(dependency)"
        case .incompatibleDependency(let id, let dependency, let required, let actual):
            return "\(id) requires \(dependency) \(required), found \(actual)"
        case .dependencyCycle(let path): return "Dependency cycle: \(path.joined(separator: " -> "))"
        case .conflict(let first, let second): return "Conflicting MODs: \(first) and \(second)"
        }
    }
}

private struct SemanticVersion: Comparable {
    let major: Int
    let minor: Int
    let patch: Int

    init?(_ string: String) {
        let parts = string.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 3,
              parts.allSatisfy({ !$0.isEmpty && $0.allSatisfy(\.isNumber) }),
              let major = Int(parts[0]), let minor = Int(parts[1]), let patch = Int(parts[2]) else {
            return nil
        }
        self.major = major
        self.minor = minor
        self.patch = patch
    }

    static func < (lhs: Self, rhs: Self) -> Bool {
        (lhs.major, lhs.minor, lhs.patch) < (rhs.major, rhs.minor, rhs.patch)
    }
}

private struct VersionRequirement {
    let clauses: [(operator: String, version: SemanticVersion)]

    init?(_ expression: String) {
        let rawClauses = expression.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
        guard !rawClauses.isEmpty else { return nil }
        var parsed: [(String, SemanticVersion)] = []
        for raw in rawClauses {
            let op: String
            let value: String
            if raw.hasPrefix(">=") || raw.hasPrefix("<=") {
                op = String(raw.prefix(2)); value = String(raw.dropFirst(2))
            } else if raw.hasPrefix(">") || raw.hasPrefix("<") || raw.hasPrefix("^") || raw.hasPrefix("~") {
                op = String(raw.prefix(1)); value = String(raw.dropFirst())
            } else {
                op = "="; value = raw
            }
            guard let version = SemanticVersion(value.trimmingCharacters(in: .whitespaces)) else { return nil }
            parsed.append((op, version))
        }
        clauses = parsed
    }

    func contains(_ candidate: SemanticVersion) -> Bool {
        clauses.allSatisfy { clause in
            let v = clause.version
            switch clause.operator {
            case "=": return candidate == v
            case ">": return candidate > v
            case ">=": return candidate >= v
            case "<": return candidate < v
            case "<=": return candidate <= v
            case "^":
                let upper: SemanticVersion
                if v.major > 0 {
                    upper = SemanticVersion("\(v.major + 1).0.0")!
                } else if v.minor > 0 {
                    upper = SemanticVersion("0.\(v.minor + 1).0")!
                } else {
                    upper = SemanticVersion("0.0.\(v.patch + 1)")!
                }
                return candidate >= v && candidate < upper
            case "~":
                let upper = SemanticVersion("\(v.major).\(v.minor + 1).0")!
                return candidate >= v && candidate < upper
            default: return false
            }
        }
    }
}

/// Deterministic dependency resolver. Dependencies are included automatically;
/// optional dependencies are included only when present in the supplied catalog.
/// Output is dependency-first and safe to reverse for teardown.
public enum ModDependencyResolver {
    public static func resolve(
        enabledModIDs: [String],
        manifests: [String: ModManifest]
    ) throws -> [ModManifest] {
        for (key, manifest) in manifests where key != manifest.id {
            throw ModResolutionError.invalidManifestID(expected: key, actual: manifest.id)
        }

        var selected = Set<String>()
        var ordered: [ModManifest] = []
        var visiting: [String] = []
        var visited = Set<String>()

        func visit(_ id: String) throws {
            if visited.contains(id) { return }
            if visiting.contains(id) {
                let start = visiting.firstIndex(of: id) ?? 0
                throw ModResolutionError.dependencyCycle(Array(visiting[start...]) + [id])
            }
            guard let manifest = manifests[id] else { throw ModResolutionError.missingMod(id) }
            guard SemanticVersion(manifest.version) != nil else {
                throw ModResolutionError.invalidVersion(modID: id, value: manifest.version)
            }

            visiting.append(id)
            for dependency in manifest.dependencies.sorted(by: { $0.id < $1.id }) {
                guard let dependencyManifest = manifests[dependency.id] else {
                    if dependency.optional { continue }
                    throw ModResolutionError.missingDependency(modID: id, dependencyID: dependency.id)
                }
                guard let requirement = VersionRequirement(dependency.version),
                      let dependencyVersion = SemanticVersion(dependencyManifest.version),
                      requirement.contains(dependencyVersion) else {
                    throw ModResolutionError.incompatibleDependency(
                        modID: id, dependencyID: dependency.id,
                        required: dependency.version, actual: dependencyManifest.version
                    )
                }
                try visit(dependency.id)
            }
            visiting.removeLast()
            visited.insert(id)
            selected.insert(id)
            ordered.append(manifest)
        }

        for id in enabledModIDs.sorted() { try visit(id) }

        for id in selected.sorted() {
            guard let manifest = manifests[id] else { continue }
            for conflict in manifest.conflicts where selected.contains(conflict) {
                if id < conflict { throw ModResolutionError.conflict(id, conflict) }
                if conflict < id { throw ModResolutionError.conflict(conflict, id) }
            }
        }
        return ordered
    }
}
