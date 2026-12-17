import Foundation

struct InstanceDirectoryLayout: Sendable {
    let rootURL, dataURL, configURL, logsURL, pidFileURL, metaFileURL, serviceLogURL: URL
    init(instanceRoot: URL) {
        rootURL = instanceRoot; dataURL = instanceRoot.appendingPathComponent("data", isDirectory: true)
        configURL = instanceRoot.appendingPathComponent("config", isDirectory: true); logsURL = instanceRoot.appendingPathComponent("logs", isDirectory: true)
        pidFileURL = instanceRoot.appendingPathComponent("run.pid"); metaFileURL = instanceRoot.appendingPathComponent("meta.json")
        serviceLogURL = logsURL.appendingPathComponent("service.log")
    }
    func configFileURL(for engine: DatabaseEngineType) -> URL { configURL.appendingPathComponent(engine.configFileName) }
    func ensureDirectoriesExist() throws {
        for url in [rootURL, dataURL, configURL, logsURL] { try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true) }
    }
}

struct LaunchSpec: Sendable {
    let executablePath: String, arguments: [String]
    var environment: [String: String] = [:], workingDirectory: URL? = nil
}

enum EngineError: LocalizedError, Equatable, Sendable {
    case binaryNotFound(String), initializationFailed(String), configurationFailed(String)
    case invalidPort(Int), portConflict(port: Int, owner: String?), startupTimeout(String)

    var errorDescription: String? {
        switch self {
        case .binaryNotFound(let p): "找不到資料庫執行檔：\(p)"
        case .initializationFailed(let d): "初始化資料目錄失敗：\(d)"
        case .configurationFailed(let d): "產生設定檔失敗：\(d)"
        case .invalidPort(let p): "無效的 Port（\(p)），必須介於 1025 ~ 65535 之間。"
        case .portConflict(let p, let o): o.map { "Port \(p) 已被佔用（\($0)），請更換 Port 或停止佔用程式。" } ?? "Port \(p) 已被其他程式佔用，請更換 Port。"
        case .startupTimeout(let n): "\(n) 啟動逾時，請查看實例日誌以了解原因。"
        }
    }
}

enum SafeFormat {
    private static let rfc3986Unreserved = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
    static func percentEncodeUserInfo(_ value: String) -> String { value.addingPercentEncoding(withAllowedCharacters: rfc3986Unreserved) ?? value }
    static func stripLineBreaks(_ value: String) -> String { value.replacingOccurrences(of: "\r", with: "").replacingOccurrences(of: "\n", with: "") }
    static func shellQuote(_ value: String) -> String { "'\(stripLineBreaks(value).replacingOccurrences(of: "'", with: "'\\''"))'" }
    static func escapeDoubleQuotedConfig(_ value: String) -> String {
        stripLineBreaks(value).replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
    }
}

// MARK: - Unified Data-Driven Database Engine Driver

enum EngineRegistry {
    static func engine(for type: DatabaseEngineType) -> EngineDriver { EngineDriver(engineType: type) }
}

struct EngineDriver: Sendable {
    let engineType: DatabaseEngineType

    func socketPath(for instance: DatabaseInstance) -> String {
        "/tmp/dbdock-\(engineType.rawValue)-\(instance.shortID).sock"
    }

    func isInitialized(instance: DatabaseInstance, layout: InstanceDirectoryLayout) -> Bool {
        switch engineType {
        case .mysql, .mariadb: FileManager.default.fileExists(atPath: layout.dataURL.appendingPathComponent("mysql").path)
        case .postgresql: FileManager.default.fileExists(atPath: layout.dataURL.appendingPathComponent("PG_VERSION").path)
        default: true
        }
    }

    func initialize(instance: DatabaseInstance, layout: InstanceDirectoryLayout) async throws {
        let (exec, args): (String, [String])
        switch engineType {
        case .mysql:
            try requireExecutable(instance.serverBinaryPath)
            (exec, args) = (instance.serverBinaryPath, ["--no-defaults", "--initialize-insecure", "--datadir=\(layout.dataURL.path)", "--basedir=\(instance.binaryRootPath)"])
        case .mariadb:
            guard let bin = resolveSiblingBinary(named: ["mariadb-install-db", "mysql_install_db"], relativeTo: instance.serverBinaryPath) else {
                throw EngineError.binaryNotFound("mariadb-install-db / mysql_install_db")
            }
            (exec, args) = (bin, ["--no-defaults", "--datadir=\(layout.dataURL.path)", "--basedir=\(instance.binaryRootPath)", "--auth-root-authentication-method=normal"])
        case .postgresql:
            guard let bin = resolveSiblingBinary(named: ["initdb"], relativeTo: instance.serverBinaryPath) else {
                throw EngineError.binaryNotFound("initdb")
            }
            let user = instance.options.username ?? "postgres"
            (exec, args) = (bin, ["-D", layout.dataURL.path, "-U", user, "--encoding=UTF8", "--locale=en_US.UTF-8", "--auth=trust"])
        default:
            return
        }
        clearDirectoryContents(at: layout.dataURL)
        let res = try await runOneShot(exec, args)
        if res.exitCode != 0 { throw EngineError.initializationFailed(summarizeErrorOutput(res.output)) }
    }

    func generateConfig(instance: DatabaseInstance, layout: InstanceDirectoryLayout) throws {
        let cfgURL = layout.configFileURL(for: engineType)
        switch engineType {
        case .mysql, .mariadb:
            let sock = socketPath(for: instance)
            var extra = ""
            if engineType == .mysql {
                let v = instance.semanticVersion
                let auth = (v.major == 5 || (v.major == 8 && v.minor < 4)) ? "\ndefault-authentication-plugin = mysql_native_password"
                    : (v.major == 8 && v.minor >= 4 ? "\nmysql_native_password = ON" : "")
                extra = "\nmysqlx = 0\(auth)"
            }
            let cnf = """
            [mysqld]
            bind-address = 127.0.0.1
            port = \(instance.port)
            datadir = \(SafeFormat.stripLineBreaks(layout.dataURL.path))
            socket = \(sock)
            pid-file = \(SafeFormat.stripLineBreaks(layout.pidFileURL.path))
            log-error = \(SafeFormat.stripLineBreaks(layout.logsURL.appendingPathComponent("error.log").path))
            character-set-server = utf8mb4
            collation-server = utf8mb4_unicode_ci\(extra)

            [client]
            port = \(instance.port)
            socket = \(sock)
            """
            try cnf.write(to: cfgURL, atomically: true, encoding: .utf8)

        case .postgresql:
            let conf = "listen_addresses = '127.0.0.1'\nport = \(instance.port)\nunix_socket_directories = '/tmp'\nmax_connections = 100\nshared_buffers = 128MB\nlogging_collector = off\n"
            try conf.write(to: cfgURL, atomically: true, encoding: .utf8)
            let hba = "# DBDock local development authentication rules\nlocal   all             all                                     trust\nhost    all             all             127.0.0.1/32            trust\nhost    all             all             ::1/128                 trust\n"
            try hba.write(to: layout.configURL.appendingPathComponent("pg_hba.conf"), atomically: true, encoding: .utf8)

        case .redis, .valkey:
            var lines = [
                "bind 127.0.0.1", "port \(instance.port)",
                "dir \"\(SafeFormat.escapeDoubleQuotedConfig(layout.dataURL.path))\"",
                "appendonly \(instance.options.enableAOF ? "yes" : "no")", "daemonize no", "protected-mode yes"
            ]
            if let pw = instance.options.password, !pw.isEmpty { lines.append("requirepass \"\(SafeFormat.escapeDoubleQuotedConfig(pw))\"") }
            try (lines.joined(separator: "\n") + "\n").write(to: cfgURL, atomically: true, encoding: .utf8)

        case .mongodb:
            var yaml = "storage:\n  dbPath: \"\(SafeFormat.escapeDoubleQuotedConfig(layout.dataURL.path))\"\nnet:\n  bindIp: 127.0.0.1\n  port: \(instance.port)\n"
            if instance.options.enableReplicaSet { yaml += "replication:\n  replSetName: \"rs0\"\n" }
            try yaml.write(to: cfgURL, atomically: true, encoding: .utf8)

        case .memcached:
            let mem = max(16, instance.options.memoryLimitMB)
            try "# DBDock Memcached Launch Summary\nhost=127.0.0.1\nport=\(instance.port)\nmemory_mb=\(mem)\n".write(to: cfgURL, atomically: true, encoding: .utf8)
        }
    }

    func launchSpec(instance: DatabaseInstance, layout: InstanceDirectoryLayout) throws -> LaunchSpec {
        try requireExecutable(instance.serverBinaryPath)
        let cfg = layout.configFileURL(for: engineType).path
        switch engineType {
        case .mysql, .mariadb:
            return LaunchSpec(executablePath: instance.serverBinaryPath, arguments: ["--defaults-file=\(cfg)", "--console"], workingDirectory: layout.rootURL)
        case .postgresql:
            let hba = layout.configURL.appendingPathComponent("pg_hba.conf").path
            return LaunchSpec(executablePath: instance.serverBinaryPath, arguments: ["-D", layout.dataURL.path, "-c", "config_file=\(cfg)", "-c", "hba_file=\(hba)", "-p", String(instance.port)], workingDirectory: layout.rootURL)
        case .redis, .valkey:
            return LaunchSpec(executablePath: instance.serverBinaryPath, arguments: [cfg], workingDirectory: layout.dataURL)
        case .mongodb:
            return LaunchSpec(executablePath: instance.serverBinaryPath, arguments: ["--config", cfg], workingDirectory: layout.rootURL)
        case .memcached:
            return LaunchSpec(executablePath: instance.serverBinaryPath, arguments: ["-l", "127.0.0.1", "-p", String(instance.port), "-m", String(max(16, instance.options.memoryLimitMB)), "-v"], workingDirectory: layout.rootURL)
        }
    }

    func healthCheck(instance: DatabaseInstance, layout: InstanceDirectoryLayout) async -> Bool {
        PortScanner.isTCPPortOpen(host: "127.0.0.1", port: instance.port)
    }

    func gracefulStop(instance: DatabaseInstance, layout: InstanceDirectoryLayout, pid: Int32) async -> Bool {
        guard engineType == .postgresql, let pgCtl = resolveSiblingBinary(named: ["pg_ctl"], relativeTo: instance.serverBinaryPath) else { return false }
        return (try? await runOneShot(pgCtl, ["-D", layout.dataURL.path, "-m", "fast", "stop"]))?.exitCode == 0
    }

    func testConnection(instance: DatabaseInstance, layout: InstanceDirectoryLayout) async -> ConnectionTestResult {
        let clock = ContinuousClock(), start = clock.now
        let elapsed = { let c = start.duration(to: clock.now).components; return max(1, Int(c.seconds * 1000) + Int(c.attoseconds / 1_000_000_000_000_000)) }

        guard PortScanner.isTCPPortOpen(host: "127.0.0.1", port: instance.port) else {
            return ConnectionTestResult(succeeded: false, latencyMs: elapsed(), detail: "無法連線至 127.0.0.1:\(instance.port)（服務未啟動或 Port 未開啟）", checkedAt: Date())
        }

        if let probe = cliProbeSpec(for: instance), let res = try? await runOneShot(probe.exec, probe.args, env: probe.env) {
            let ok = res.exitCode == 0 && (probe.requireOut.map { res.output.localizedCaseInsensitiveContains($0) } ?? true)
            return ConnectionTestResult(succeeded: ok, latencyMs: elapsed(), detail: ok ? probe.okMsg : "\(probe.failPrefix)\(summarizeErrorOutput(res.output))", checkedAt: Date())
        }
        return ConnectionTestResult(succeeded: true, latencyMs: elapsed(), detail: "\(engineType.displayName) TCP 連線正常（127.0.0.1:\(instance.port)）", checkedAt: Date())
    }

    func connectionURL(instance: DatabaseInstance) -> String {
        let pw = instance.options.password.flatMap { $0.isEmpty ? nil : SafeFormat.percentEncodeUserInfo($0) }
        switch engineType {
        case .mysql, .mariadb:
            let u = SafeFormat.percentEncodeUserInfo(instance.options.username ?? "root")
            return "mysql://\(u)\(pw.map { ":\($0)" } ?? "")@127.0.0.1:\(instance.port)"
        case .postgresql:
            let u = SafeFormat.percentEncodeUserInfo(instance.options.username ?? "postgres")
            return "postgresql://\(u)\(pw.map { ":\($0)" } ?? "")@127.0.0.1:\(instance.port)/postgres"
        case .redis, .valkey:
            return pw.map { "redis://:\($0)@127.0.0.1:\(instance.port)" } ?? "redis://127.0.0.1:\(instance.port)"
        case .mongodb:
            return "mongodb://127.0.0.1:\(instance.port)\(instance.options.enableReplicaSet ? "/?replicaSet=rs0&directConnection=true" : "")"
        case .memcached:
            return "memcached://127.0.0.1:\(instance.port)"
        }
    }

    func cliCommand(instance: DatabaseInstance) -> String {
        if engineType == .memcached { return "nc 127.0.0.1 \(instance.port)" }
        let names = engineType.clientBinaryCandidates.map { URL(fileURLWithPath: $0).lastPathComponent }
        let client = instance.clientBinaryPath ?? resolveSiblingBinary(named: names, relativeTo: instance.serverBinaryPath) ?? (names.first ?? engineType.rawValue)
        let qClient = SafeFormat.shellQuote(client)
        switch engineType {
        case .mysql, .mariadb:
            return "\(qClient) -h 127.0.0.1 -P \(instance.port) -u \(SafeFormat.shellQuote(instance.options.username ?? "root"))"
        case .postgresql:
            return "\(qClient) -h 127.0.0.1 -p \(instance.port) -U \(SafeFormat.shellQuote(instance.options.username ?? "postgres")) -d postgres"
        case .redis, .valkey:
            let auth = instance.options.password.flatMap { $0.isEmpty ? nil : " -a \(SafeFormat.shellQuote($0))" } ?? ""
            return "\(qClient) -h 127.0.0.1 -p \(instance.port)\(auth)"
        case .mongodb:
            return "\(qClient) \(SafeFormat.shellQuote(connectionURL(instance: instance)))"
        case .memcached:
            return "nc 127.0.0.1 \(instance.port)"
        }
    }

    // MARK: - Helpers

    private func cliProbeSpec(for instance: DatabaseInstance) -> (exec: String, args: [String], env: [String: String], okMsg: String, failPrefix: String, requireOut: String?)? {
        switch engineType {
        case .mysql, .mariadb:
            guard let bin = resolveSiblingBinary(named: engineType == .mariadb ? ["mariadb-admin", "mysqladmin"] : ["mysqladmin"], relativeTo: instance.serverBinaryPath) else { return nil }
            let u = instance.options.username ?? "root"
            var env: [String: String] = [:]; if let pw = instance.options.password, !pw.isEmpty { env["MYSQL_PWD"] = pw }
            return (bin, ["--no-defaults", "-h", "127.0.0.1", "-P", String(instance.port), "-u", u, "--connect-timeout=3", "ping"], env, "\(engineType.displayName) 回應正常（127.0.0.1:\(instance.port)，帳號 \(u)）", "Port 已開啟，但 Ping／驗證失敗：", nil)
        case .postgresql:
            guard let bin = resolveSiblingBinary(named: ["pg_isready"], relativeTo: instance.serverBinaryPath) else { return nil }
            let u = instance.options.username ?? "postgres"
            return (bin, ["-h", "127.0.0.1", "-p", String(instance.port), "-U", u, "-t", "3"], [:], "PostgreSQL 回應正常（127.0.0.1:\(instance.port)，帳號 \(u)）", "PostgreSQL 尚未接受連線：", nil)
        case .redis, .valkey:
            guard let bin = resolveSiblingBinary(named: engineType == .valkey ? ["valkey-cli", "redis-cli"] : ["redis-cli"], relativeTo: instance.serverBinaryPath) else { return nil }
            var env: [String: String] = [:]; if let pw = instance.options.password, !pw.isEmpty { env["REDISCLI_AUTH"] = pw }
            return (bin, ["-h", "127.0.0.1", "-p", String(instance.port), "ping"], env, "\(engineType.displayName) 回應正常（PONG）", "Port 已開啟，但 Ping 失敗：", "PONG")
        default:
            return nil
        }
    }

    func resolveSiblingBinary(named candidates: [String], relativeTo serverPath: String) -> String? {
        let binDir = URL(fileURLWithPath: serverPath).deletingLastPathComponent()
        let parent = binDir.deletingLastPathComponent()
        let dirs = [binDir, parent.appendingPathComponent("bin"), parent.appendingPathComponent("scripts")]
        for name in candidates {
            for dir in dirs {
                let path = dir.appendingPathComponent(name).path
                if FileManager.default.isExecutableFile(atPath: path) { return path }
            }
        }
        return nil
    }

    func summarizeErrorOutput(_ output: String) -> String {
        let lines = output.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        return lines.first(where: { $0.localizedCaseInsensitiveContains("[ERROR]") || $0.localizedCaseInsensitiveContains("error:") })
            ?? lines.prefix(3).joined(separator: " | ")
    }

    private func clearDirectoryContents(at url: URL) {
        (try? FileManager.default.contentsOfDirectory(at: url, includingPropertiesForKeys: nil))?.forEach { try? FileManager.default.removeItem(at: $0) }
    }

    private func requireExecutable(_ path: String) throws {
        guard FileManager.default.isExecutableFile(atPath: path) else { throw EngineError.binaryNotFound(path) }
    }

    private func runOneShot(_ executable: String, _ args: [String], env: [String: String] = [:]) async throws -> (exitCode: Int32, output: String) {
        try await ProcessRunner.run(executable: executable, arguments: args, extraPath: URL(fileURLWithPath: executable).deletingLastPathComponent().path, environment: env)
    }
}
