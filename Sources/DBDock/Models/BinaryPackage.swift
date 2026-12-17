import Foundation

enum BinarySource: String, Codable, Sendable {
    case homebrew
    case managedDownload
    case custom

    var badgeTitle: String {
        switch self {
        case .homebrew: "Homebrew"
        case .managedDownload: "DBDock"
        case .custom: "自訂路徑"
        }
    }
}

struct InstalledBinary: Identifiable, Codable, Hashable, Sendable {
    let id: String
    let engine: DatabaseEngineType
    let version: String
    let source: BinarySource
    let rootDirectory: String
    let serverBinaryPath: String
    let clientBinaryPath: String?
    let requiresRosetta: Bool
    var formulaName: String? = nil

    var semanticVersion: SemanticVersion {
        SemanticVersion(version)
    }

    var displayLabel: String {
        "\(engine.displayName) \(version) (\(source.badgeTitle))"
    }
}

struct RemoteManifest: Codable, Sendable {
    let schemaVersion: Int
    let updatedAt: String
    let engines: [String: [RemoteBinaryEntry]]

    func entries(for engine: DatabaseEngineType) -> [RemoteBinaryEntry] {
        engines[engine.rawValue] ?? []
    }
}

struct RemoteBinaryEntry: Identifiable, Codable, Hashable, Sendable {
    let version: String
    let major: String
    let lts: Bool
    let arch: String
    let requiresRosetta: Bool
    let url: String
    let sha256: String
    let sizeBytes: Int64
    let binaries: [String: String]

    var id: String { "\(version)-\(arch)" }

    var formattedSize: String {
        ByteCountFormatter.string(fromByteCount: sizeBytes, countStyle: .file)
    }
}
