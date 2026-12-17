import Foundation

struct MongoDBEngine: DatabaseEngine {
    let engineType: DatabaseEngineType = .mongodb

    func isInitialized(instance: DatabaseInstance, layout: InstanceDirectoryLayout) -> Bool {
        true
    }

    func initialize(instance: DatabaseInstance, layout: InstanceDirectoryLayout) async throws {
        // MongoDB initializes its WiredTiger storage automatically on first launch.
    }

    func generateConfig(instance: DatabaseInstance, layout: InstanceDirectoryLayout) throws {
        var yaml = """
        storage:
          dbPath: "\(layout.dataURL.path)"
        net:
          bindIp: 127.0.0.1
          port: \(instance.port)
        """

        if instance.options.enableReplicaSet {
            yaml += """

            replication:
              replSetName: "rs0"
            """
        }

        yaml += "\n"
        try yaml.write(to: layout.configFileURL(for: engineType), atomically: true, encoding: .utf8)
    }

    func launchSpec(instance: DatabaseInstance, layout: InstanceDirectoryLayout) throws -> LaunchSpec {
        guard FileManager.default.isExecutableFile(atPath: instance.serverBinaryPath) else {
            throw EngineError.binaryNotFound(instance.serverBinaryPath)
        }
        return LaunchSpec(
            executablePath: instance.serverBinaryPath,
            arguments: ["--config", layout.configFileURL(for: engineType).path],
            workingDirectory: layout.rootURL
        )
    }

    func connectionURL(instance: DatabaseInstance) -> String {
        var url = "mongodb://127.0.0.1:\(instance.port)"
        if instance.options.enableReplicaSet {
            url += "/?replicaSet=rs0&directConnection=true"
        }
        return url
    }

    func cliCommand(instance: DatabaseInstance) -> String {
        let client = instance.clientBinaryPath
            ?? resolveSiblingBinary(named: ["mongosh", "mongo"], relativeTo: instance.serverBinaryPath)
            ?? "mongosh"
        return "\"\(client)\" \"\(connectionURL(instance: instance))\""
    }
}
