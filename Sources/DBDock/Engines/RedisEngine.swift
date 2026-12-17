import Foundation

struct RedisEngine: DatabaseEngine {
    let engineType: DatabaseEngineType

    init(engineType: DatabaseEngineType = .redis) {
        self.engineType = engineType
    }

    func isInitialized(instance: DatabaseInstance, layout: InstanceDirectoryLayout) -> Bool {
        true
    }

    func initialize(instance: DatabaseInstance, layout: InstanceDirectoryLayout) async throws {
        // Redis & Valkey do not require pre-initialization of the data directory.
    }

    func generateConfig(instance: DatabaseInstance, layout: InstanceDirectoryLayout) throws {
        var lines: [String] = [
            "bind 127.0.0.1",
            "port \(instance.port)",
            "dir \"\(layout.dataURL.path)\"",
            "appendonly \(instance.options.enableAOF ? "yes" : "no")",
            "daemonize no",
            "protected-mode yes"
        ]

        if let password = instance.options.password, !password.isEmpty {
            lines.append("requirepass \"\(password)\"")
        }

        let content = lines.joined(separator: "\n") + "\n"
        try content.write(to: layout.configFileURL(for: engineType), atomically: true, encoding: .utf8)
    }

    func launchSpec(instance: DatabaseInstance, layout: InstanceDirectoryLayout) throws -> LaunchSpec {
        guard FileManager.default.isExecutableFile(atPath: instance.serverBinaryPath) else {
            throw EngineError.binaryNotFound(instance.serverBinaryPath)
        }
        return LaunchSpec(
            executablePath: instance.serverBinaryPath,
            arguments: [layout.configFileURL(for: engineType).path],
            workingDirectory: layout.dataURL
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

        let candidates = engineType == .valkey ? ["valkey-cli", "redis-cli"] : ["redis-cli"]
        if let cliBin = resolveSiblingBinary(named: candidates, relativeTo: instance.serverBinaryPath) {
            var env: [String: String] = [:]
            if let password = instance.options.password, !password.isEmpty {
                env["REDISCLI_AUTH"] = password
            }
            if let result = try? await runOneShotCommand(
                executable: cliBin,
                arguments: ["-h", "127.0.0.1", "-p", String(instance.port), "ping"],
                environment: env
            ) {
                let elapsed = elapsedMilliseconds(since: start, on: clock)
                if result.exitCode == 0, result.output.localizedCaseInsensitiveContains("PONG") {
                    return ConnectionTestResult(
                        succeeded: true,
                        latencyMs: elapsed,
                        detail: "\(engineType.displayName) 回應正常（PONG）",
                        checkedAt: Date()
                    )
                }
                return ConnectionTestResult(
                    succeeded: false,
                    latencyMs: elapsed,
                    detail: "Port 已開啟，但 Ping 失敗：\(summarizeErrorOutput(result.output))",
                    checkedAt: Date()
                )
            }
        }

        return ConnectionTestResult(
            succeeded: true,
            latencyMs: elapsedMilliseconds(since: start, on: clock),
            detail: "\(engineType.displayName) TCP 連線正常（127.0.0.1:\(instance.port)）",
            checkedAt: Date()
        )
    }

    func connectionURL(instance: DatabaseInstance) -> String {
        if let password = instance.options.password, !password.isEmpty {
            return "redis://:\(password)@127.0.0.1:\(instance.port)"
        }
        return "redis://127.0.0.1:\(instance.port)"
    }

    func cliCommand(instance: DatabaseInstance) -> String {
        let candidates = engineType == .valkey ? ["valkey-cli", "redis-cli"] : ["redis-cli"]
        let client = instance.clientBinaryPath
            ?? resolveSiblingBinary(named: candidates, relativeTo: instance.serverBinaryPath)
            ?? candidates[0]
        if let password = instance.options.password, !password.isEmpty {
            return "\"\(client)\" -h 127.0.0.1 -p \(instance.port) -a \"\(password)\""
        }
        return "\"\(client)\" -h 127.0.0.1 -p \(instance.port)"
    }
}
