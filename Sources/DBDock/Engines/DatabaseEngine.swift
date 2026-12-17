import Foundation

struct InstanceDirectoryLayout: Sendable {
    let rootURL: URL
    let dataURL: URL
    let configURL: URL
    let logsURL: URL
    let pidFileURL: URL
    let metaFileURL: URL
    let serviceLogURL: URL

    init(instanceRoot: URL) {
        self.rootURL = instanceRoot
        self.dataURL = instanceRoot.appendingPathComponent("data", isDirectory: true)
        self.configURL = instanceRoot.appendingPathComponent("config", isDirectory: true)
        self.logsURL = instanceRoot.appendingPathComponent("logs", isDirectory: true)
        self.pidFileURL = instanceRoot.appendingPathComponent("run.pid")
        self.metaFileURL = instanceRoot.appendingPathComponent("meta.json")
        self.serviceLogURL = logsURL.appendingPathComponent("service.log")
    }

    func configFileURL(for engine: DatabaseEngineType) -> URL {
        configURL.appendingPathComponent(engine.configFileName)
    }

    func ensureDirectoriesExist() throws {
        let fm = FileManager.default
        try fm.createDirectory(at: rootURL, withIntermediateDirectories: true)
        try fm.createDirectory(at: dataURL, withIntermediateDirectories: true)
        try fm.createDirectory(at: configURL, withIntermediateDirectories: true)
        try fm.createDirectory(at: logsURL, withIntermediateDirectories: true)
    }
}

struct LaunchSpec: Sendable {
    let executablePath: String
    let arguments: [String]
    let environment: [String: String]
    let workingDirectory: URL?

    init(
        executablePath: String,
        arguments: [String],
        environment: [String: String] = [:],
        workingDirectory: URL? = nil
    ) {
        self.executablePath = executablePath
        self.arguments = arguments
        self.environment = environment
        self.workingDirectory = workingDirectory
    }
}

enum EngineError: LocalizedError {
    case binaryNotFound(String)
    case initializationFailed(String)
    case configurationFailed(String)
    case portConflict(port: Int, owner: String?)
    case startupTimeout(String)

    var errorDescription: String? {
        switch self {
        case .binaryNotFound(let path):
            "找不到資料庫執行檔：\(path)"
        case .initializationFailed(let detail):
            "初始化資料目錄失敗：\(detail)"
        case .configurationFailed(let detail):
            "產生設定檔失敗：\(detail)"
        case .portConflict(let port, let owner):
            if let owner {
                "Port \(port) 已被佔用（\(owner)），請更換 Port 或停止佔用程式。"
            } else {
                "Port \(port) 已被其他程式佔用，請更換 Port。"
            }
        case .startupTimeout(let name):
            "\(name) 啟動逾時，請查看實例日誌以了解原因。"
        }
    }
}

protocol DatabaseEngine: Sendable {
    var engineType: DatabaseEngineType { get }

    /// Returns true if the data directory has already been initialized.
    func isInitialized(instance: DatabaseInstance, layout: InstanceDirectoryLayout) -> Bool

    /// Initializes the instance data directory on first launch.
    func initialize(instance: DatabaseInstance, layout: InstanceDirectoryLayout) async throws

    /// Generates the engine-specific config file inside layout.configURL.
    func generateConfig(instance: DatabaseInstance, layout: InstanceDirectoryLayout) throws

    /// Builds the process launch specification.
    func launchSpec(instance: DatabaseInstance, layout: InstanceDirectoryLayout) throws -> LaunchSpec

    /// Checks whether the database is accepting connections.
    func healthCheck(instance: DatabaseInstance, layout: InstanceDirectoryLayout) async -> Bool

    /// Performs a user-triggered connection verification and returns latency and diagnostic detail.
    func testConnection(instance: DatabaseInstance, layout: InstanceDirectoryLayout) async -> ConnectionTestResult

    /// Optional custom graceful stop command (return true if handled; false to fall back to SIGTERM).
    func gracefulStop(instance: DatabaseInstance, layout: InstanceDirectoryLayout, pid: Int32) async -> Bool

    /// Connection URI string for copying and external DB clients.
    func connectionURL(instance: DatabaseInstance) -> String

    /// Interactive CLI command string for launching in Terminal.
    func cliCommand(instance: DatabaseInstance) -> String
}

extension DatabaseEngine {
    func healthCheck(instance: DatabaseInstance, layout: InstanceDirectoryLayout) async -> Bool {
        PortScanner.isTCPPortOpen(host: "127.0.0.1", port: instance.port)
    }

    func testConnection(instance: DatabaseInstance, layout: InstanceDirectoryLayout) async -> ConnectionTestResult {
        let clock = ContinuousClock()
        let start = clock.now
        let isOpen = PortScanner.isTCPPortOpen(host: "127.0.0.1", port: instance.port)
        let elapsed = elapsedMilliseconds(since: start, on: clock)
        if isOpen {
            return ConnectionTestResult(
                succeeded: true,
                latencyMs: elapsed,
                detail: "\(engineType.displayName) TCP 連線正常（127.0.0.1:\(instance.port)）",
                checkedAt: Date()
            )
        }
        return ConnectionTestResult(
            succeeded: false,
            latencyMs: elapsed,
            detail: "無法連線至 127.0.0.1:\(instance.port)（服務未啟動或 Port 未開啟）",
            checkedAt: Date()
        )
    }

    func elapsedMilliseconds(since start: ContinuousClock.Instant, on clock: ContinuousClock) -> Int {
        let duration = start.duration(to: clock.now)
        let comps = duration.components
        return max(1, Int(comps.seconds * 1000) + Int(comps.attoseconds / 1_000_000_000_000_000))
    }

    func gracefulStop(instance: DatabaseInstance, layout: InstanceDirectoryLayout, pid: Int32) async -> Bool {
        false
    }

    func resolveSiblingBinary(named candidates: [String], relativeTo serverPath: String) -> String? {
        let binDir = URL(fileURLWithPath: serverPath).deletingLastPathComponent()
        let parentDir = binDir.deletingLastPathComponent()
        let searchDirs = [
            binDir,
            parentDir.appendingPathComponent("bin"),
            parentDir.appendingPathComponent("scripts")
        ]
        let fm = FileManager.default
        for name in candidates {
            for dir in searchDirs {
                let candidate = dir.appendingPathComponent(name).path
                if fm.isExecutableFile(atPath: candidate) {
                    return candidate
                }
            }
        }
        return nil
    }

    func clearDirectoryContents(at directoryURL: URL) {
        let fm = FileManager.default
        guard let items = try? fm.contentsOfDirectory(at: directoryURL, includingPropertiesForKeys: nil) else {
            return
        }
        for item in items {
            try? fm.removeItem(at: item)
        }
    }

    func summarizeErrorOutput(_ output: String) -> String {
        let lines = output
            .split(whereSeparator: \.isNewline)
            .map { String($0).trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        if let errorLine = lines.first(where: {
            $0.localizedCaseInsensitiveContains("[ERROR]") || $0.localizedCaseInsensitiveContains("error:")
        }) {
            return errorLine
        }
        return lines.prefix(3).joined(separator: " | ")
    }

    @discardableResult
    func runOneShotCommand(
        executable: String,
        arguments: [String],
        environment: [String: String] = [:]
    ) async throws -> (exitCode: Int32, output: String) {
        try await withCheckedThrowingContinuation { continuation in
            let process = Process()
            process.executableURL = URL(fileURLWithPath: executable)
            process.arguments = arguments

            var env = ProcessInfo.processInfo.environment
            let execBinDir = URL(fileURLWithPath: executable).deletingLastPathComponent().path
            let existingPath = env["PATH"] ?? "/usr/bin:/bin:/usr/sbin:/sbin"
            env["PATH"] = "\(execBinDir):/opt/homebrew/bin:/opt/homebrew/sbin:/usr/local/bin:/usr/local/sbin:\(existingPath)"
            for (k, v) in environment { env[k] = v }
            process.environment = env

            let pipe = Pipe()
            process.standardOutput = pipe
            process.standardError = pipe

            process.terminationHandler = { proc in
                let data = pipe.fileHandleForReading.readDataToEndOfFile()
                let output = String(data: data, encoding: .utf8) ?? ""
                continuation.resume(returning: (proc.terminationStatus, output))
            }

            do {
                try process.run()
            } catch {
                continuation.resume(throwing: error)
            }
        }
    }
}
