import Foundation

struct MariaDBEngine: DatabaseEngine {
    let engineType: DatabaseEngineType = .mariadb

    private func socketPath(for instance: DatabaseInstance) -> String {
        "/tmp/dbdock-mariadb-\(instance.shortID).sock"
    }

    func isInitialized(instance: DatabaseInstance, layout: InstanceDirectoryLayout) -> Bool {
        let mysqlSystemDir = layout.dataURL.appendingPathComponent("mysql")
        return FileManager.default.fileExists(atPath: mysqlSystemDir.path)
    }

    func initialize(instance: DatabaseInstance, layout: InstanceDirectoryLayout) async throws {
        guard let initBin = resolveSiblingBinary(
            named: ["mariadb-install-db", "mysql_install_db"],
            relativeTo: instance.serverBinaryPath
        ) else {
            throw EngineError.binaryNotFound("mariadb-install-db / mysql_install_db")
        }

        clearDirectoryContents(at: layout.dataURL)

        let result = try await runOneShotCommand(
            executable: initBin,
            arguments: [
                "--no-defaults",
                "--datadir=\(layout.dataURL.path)",
                "--basedir=\(instance.binaryRootPath)",
                "--auth-root-authentication-method=normal"
            ]
        )

        if result.exitCode != 0 {
            throw EngineError.initializationFailed(summarizeErrorOutput(result.output))
        }
    }

    func generateConfig(instance: DatabaseInstance, layout: InstanceDirectoryLayout) throws {
        let socket = socketPath(for: instance)
        let errorLog = layout.logsURL.appendingPathComponent("error.log").path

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

        if let adminBin = resolveSiblingBinary(named: ["mariadb-admin", "mysqladmin"], relativeTo: instance.serverBinaryPath) {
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
                        detail: "MariaDB 回應正常（127.0.0.1:\(instance.port)，帳號 \(user)）",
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
            detail: "MariaDB TCP 連線正常（127.0.0.1:\(instance.port)）",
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
            ?? resolveSiblingBinary(named: ["mariadb", "mysql"], relativeTo: instance.serverBinaryPath)
            ?? "mariadb"
        let user = instance.options.username ?? "root"
        return "\"\(client)\" -h 127.0.0.1 -P \(instance.port) -u \(user)"
    }
}
