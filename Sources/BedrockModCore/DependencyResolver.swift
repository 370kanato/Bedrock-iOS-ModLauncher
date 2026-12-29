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

/// Deterministic dependency resolver. Dependencies are included automatically;
/// optional dependencies are included only when present in the supplied catalog.
/// Output is dependency-first and safe to reverse for teardown.
public enum ModDependencyResolver {
    public static func resolve(
        enabledModIDs: [String],
        manifests: [String: ModManifest]
    ) throws -> [ModManifest] {
        // Validate the complete catalog before traversing it. This keeps malformed
        // dependency/conflict declarations from being silently ignored merely because
        // a particular MOD is not reachable from the enabled roots.
        try ModManifestValidator.validateCatalog(manifests)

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
            guard BeModVersion(manifest.version) != nil else {
                throw ModResolutionError.invalidVersion(modID: id, value: manifest.version)
            }

            visiting.append(id)
            for dependency in manifest.dependencies.sorted(by: { $0.id < $1.id }) {
                guard let dependencyManifest = manifests[dependency.id] else {
                    if dependency.optional { continue }
                    throw ModResolutionError.missingDependency(modID: id, dependencyID: dependency.id)
                }
                guard let requirement = try? BeModVersionRequirement(dependency.version),
                      let dependencyVersion = BeModVersion(dependencyManifest.version),
                      requirement.contains(dependencyVersion) else {
                    // An optional dependency must not make its parent unusable
                    // merely because an installed version is outside the requested range.
                    if dependency.optional { continue }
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
