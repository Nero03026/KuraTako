import Foundation
import SwiftUI

// MARK: - SemanticVersion (Strict Total Order on major/minor/patch)

struct SemanticVersion: Comparable, Hashable, Codable, Sendable, CustomStringConvertible {
    let major: Int
    let minor: Int
    let patch: Int
    let raw: String

    init(_ raw: String) {
        self.raw = raw
        let p = Self.extractNumericComponents(from: raw)
        self.major = p.count > 0 ? p[0] : 0
        self.minor = p.count > 1 ? p[1] : 0
        self.patch = p.count > 2 ? p[2] : 0
    }

    init(major: Int, minor: Int, patch: Int = 0, raw: String? = nil) {
        self.major = max(0, major); self.minor = max(0, minor); self.patch = max(0, patch)
        self.raw = raw ?? "\(self.major).\(self.minor).\(self.patch)"
    }

    var majorMinorString: String { "\(major).\(minor)" }
    var description: String { raw.isEmpty ? "\(major).\(minor).\(patch)" : raw }

    static func == (lhs: Self, rhs: Self) -> Bool {
        (lhs.major, lhs.minor, lhs.patch) == (rhs.major, rhs.minor, rhs.patch)
    }

    func hash(into hasher: inout Hasher) {
        hasher.combine(major); hasher.combine(minor); hasher.combine(patch)
    }

    static func < (lhs: Self, rhs: Self) -> Bool {
        (lhs.major, lhs.minor, lhs.patch) < (rhs.major, rhs.minor, rhs.patch)
    }

    /// Extracts the first contiguous numeric sequence `\d+(?:\.\d+)*` without regex overhead.
    static func extractNumericComponents(from text: String) -> [Int] {
        let s = text.unicodeScalars
        var i = s.startIndex
        while i < s.endIndex {
            if s[i].value >= 48 && s[i].value <= 57 {
                var end = i
                while end < s.endIndex && ((s[end].value >= 48 && s[end].value <= 57) || s[end] == ".") {
                    end = s.index(after: end)
                }
                let nums = String(s[i..<end]).split(separator: ".").compactMap { Int($0) }
                if !nums.isEmpty { return nums }
                i = end
            } else {
                i = s.index(after: i)
            }
        }
        return []
    }
}

// MARK: - App Settings

enum QuitBehavior: String, Codable, CaseIterable, Identifiable, Sendable {
    case stopAll, keepRunning
    var id: String { rawValue }
    var label: String { self == .stopAll ? "結束 App 時停止所有資料庫" : "結束 App 時保持資料庫在背景執行" }
}

struct AppSettings: Codable, Sendable {
    var customDataDirectory: String?
    var manifestURL = "https://downloads.dbdock.dev/manifest.json"
    var preferredTerminalBundleID = "com.apple.Terminal"
    var preferredDBClientBundleID = "com.tinyapp.TablePlus"
    var quitBehavior: QuitBehavior = .stopAll
    var autoScanHomebrew = true
}

// MARK: - Engines & Runtimes (Data-Driven Metadata)

struct EngineMetadata: Sendable {
    let displayName: String, defaultPort: Int, defaultUsername: String?, sfSymbol: String
    let accentColor: Color, category: String, configFileName: String
    let formulaPrefixes: [String], serverBins: [String], clientBins: [String]
}

enum DatabaseEngineType: String, Codable, CaseIterable, Identifiable, Sendable {
    case mysql, mariadb, postgresql, redis, valkey, mongodb, memcached
    var id: String { rawValue }

    var meta: EngineMetadata {
        switch self {
        case .mysql:      .init(displayName: "MySQL", defaultPort: 3306, defaultUsername: "root", sfSymbol: "cylinder.split.1x2.fill", accentColor: .blue, category: "關聯式資料庫 (SQL)", configFileName: "my.cnf", formulaPrefixes: ["mysql"], serverBins: ["bin/mysqld", "sbin/mysqld"], clientBins: ["bin/mysql"])
        case .mariadb:    .init(displayName: "MariaDB", defaultPort: 3306, defaultUsername: "root", sfSymbol: "cylinder.split.1x2.fill", accentColor: .teal, category: "關聯式資料庫 (SQL)", configFileName: "my.cnf", formulaPrefixes: ["mariadb"], serverBins: ["bin/mariadbd", "bin/mysqld"], clientBins: ["bin/mariadb", "bin/mysql"])
        case .postgresql: .init(displayName: "PostgreSQL", defaultPort: 5432, defaultUsername: "postgres", sfSymbol: "cylinder.fill", accentColor: .indigo, category: "關聯式資料庫 (SQL)", configFileName: "postgresql.conf", formulaPrefixes: ["postgresql"], serverBins: ["bin/postgres"], clientBins: ["bin/psql"])
        case .redis:      .init(displayName: "Redis", defaultPort: 6379, defaultUsername: nil, sfSymbol: "bolt.circle.fill", accentColor: .red, category: "記憶體快取 (Key-Value)", configFileName: "redis.conf", formulaPrefixes: ["redis"], serverBins: ["bin/redis-server"], clientBins: ["bin/redis-cli"])
        case .valkey:     .init(displayName: "Valkey", defaultPort: 6379, defaultUsername: nil, sfSymbol: "bolt.circle.fill", accentColor: .orange, category: "記憶體快取 (Key-Value)", configFileName: "valkey.conf", formulaPrefixes: ["valkey"], serverBins: ["bin/valkey-server"], clientBins: ["bin/valkey-cli", "bin/redis-cli"])
        case .mongodb:    .init(displayName: "MongoDB", defaultPort: 27017, defaultUsername: nil, sfSymbol: "leaf.circle.fill", accentColor: .green, category: "文件型資料庫 (NoSQL)", configFileName: "mongod.conf", formulaPrefixes: ["mongodb-community"], serverBins: ["bin/mongod"], clientBins: ["bin/mongosh", "bin/mongo"])
        case .memcached:  .init(displayName: "Memcached", defaultPort: 11211, defaultUsername: nil, sfSymbol: "memorychip.fill", accentColor: .purple, category: "記憶體快取 (Key-Value)", configFileName: "memcached.args", formulaPrefixes: ["memcached"], serverBins: ["bin/memcached"], clientBins: [])
        }
    }

    var displayName: String { meta.displayName }
    var defaultPort: Int { meta.defaultPort }
    var defaultUsername: String? { meta.defaultUsername }
    var sfSymbol: String { meta.sfSymbol }
    var accentColor: Color { meta.accentColor }
    var category: String { meta.category }
    var configFileName: String { meta.configFileName }
    var homebrewFormulaPrefixes: [String] { meta.formulaPrefixes }
    var serverBinaryCandidates: [String] { meta.serverBins }
    var clientBinaryCandidates: [String] { meta.clientBins }
}

enum DevRuntimeType: String, Codable, CaseIterable, Identifiable, Sendable {
    case php, node
    var id: String { rawValue }
    var displayName: String { self == .php ? "PHP" : "Node.js" }
    var category: String { self == .php ? "後端直譯環境" : "JavaScript 執行環境" }
    var sfSymbol: String { self == .php ? "chevron.left.forwardslash.chevron.right" : "shippingbox.fill" }
    var accentColor: Color { self == .php ? .indigo : .green }
    var executableName: String { rawValue }
    var homebrewFormulaPrefix: String { rawValue }
    /// Project files the zsh hook reads (nearest directory first, then in this order) to pick a version.
    var versionSourcesDescription: String {
        self == .php ? "`.php-version` → `composer.json` 的 `config.platform.php` → `require.php`" : "`.nvmrc` → `.node-version` → `package.json` 的 `engines.node`"
    }
}

// MARK: - Unified Formula Catalog

/// How an unversioned ("latest") formula's series is shown: `26.x` or `8.6`.
enum LatestSeriesStyle: Sendable { case major, majorMinor }

struct FormulaSpec<Owner: Hashable & Sendable>: Identifiable, Hashable, Sendable {
    /// `displayVersion` is the full label for versioned formulae and the fallback series for `latest` ones.
    let owner: Owner, formula: String, tap: String?, displayVersion: String, subtitle: String, lts: Bool, latest: LatestSeriesStyle?
    var id: String { formula }
    var shortFormulaName: String { formula.split(separator: "/").last.map(String.init) ?? formula }

    init(_ owner: Owner, _ formula: String, _ displayVersion: String, _ subtitle: String, lts: Bool = false, tap: String? = nil, latest: LatestSeriesStyle? = nil) {
        self.owner = owner; self.formula = formula; self.tap = tap
        self.displayVersion = displayVersion; self.subtitle = subtitle; self.lts = lts; self.latest = latest
    }

    /// Row title. Latest formulae show the series Homebrew currently ships (when known) followed by「(最新版)」.
    func displayTitle(latestStable: String?) -> String {
        guard let latest else { return displayVersion }
        let v = latestStable.map(SemanticVersion.init)
        let series = v.flatMap { $0.major > 0 || $0.minor > 0 ? (latest == .major ? "\($0.major).x" : $0.majorMinorString) : nil } ?? displayVersion
        return "\(series) (最新版)"
    }
}

typealias HomebrewFormulaSpec = FormulaSpec<DatabaseEngineType>
typealias RuntimeFormulaSpec = FormulaSpec<DevRuntimeType>

enum HomebrewFormulaCatalog {
    static let all: [HomebrewFormulaSpec] = [
        .init(.mysql, "mysql@8.4", "8.4 LTS", "官方長期支援版本（推薦）", lts: true),
        .init(.mysql, "mysql", "26.x", "官方最新主線版本", latest: .major),
        .init(.mysql, "mysql@8.0", "8.0 LTS", "廣泛相容的經典穩定版本", lts: true),
        .init(.mariadb, "mariadb", "13.x", "官方最新穩定版本（推薦）", lts: true, latest: .major),
        .init(.mariadb, "mariadb@11.4", "11.4 LTS", "11.4 長期支援版本", lts: true),
        .init(.mariadb, "mariadb@10.11", "10.11 LTS", "10.11 長期支援版本（相容舊專案）", lts: true),
        .init(.mariadb, "mariadb@10.6", "10.6 LTS", "10.6 長期支援版本", lts: true),
        .init(.postgresql, "postgresql@17", "17", "最新主流版本（推薦）", lts: true),
        .init(.postgresql, "postgresql@16", "16", "穩定企業常用版本", lts: true),
        .init(.postgresql, "postgresql@15", "15", "PostgreSQL 15 系列"),
        .init(.postgresql, "postgresql@14", "14", "PostgreSQL 14 系列"),
        .init(.redis, "redis", "8.x", "官方最新穩定版本（推薦）", lts: true, latest: .major),
        .init(.redis, "redis@6.2", "6.2", "相容舊版應用程式的 6.2 系列"),
        .init(.valkey, "valkey", "9.x", "Linux Foundation 開源 Redis 相容分支（推薦）", lts: true, latest: .major),
        .init(.mongodb, "mongodb/brew/mongodb-community", "8.0", "官方 Community 最新版（將自動加入 mongodb/brew tap）", lts: true, tap: "mongodb/brew", latest: .majorMinor),
        .init(.mongodb, "mongodb/brew/mongodb-community@7.0", "7.0 LTS", "MongoDB 7.0 穩定版本", lts: true, tap: "mongodb/brew"),
        .init(.mongodb, "mongodb/brew/mongodb-community@6.0", "6.0", "MongoDB 6.0 系列", tap: "mongodb/brew"),
        .init(.memcached, "memcached", "1.6", "輕量高速記憶體快取服務", lts: true, latest: .majorMinor),
    ]
    static func specs(for engine: DatabaseEngineType) -> [HomebrewFormulaSpec] { all.filter { $0.owner == engine } }
}

enum RuntimeFormulaCatalog {
    static let all: [RuntimeFormulaSpec] = [
        .init(.php, "php", "8.6", "Homebrew 官方最新穩定版本", lts: true, latest: .majorMinor),
        .init(.php, "php@8.4", "8.4", "PHP 8.4 穩定版本（推薦）", lts: true),
        .init(.php, "php@8.3", "8.3", "PHP 8.3 廣泛相容穩定版本", lts: true),
        .init(.php, "php@8.2", "8.2", "PHP 8.2 系列"),
        .init(.php, "shivammathur/php/php@8.1", "8.1", "透過 shivammathur/php 安裝 8.1 維護版本", tap: "shivammathur/php"),
        .init(.php, "shivammathur/php/php@7.4", "7.4", "透過 shivammathur/php 安裝經典 7.4 版本", tap: "shivammathur/php"),
        .init(.node, "node", "26.x", "Homebrew 官方最新功能版本", latest: .major),
        .init(.node, "node@24", "24 LTS", "Node.js 24 長期支援版本（推薦）", lts: true),
        .init(.node, "node@22", "22 LTS", "Node.js 22 長期支援版本", lts: true),
        .init(.node, "node@20", "20 LTS", "Node.js 20 維護中長期支援版本", lts: true),
    ]
    static func specs(for runtime: DevRuntimeType) -> [RuntimeFormulaSpec] { all.filter { $0.owner == runtime } }
}

// MARK: - Binaries, Runtimes & Instances

enum BinarySource: String, Codable, Sendable {
    case homebrew, managedDownload, custom
    var badgeTitle: String {
        switch self { case .homebrew: "Homebrew"; case .managedDownload: "DBDock"; case .custom: "自訂路徑" }
    }
}

struct InstalledBinary: Identifiable, Codable, Hashable, Sendable {
    let id: String, engine: DatabaseEngineType, version: String, source: BinarySource
    let rootDirectory: String, serverBinaryPath: String, clientBinaryPath: String?, requiresRosetta: Bool
    var formulaName: String? = nil
    var semanticVersion: SemanticVersion { SemanticVersion(version) }
    var displayLabel: String { "\(engine.displayName) \(version) (\(source.badgeTitle))" }
}

struct InstalledRuntime: Identifiable, Hashable, Sendable {
    let id: String, runtime: DevRuntimeType, version: String, formulaName: String
    let rootDirectory: String, binaryPath: String, isDefault: Bool
    var semanticVersion: SemanticVersion { SemanticVersion(version) }
}

struct RemoteManifest: Codable, Sendable {
    let schemaVersion: Int, updatedAt: String, engines: [String: [RemoteBinaryEntry]]
    func entries(for engine: DatabaseEngineType) -> [RemoteBinaryEntry] { engines[engine.rawValue] ?? [] }
}

struct RemoteBinaryEntry: Identifiable, Codable, Hashable, Sendable {
    let version: String, major: String, lts: Bool, arch: String, requiresRosetta: Bool
    let url: String, sha256: String, sizeBytes: Int64, binaries: [String: String]
    var id: String { "\(version)-\(arch)" }
    var formattedSize: String { ByteCountFormatter.string(fromByteCount: sizeBytes, countStyle: .file) }
}

enum InstanceStatus: String, Codable, Sendable {
    case stopped, starting, running, stopping, error
    var label: String {
        switch self { case .stopped: "已停止"; case .starting: "啟動中…"; case .running: "運行中"; case .stopping: "停止中…"; case .error: "錯誤" }
    }
    var isActive: Bool { self == .running || self == .starting }
}

struct InstanceOptions: Codable, Hashable, Sendable {
    var username: String?, password: String?, autoStart = false, enableReplicaSet = false
    var enableAOF = true, memoryLimitMB = 128, lockCustomConfig = false
}

struct DatabaseInstance: Identifiable, Codable, Hashable, Sendable {
    let id: UUID
    var name: String, engine: DatabaseEngineType, version: String, binarySource: BinarySource
    var binaryRootPath: String, serverBinaryPath: String, clientBinaryPath: String?
    var port: Int, options: InstanceOptions, createdAt: Date
    var shortID: String { String(id.uuidString.prefix(8)).lowercased() }
    var semanticVersion: SemanticVersion { SemanticVersion(version) }
}

struct ActiveClientConnection: Identifiable, Hashable, Sendable {
    let processName: String, pid: Int32?, endpoint: String
    var id: String { "\(pid.map(String.init) ?? "ext")-\(endpoint)" }
}

struct ConnectionTestResult: Sendable {
    let succeeded: Bool, latencyMs: Int, detail: String, checkedAt: Date
}

struct InstanceRuntimeState: Sendable {
    var status: InstanceStatus = .stopped, pid: Int32?, memoryBytes: UInt64 = 0, dataSizeBytes: Int64 = 0
    var activeConnections: [ActiveClientConnection] = [], lastError: String?, startedAt: Date?
    var isActive: Bool { status.isActive }
    var formattedMemory: String { memoryBytes > 0 ? ByteCountFormatter.string(fromByteCount: Int64(clamping: memoryBytes), countStyle: .memory) : "—" }
    var formattedDataSize: String { ByteCountFormatter.string(fromByteCount: max(0, dataSizeBytes), countStyle: .file) }
    var connectedClientSummary: String {
        guard !activeConnections.isEmpty else { return "尚無外部連線" }
        var seen = Set<String>(), names: [String] = []
        for c in activeConnections {
            let label = c.processName.isEmpty ? "未知程式" : c.processName
            if seen.insert(label).inserted { names.append(label) }
        }
        return "已有 \(activeConnections.count) 個連線（\(names.prefix(3).joined(separator: "、"))\(names.count > 3 ? " 等" : "")）"
    }
}
