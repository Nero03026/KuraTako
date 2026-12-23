import Foundation

// MARK: - Homebrew Outdated Report

/// One entry of `brew outdated --json=v2 --formula`.
struct HomebrewOutdatedFormula: Decodable, Hashable, Sendable {
    let name: String
    let installedVersions: [String]
    let currentVersion: String
    let pinned: Bool

    enum CodingKeys: String, CodingKey {
        case name, pinned
        case installedVersions = "installed_versions"
        case currentVersion = "current_version"
    }

    /// Tap formulae may be reported as "mongodb/brew/mongodb-community"; the opt/ directory uses the short name.
    var shortName: String { name.split(separator: "/").last.map(String.init) ?? name }

    /// Drops Homebrew's rebuild suffix ("1.92.0_1" → "1.92.0") for display.
    var displayCurrentVersion: String { Self.stripRevision(currentVersion) }

    static func stripRevision(_ version: String) -> String {
        guard let underscore = version.lastIndex(of: "_"), version[version.index(after: underscore)...].allSatisfy(\.isNumber) else { return version }
        return String(version[..<underscore])
    }

    /// Parses brew's output. stdout and stderr arrive merged, so warnings may surround the JSON object.
    static func parse(brewOutput output: String) throws -> [HomebrewOutdatedFormula] {
        guard let start = output.firstIndex(of: "{"), let end = output.lastIndex(of: "}"), start < end else {
            throw HomebrewError.invalidOutdatedOutput
        }
        struct Root: Decodable { let formulae: [HomebrewOutdatedFormula] }
        do {
            return try JSONDecoder().decode(Root.self, from: Data(output[start...end].utf8)).formulae
        } catch {
            throw HomebrewError.invalidOutdatedOutput
        }
    }
}

// MARK: - Homebrew Formula Info

enum HomebrewFormulaInfo {
    /// Parses `brew info --json=v2 --formula …` into stable versions keyed by both short and full formula name.
    static func parseStableVersions(brewOutput output: String) -> [String: String] {
        struct Root: Decodable { let formulae: [Entry] }
        struct Entry: Decodable {
            struct Versions: Decodable { let stable: String? }
            let name: String, fullName: String?, versions: Versions
            enum CodingKeys: String, CodingKey { case name, versions; case fullName = "full_name" }
        }
        guard let start = output.firstIndex(of: "{"), let end = output.lastIndex(of: "}"), start < end,
              let root = try? JSONDecoder().decode(Root.self, from: Data(output[start...end].utf8)) else { return [:] }
        var result: [String: String] = [:]
        for f in root.formulae {
            guard let stable = f.versions.stable, !stable.isEmpty else { continue }
            result[f.name] = stable
            if let full = f.fullName { result[full] = stable }
        }
        return result
    }
}

// MARK: - Update Policy

enum UpdateDecision: Equatable, Sendable {
    case allowed
    case blockedPinned
    case blockedCrossSeries(from: String, to: String, instanceCount: Int)

    var isAllowed: Bool { self == .allowed }

    var explanation: String? {
        switch self {
        case .allowed:
            nil
        case .blockedPinned:
            "此套件已用 brew pin 鎖定版本，請先執行 brew unpin 後再更新。"
        case .blockedCrossSeries(let from, let to, let count):
            "新版本 \(to) 與目前的 \(from) 屬於不同主版本，資料目錄無法直接沿用，且仍有 \(count) 個實例使用中。請先建立新版本實例並搬移資料，或刪除這些實例後再更新。"
        }
    }
}

/// Decides whether an installed binary can be upgraded in place.
/// Rule (see SPEC.md §6): patch updates within a series are always fine; a series change is refused
/// for engines whose data directory is tied to the server version while instances still use the binary.
enum UpdatePolicy {
    /// Engines whose on-disk data format is bound to the server series.
    static func dataIsVersionBound(_ engine: DatabaseEngineType) -> Bool {
        switch engine {
        case .mysql, .mariadb, .postgresql, .mongodb: true
        case .redis, .valkey, .memcached: false
        }
    }

    /// The part of the version that must stay equal for an in-place upgrade.
    /// PostgreSQL ≥ 10 versions are MAJOR.MINOR, so only the major counts; the others use MAJOR.MINOR.
    static func seriesKey(engine: DatabaseEngineType, version: String) -> String {
        let v = SemanticVersion(HomebrewOutdatedFormula.stripRevision(version))
        if engine == .postgresql && v.major >= 10 { return "\(v.major)" }
        return v.majorMinorString
    }

    static func evaluate(engine: DatabaseEngineType, installed: String, latest: String, pinned: Bool = false, instancesUsing: Int) -> UpdateDecision {
        if pinned { return .blockedPinned }
        guard dataIsVersionBound(engine), instancesUsing > 0 else { return .allowed }
        let from = seriesKey(engine: engine, version: installed), to = seriesKey(engine: engine, version: latest)
        return from == to ? .allowed : .blockedCrossSeries(from: installed, to: HomebrewOutdatedFormula.stripRevision(latest), instanceCount: instancesUsing)
    }

    /// PHP / Node.js keep no data, so only pinning blocks them.
    static func evaluateRuntime(pinned: Bool) -> UpdateDecision { pinned ? .blockedPinned : .allowed }

    /// True when an unversioned formula (e.g. `node`, `php`) would jump to a new major line,
    /// which can break projects pinned to the old one. Not blocked, but the user must confirm.
    /// Node.js majors are the first number; PHP feature releases are MAJOR.MINOR.
    static func runtimeChangesSeries(_ runtime: DevRuntimeType, installed: String, latest: String) -> Bool {
        let a = SemanticVersion(installed), b = SemanticVersion(HomebrewOutdatedFormula.stripRevision(latest))
        switch runtime {
        case .node: return a.major != b.major
        case .php: return a.majorMinorString != b.majorMinorString
        }
    }
}
