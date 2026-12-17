import Foundation

struct MemcachedEngine: DatabaseEngine {
    let engineType: DatabaseEngineType = .memcached

    func isInitialized(instance: DatabaseInstance, layout: InstanceDirectoryLayout) -> Bool {
        true
    }

    func initialize(instance: DatabaseInstance, layout: InstanceDirectoryLayout) async throws {
        // Memcached is purely in-memory and needs no disk initialization.
    }

    func generateConfig(instance: DatabaseInstance, layout: InstanceDirectoryLayout) throws {
        let summary = """
        # DBDock Memcached Launch Summary
        host=127.0.0.1
        port=\(instance.port)
        memory_mb=\(instance.options.memoryLimitMB)
        """
        try summary.write(to: layout.configFileURL(for: engineType), atomically: true, encoding: .utf8)
    }

    func launchSpec(instance: DatabaseInstance, layout: InstanceDirectoryLayout) throws -> LaunchSpec {
        guard FileManager.default.isExecutableFile(atPath: instance.serverBinaryPath) else {
            throw EngineError.binaryNotFound(instance.serverBinaryPath)
        }
        return LaunchSpec(
            executablePath: instance.serverBinaryPath,
            arguments: [
                "-l", "127.0.0.1",
                "-p", String(instance.port),
                "-m", String(max(16, instance.options.memoryLimitMB)),
                "-v"
            ],
            workingDirectory: layout.rootURL
        )
    }

    func connectionURL(instance: DatabaseInstance) -> String {
        "memcached://127.0.0.1:\(instance.port)"
    }

    func cliCommand(instance: DatabaseInstance) -> String {
        "nc 127.0.0.1 \(instance.port)"
    }
}
