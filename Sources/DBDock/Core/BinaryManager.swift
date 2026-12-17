import Foundation

actor BinaryManager {
    private let paths: StoragePaths

    init(paths: StoragePaths) {
        self.paths = paths
    }

    /// Scans both local Homebrew installations and DBDock-managed downloads in `bin/`.
    func scanInstalledBinaries(includeHomebrew: Bool) -> [InstalledBinary] {
        var found: [InstalledBinary] = []
        found.append(contentsOf: scanManagedBinaries())
        if includeHomebrew {
            found.append(contentsOf: scanHomebrewBinaries())
        }
        return found.sorted { lhs, rhs in
            if lhs.engine != rhs.engine {
                return lhs.engine.displayName < rhs.engine.displayName
            }
            if lhs.semanticVersion != rhs.semanticVersion {
                return lhs.semanticVersion > rhs.semanticVersion
            }
            return lhs.source.rawValue < rhs.source.rawValue
        }
    }

    /// Loads remote manifest from configured URL, falling back to cached manifest or bundled example manifest.
    func loadManifest(from urlString: String) async -> RemoteManifest? {
        let decoder = JSONDecoder()

        if let url = URL(string: urlString), url.scheme == "https" || url.scheme == "http" {
            do {
                var request = URLRequest(url: url)
                request.timeoutInterval = 8
                let (data, response) = try await URLSession.shared.data(for: request)
                if let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) {
                    let manifest = try decoder.decode(RemoteManifest.self, from: data)
                    try? paths.ensureBaseDirectoriesExist()
                    try? data.write(to: paths.cachedManifestURL, options: .atomic)
                    return manifest
                }
            } catch {
                // Fall back to cache or bundled manifest when offline or placeholder URL is unreachable.
            }
        }

        if let cachedData = try? Data(contentsOf: paths.cachedManifestURL),
           let manifest = try? decoder.decode(RemoteManifest.self, from: cachedData) {
            return manifest
        }

        if let bundledURL = Bundle.module.url(forResource: "manifest.example", withExtension: "json"),
           let bundledData = try? Data(contentsOf: bundledURL),
           let manifest = try? decoder.decode(RemoteManifest.self, from: bundledData) {
            return manifest
        }

        return nil
    }

    func removeManagedBinary(engine: DatabaseEngineType, version: String) throws {
        let dir = paths.managedBinaryDirectory(engine: engine, version: version)
        if FileManager.default.fileExists(atPath: dir.path) {
            try FileManager.default.removeItem(at: dir)
        }
    }

    /// Scans locally installed Homebrew PHP and Node.js runtimes and detects which version is linked as default.
    func scanInstalledRuntimes() -> [InstalledRuntime] {
        let fm = FileManager.default
        let optRoots = ["/opt/homebrew/opt", "/usr/local/opt"]
        let defaultPaths = resolvedDefaultRuntimePaths()

        var results: [InstalledRuntime] = []
        var seenResolvedPaths = Set<String>()

        for root in optRoots {
            let rootURL = URL(fileURLWithPath: root, isDirectory: true)
            guard let entries = try? fm.contentsOfDirectory(
                at: rootURL,
                includingPropertiesForKeys: nil,
                options: [.skipsHiddenFiles]
            ) else {
                continue
            }

            for entry in entries {
                let formulaName = entry.lastPathComponent
                guard let runtime = matchRuntime(forFormula: formulaName) else { continue }

                let resolvedURL = entry.resolvingSymlinksInPath()
                let dedupeKey = "\(runtime.rawValue):\(resolvedURL.path)"
                guard !seenResolvedPaths.contains(dedupeKey) else { continue }

                let binaryPath = resolvedURL.appendingPathComponent("bin/\(runtime.executableName)").path
                guard fm.isExecutableFile(atPath: binaryPath) else { continue }

                let actualFormulaName: String
                if resolvedURL.path.contains("/Cellar/") {
                    actualFormulaName = resolvedURL.deletingLastPathComponent().lastPathComponent
                } else {
                    actualFormulaName = formulaName
                }

                let detectedVersion = detectVersion(executablePath: binaryPath)
                    ?? extractVersionFromFormula(actualFormulaName)
                    ?? resolvedURL.lastPathComponent

                let isDefault = defaultPaths[runtime]?.contains(binaryPath) ?? false
                seenResolvedPaths.insert(dedupeKey)

                results.append(
                    InstalledRuntime(
                        id: "\(runtime.rawValue)-\(resolvedURL.path)",
                        runtime: runtime,
                        version: detectedVersion,
                        formulaName: actualFormulaName,
                        rootDirectory: resolvedURL.path,
                        binaryPath: binaryPath,
                        isDefault: isDefault
                    )
                )
            }
        }

        return results.sorted { lhs, rhs in
            if lhs.runtime != rhs.runtime {
                return lhs.runtime.displayName < rhs.runtime.displayName
            }
            if lhs.semanticVersion != rhs.semanticVersion {
                return lhs.semanticVersion > rhs.semanticVersion
            }
            return lhs.formulaName < rhs.formulaName
        }
    }

    private func matchRuntime(forFormula name: String) -> DevRuntimeType? {
        for runtime in DevRuntimeType.allCases {
            let prefix = runtime.homebrewFormulaPrefix
            if name == prefix || name.hasPrefix("\(prefix)@") {
                return runtime
            }
        }
        return nil
    }

    private func resolvedDefaultRuntimePaths() -> [DevRuntimeType: Set<String>] {
        let fm = FileManager.default
        let binDirs = ["/opt/homebrew/bin", "/usr/local/bin"]
        var map: [DevRuntimeType: Set<String>] = [:]

        for runtime in DevRuntimeType.allCases {
            var paths = Set<String>()
            for dir in binDirs {
                let candidate = URL(fileURLWithPath: "\(dir)/\(runtime.executableName)")
                if fm.isExecutableFile(atPath: candidate.path) {
                    paths.insert(candidate.resolvingSymlinksInPath().path)
                }
            }
            map[runtime] = paths
        }
        return map
    }

    // MARK: - Managed Binaries (`~/Library/Application Support/DBDock/bin/<engine>/<version>/`)

    private func scanManagedBinaries() -> [InstalledBinary] {
        let fm = FileManager.default
        var results: [InstalledBinary] = []

        for engine in DatabaseEngineType.allCases {
            let engineDir = paths.binURL.appendingPathComponent(engine.rawValue, isDirectory: true)
            guard let versionDirs = try? fm.contentsOfDirectory(
                at: engineDir,
                includingPropertiesForKeys: [.isDirectoryKey],
                options: [.skipsHiddenFiles]
            ) else {
                continue
            }

            for versionDir in versionDirs {
                let version = versionDir.lastPathComponent
                if let binary = inspectDirectory(
                    versionDir,
                    engine: engine,
                    source: .managedDownload,
                    fallbackVersion: version
                ) {
                    results.append(binary)
                }
            }
        }
        return results
    }

    // MARK: - Homebrew Auto-Detection (`/opt/homebrew/opt` & `/usr/local/opt`)

    private func scanHomebrewBinaries() -> [InstalledBinary] {
        let fm = FileManager.default
        let roots = ["/opt/homebrew/opt", "/usr/local/opt"]
        var results: [InstalledBinary] = []
        var seenResolvedPaths = Set<String>()

        for root in roots {
            let rootURL = URL(fileURLWithPath: root, isDirectory: true)
            guard let entries = try? fm.contentsOfDirectory(
                at: rootURL,
                includingPropertiesForKeys: nil,
                options: [.skipsHiddenFiles]
            ) else {
                continue
            }

            for entry in entries {
                let formulaName = entry.lastPathComponent
                guard let engine = matchEngine(forFormula: formulaName) else { continue }

                let resolvedURL = entry.resolvingSymlinksInPath()
                let dedupeKey = "\(engine.rawValue):\(resolvedURL.path)"
                guard !seenResolvedPaths.contains(dedupeKey) else { continue }

                // Resolve the true Cellar keg name (e.g., `/opt/homebrew/Cellar/mysql/9.7.0` -> `mysql`)
                // instead of `/opt/homebrew/opt/` alias symlinks like `mysql@9.7`.
                let actualFormulaName: String
                if resolvedURL.path.contains("/Cellar/") {
                    actualFormulaName = resolvedURL.deletingLastPathComponent().lastPathComponent
                } else {
                    actualFormulaName = formulaName
                }

                if let binary = inspectDirectory(
                    resolvedURL,
                    engine: engine,
                    source: .homebrew,
                    fallbackVersion: extractVersionFromFormula(actualFormulaName) ?? resolvedURL.lastPathComponent,
                    formulaName: actualFormulaName
                ) {
                    seenResolvedPaths.insert(dedupeKey)
                    results.append(binary)
                }
            }
        }

        return results
    }

    private func matchEngine(forFormula name: String) -> DatabaseEngineType? {
        for engine in DatabaseEngineType.allCases {
            for prefix in engine.homebrewFormulaPrefixes {
                if name == prefix || name.hasPrefix("\(prefix)@") {
                    // Exclude libpq unless postgres server binary actually exists inside
                    if prefix == "libpq" { continue }
                    return engine
                }
            }
        }
        return nil
    }

    private func extractVersionFromFormula(_ formula: String) -> String? {
        guard let atIndex = formula.firstIndex(of: "@") else { return nil }
        return String(formula[formula.index(after: atIndex)...])
    }

    private func inspectDirectory(
        _ rootDir: URL,
        engine: DatabaseEngineType,
        source: BinarySource,
        fallbackVersion: String,
        formulaName: String? = nil
    ) -> InstalledBinary? {
        let serverCandidates = serverBinaryCandidates(for: engine)
        guard let serverPath = findExecutable(named: serverCandidates, inside: rootDir) else {
            return nil
        }

        let clientPath = findExecutable(named: clientBinaryCandidates(for: engine), inside: rootDir)
        let detectedVersion = detectVersion(executablePath: serverPath) ?? fallbackVersion

        return InstalledBinary(
            id: "\(engine.rawValue)-\(source.rawValue)-\(rootDir.path)",
            engine: engine,
            version: detectedVersion,
            source: source,
            rootDirectory: rootDir.path,
            serverBinaryPath: serverPath,
            clientBinaryPath: clientPath,
            requiresRosetta: false,
            formulaName: formulaName
        )
    }

    private func serverBinaryCandidates(for engine: DatabaseEngineType) -> [String] {
        switch engine {
        case .mysql: ["bin/mysqld", "sbin/mysqld"]
        case .mariadb: ["bin/mariadbd", "bin/mysqld"]
        case .postgresql: ["bin/postgres"]
        case .redis: ["bin/redis-server"]
        case .valkey: ["bin/valkey-server"]
        case .mongodb: ["bin/mongod"]
        case .memcached: ["bin/memcached"]
        }
    }

    private func clientBinaryCandidates(for engine: DatabaseEngineType) -> [String] {
        switch engine {
        case .mysql: ["bin/mysql"]
        case .mariadb: ["bin/mariadb", "bin/mysql"]
        case .postgresql: ["bin/psql"]
        case .redis: ["bin/redis-cli"]
        case .valkey: ["bin/valkey-cli", "bin/redis-cli"]
        case .mongodb: ["bin/mongosh", "bin/mongo"]
        case .memcached: []
        }
    }

    private func findExecutable(named relativePaths: [String], inside rootDir: URL) -> String? {
        let fm = FileManager.default
        for rel in relativePaths {
            let full = rootDir.appendingPathComponent(rel).path
            if fm.isExecutableFile(atPath: full) {
                return full
            }
        }
        return nil
    }

    private func detectVersion(executablePath: String) -> String? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executablePath)
        process.arguments = ["--version"]

        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe

        do {
            try process.run()
            process.waitUntilExit()
        } catch {
            return nil
        }

        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        guard let output = String(data: data, encoding: .utf8) else { return nil }

        // Extract first semantic version pattern like 8.4.3, 17.2, or v24.8.0
        let pattern = #"(?<![0-9.])\d+\.\d+(?:\.\d+)?(?![0-9.])"#
        guard let range = output.range(of: pattern, options: .regularExpression) else {
            return nil
        }
        return String(output[range])
    }
}
