import Foundation

enum InstanceStatus: String, Codable, Sendable {
    case stopped
    case starting
    case running
    case stopping
    case error

    var label: String {
        switch self {
        case .stopped: "已停止"
        case .starting: "啟動中…"
        case .running: "運行中"
        case .stopping: "停止中…"
        case .error: "錯誤"
        }
    }

    var isActive: Bool {
        self == .running || self == .starting
    }
}

struct InstanceOptions: Codable, Hashable, Sendable {
    var username: String?
    var password: String?
    var autoStart: Bool = false
    /// MongoDB: enable single-node replica set (rs0) for transaction support
    var enableReplicaSet: Bool = false
    /// Redis / Valkey: enable AOF persistence
    var enableAOF: Bool = true
    /// Memcached: memory limit in MB
    var memoryLimitMB: Int = 128
    /// When true, DBDock will not overwrite user-edited config files on start
    var lockCustomConfig: Bool = false
}

struct DatabaseInstance: Identifiable, Codable, Hashable, Sendable {
    let id: UUID
    var name: String
    var engine: DatabaseEngineType
    var version: String
    var binarySource: BinarySource
    var binaryRootPath: String
    var serverBinaryPath: String
    var clientBinaryPath: String?
    var port: Int
    var options: InstanceOptions
    var createdAt: Date

    var shortID: String {
        String(id.uuidString.prefix(8)).lowercased()
    }

    var semanticVersion: SemanticVersion {
        SemanticVersion(version)
    }
}

struct ActiveClientConnection: Identifiable, Hashable, Sendable {
    let processName: String
    let pid: Int32?
    let endpoint: String

    var id: String {
        "\(pid.map(String.init) ?? "ext")-\(endpoint)"
    }
}

struct ConnectionTestResult: Sendable {
    let succeeded: Bool
    let latencyMs: Int
    let detail: String
    let checkedAt: Date
}

struct InstanceRuntimeState: Sendable {
    var status: InstanceStatus = .stopped
    var pid: Int32?
    var memoryBytes: UInt64 = 0
    var activeConnections: [ActiveClientConnection] = []
    var lastError: String?
    var startedAt: Date?

    var isActive: Bool {
        status.isActive
    }

    var formattedMemory: String {
        guard memoryBytes > 0 else { return "—" }
        return ByteCountFormatter.string(fromByteCount: Int64(memoryBytes), countStyle: .memory)
    }

    var connectedClientSummary: String {
        guard !activeConnections.isEmpty else { return "尚無外部連線" }
        var seen = Set<String>()
        var names: [String] = []
        for conn in activeConnections where !conn.processName.isEmpty {
            if seen.insert(conn.processName).inserted {
                names.append(conn.processName)
            }
        }
        let clientList = names.prefix(3).joined(separator: "、")
        let suffix = names.count > 3 ? " 等" : ""
        return "已有 \(activeConnections.count) 個連線（\(clientList)\(suffix)）"
    }
}
