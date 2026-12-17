import Foundation

struct MySQLEngine: DatabaseEngine {
    let engineType: DatabaseEngineType = .mysql

    private func socketPath(for instance: DatabaseInstance) -> String {
        "/tmp/dbdock-mysql-\(instance.shortID).sock"
    }

    func isInitialized(instance: DatabaseInstance, layout: InstanceDirectoryLayout) -> Bool {
        let mysqlSystemDir = layout.dataURL.appendingPathComponent("mysql")
        return FileManager.default.fileExists(atPath: mysqlSystemDir.path)
    }

    func initialize(instance: DatabaseInstance, layout: InstanceDirectoryLayout) async throws {
        guard FileManager.default.isExecutableFile(atPath: instance.serverBinaryPath) else {
            throw EngineError.binaryNotFound(instance.serverBinaryPath)
        }

        clearDirectoryContents(at: layout.dataURL)

        let result = try await runOneShotCommand(
            executable: instance.serverBinaryPath,
            arguments: [
                "--no-defaults",
                "--initialize-insecure",
                "--datadir=\(layout.dataURL.path)",
                "--basedir=\(instance.binaryRootPath)"
            ]
        )

        if result.exitCode != 0 {
            throw EngineError.initializationFailed(summarizeErrorOutput(result.output))
        }
    }

    func generateConfig(instance: DatabaseInstance, layout: InstanceDirectoryLayout) throws {
        let ver = instance.semanticVersion
        let socket = socketPath(for: instance)
        let errorLog = layout.logsURL.appendingPathComponent("error.log").path

        var authLine = ""
        if ver.major == 5 || (ver.major == 8 && ver.minor < 4) {
            authLine = "default-authentication-plugin = mysql_native_password"
        } else if ver.major == 8 && ver.minor >= 4 {
            authLine = "mysql_native_password = ON"
        }
        // MySQL 9.x removed mysql_native_password plugin completely.

        let config = """
        [mysqld]
        bind-address = 127.0.0.1
        port = \(instance.port)
        datadir = \(layout.dataURL.path)
        socket = \(socket)
        pid-file = \(layout.pidFileURL.path)
        log-error = \(errorLog)
        character-set-server = utf8mb4
        collation-server = utf8mb4_unicode_ci
        mysqlx = 0
        \(authLine)

        [client]
        port = \(instance.port)
        socket = \(socket)
        """

        try config.write(to: layout.configFileURL(for: engineType), atomically: true, encoding: .utf8)
    }

    func launchSpec(instance: DatabaseInstance, layout: InstanceDirectoryLayout) throws -> LaunchSpec {
        guard FileManager.default.isExecutableFile(atPath: instance.serverBinaryPath) else {
            throw EngineError.binaryNotFound(instance.serverBinaryPath)
        }
        return LaunchSpec(
            executablePath: instance.serverBinaryPath,
            arguments: [
                "--defaults-file=\(layout.configFileURL(for: engineType).path)",
                "--console"
            ],
            workingDirectory: layout.rootURL
        )
    }

    func testConnection(instance: DatabaseInstance, layout: InstanceDirectoryLayout) async -> ConnectionTestResult {
        let clock = ContinuousClock()
        let start = clock.now

        guard PortScanner.isTCPPortOpen(host: "127.0.0.1", port: instance.port) else {
            return ConnectionTestResult(
                succeeded: false,
                latencyMs: elapsedMilliseconds(since: start, on: clock),
                detail: "無法連線至 127.0.0.1:\(instance.port)（服務未啟動或 Port 未開啟）",
                checkedAt: Date()
            )
        }

        if let adminBin = resolveSiblingBinary(named: ["mysqladmin"], relativeTo: instance.serverBinaryPath) {
            let user = instance.options.username ?? "root"
            var env: [String: String] = [:]
            if let password = instance.options.password, !password.isEmpty {
                env["MYSQL_PWD"] = password
            }
            if let result = try? await runOneShotCommand(
                executable: adminBin,
                arguments: [
                    "--no-defaults",
                    "-h", "127.0.0.1",
                    "-P", String(instance.port),
                    "-u", user,
                    "--connect-timeout=3",
                    "ping"
                ],
                environment: env
            ) {
                let elapsed = elapsedMilliseconds(since: start, on: clock)
                if result.exitCode == 0 {
                    return ConnectionTestResult(
                        succeeded: true,
                        latencyMs: elapsed,
                        detail: "MySQL 回應正常（127.0.0.1:\(instance.port)，帳號 \(user)）",
                        checkedAt: Date()
                    )
                }
                return ConnectionTestResult(
                    succeeded: false,
                    latencyMs: elapsed,
                    detail: "Port 已開啟，但 Ping／驗證失敗：\(summarizeErrorOutput(result.output))",
                    checkedAt: Date()
                )
            }
        }

        return ConnectionTestResult(
            succeeded: true,
            latencyMs: elapsedMilliseconds(since: start, on: clock),
            detail: "MySQL TCP 連線正常（127.0.0.1:\(instance.port)）",
            checkedAt: Date()
        )
    }

    func connectionURL(instance: DatabaseInstance) -> String {
        let user = instance.options.username ?? "root"
        if let password = instance.options.password, !password.isEmpty {
            return "mysql://\(user):\(password)@127.0.0.1:\(instance.port)"
        }
        return "mysql://\(user)@127.0.0.1:\(instance.port)"
    }

    func cliCommand(instance: DatabaseInstance) -> String {
        let client = instance.clientBinaryPath
            ?? resolveSiblingBinary(named: ["mysql"], relativeTo: instance.serverBinaryPath)
            ?? "mysql"
        let user = instance.options.username ?? "root"
        return "\"\(client)\" -h 127.0.0.1 -P \(instance.port) -u \(user)"
    }
}
