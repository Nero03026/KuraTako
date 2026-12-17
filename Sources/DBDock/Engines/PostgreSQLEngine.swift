import Foundation

struct PostgreSQLEngine: DatabaseEngine {
    let engineType: DatabaseEngineType = .postgresql

    func isInitialized(instance: DatabaseInstance, layout: InstanceDirectoryLayout) -> Bool {
        let pgVersionFile = layout.dataURL.appendingPathComponent("PG_VERSION")
        return FileManager.default.fileExists(atPath: pgVersionFile.path)
    }

    func initialize(instance: DatabaseInstance, layout: InstanceDirectoryLayout) async throws {
        guard let initdb = resolveSiblingBinary(named: ["initdb"], relativeTo: instance.serverBinaryPath) else {
            throw EngineError.binaryNotFound("initdb")
        }

        clearDirectoryContents(at: layout.dataURL)

        let user = instance.options.username ?? "postgres"
        let result = try await runOneShotCommand(
            executable: initdb,
            arguments: [
                "-D", layout.dataURL.path,
                "-U", user,
                "--encoding=UTF8",
                "--locale=en_US.UTF-8",
                "--auth=trust"
            ]
        )

        if result.exitCode != 0 {
            throw EngineError.initializationFailed(summarizeErrorOutput(result.output))
        }
    }

    func generateConfig(instance: DatabaseInstance, layout: InstanceDirectoryLayout) throws {
        let conf = """
        listen_addresses = '127.0.0.1'
        port = \(instance.port)
        unix_socket_directories = '/tmp'
        max_connections = 100
        shared_buffers = 128MB
        logging_collector = off
        """
        try conf.write(to: layout.configFileURL(for: engineType), atomically: true, encoding: .utf8)

        let hba = """
        # DBDock local development authentication rules
        local   all             all                                     trust
        host    all             all             127.0.0.1/32            trust
        host    all             all             ::1/128                 trust
        """
        let hbaURL = layout.configURL.appendingPathComponent("pg_hba.conf")
        try hba.write(to: hbaURL, atomically: true, encoding: .utf8)
    }

    func launchSpec(instance: DatabaseInstance, layout: InstanceDirectoryLayout) throws -> LaunchSpec {
        guard FileManager.default.isExecutableFile(atPath: instance.serverBinaryPath) else {
            throw EngineError.binaryNotFound(instance.serverBinaryPath)
        }
        let configPath = layout.configFileURL(for: engineType).path
        let hbaPath = layout.configURL.appendingPathComponent("pg_hba.conf").path

        return LaunchSpec(
            executablePath: instance.serverBinaryPath,
            arguments: [
                "-D", layout.dataURL.path,
                "-c", "config_file=\(configPath)",
                "-c", "hba_file=\(hbaPath)",
                "-p", String(instance.port)
            ],
            workingDirectory: layout.rootURL
        )
    }

    func gracefulStop(instance: DatabaseInstance, layout: InstanceDirectoryLayout, pid: Int32) async -> Bool {
        guard let pgCtl = resolveSiblingBinary(named: ["pg_ctl"], relativeTo: instance.serverBinaryPath) else {
            return false
        }
        let result = try? await runOneShotCommand(
            executable: pgCtl,
            arguments: ["-D", layout.dataURL.path, "-m", "fast", "stop"]
        )
        return result?.exitCode == 0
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

        if let pgIsReady = resolveSiblingBinary(named: ["pg_isready"], relativeTo: instance.serverBinaryPath) {
            let user = instance.options.username ?? "postgres"
            if let result = try? await runOneShotCommand(
                executable: pgIsReady,
                arguments: ["-h", "127.0.0.1", "-p", String(instance.port), "-U", user, "-t", "3"]
            ) {
                let elapsed = elapsedMilliseconds(since: start, on: clock)
                if result.exitCode == 0 {
                    return ConnectionTestResult(
                        succeeded: true,
                        latencyMs: elapsed,
                        detail: "PostgreSQL 回應正常（127.0.0.1:\(instance.port)，帳號 \(user)）",
                        checkedAt: Date()
                    )
                }
                return ConnectionTestResult(
                    succeeded: false,
                    latencyMs: elapsed,
                    detail: "PostgreSQL 尚未接受連線：\(summarizeErrorOutput(result.output))",
                    checkedAt: Date()
                )
            }
        }

        return ConnectionTestResult(
            succeeded: true,
            latencyMs: elapsedMilliseconds(since: start, on: clock),
            detail: "PostgreSQL TCP 連線正常（127.0.0.1:\(instance.port)）",
            checkedAt: Date()
        )
    }

    func connectionURL(instance: DatabaseInstance) -> String {
        let user = instance.options.username ?? "postgres"
        if let password = instance.options.password, !password.isEmpty {
            return "postgresql://\(user):\(password)@127.0.0.1:\(instance.port)/postgres"
        }
        return "postgresql://\(user)@127.0.0.1:\(instance.port)/postgres"
    }

    func cliCommand(instance: DatabaseInstance) -> String {
        let client = instance.clientBinaryPath
            ?? resolveSiblingBinary(named: ["psql"], relativeTo: instance.serverBinaryPath)
            ?? "psql"
        let user = instance.options.username ?? "postgres"
        return "\"\(client)\" -h 127.0.0.1 -p \(instance.port) -U \(user) -d postgres"
    }
}
