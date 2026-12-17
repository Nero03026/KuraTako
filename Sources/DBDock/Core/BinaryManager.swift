import Foundation

actor BinaryManager {
    private struct CacheKey: Hashable { let path: String; let mtime: TimeInterval; let size: Int64 }
    private let paths: StoragePaths
    private var versionCache: [CacheKey: String] = [:]

    init(paths: StoragePaths) { self.paths = paths }

    func scanAll(includeHomebrew: Bool) async -> (binaries: [InstalledBinary], runtimes: [InstalledRuntime]) {
        var binaries = await scanManagedBinaries()
        var runtimes: [InstalledRuntime] = []
        if includeHomebrew {
            let (b, r) = await scanHomebrewOpt()
            binaries.append(contentsOf: b); runtimes = r
        }
        binaries.sort { $0.engine != $1.engine ? $0.engine.displayName < $1.engine.displayName : ($0.semanticVersion != $1.semanticVersion ? $0.semanticVersion > $1.semanticVersion : $0.source.rawValue < $1.source.rawValue) }
        runtimes.sort { $0.runtime != $1.runtime ? $0.runtime.displayName < $1.runtime.displayName : ($0.semanticVersion != $1.semanticVersion ? $0.semanticVersion > $1.semanticVersion : $0.formulaName < $1.formulaName) }
        return (binaries, runtimes)
    }

    func loadManifest(from urlString: String) async -> RemoteManifest? {
        let dec = JSONDecoder()
        if let url = URL(string: urlString), (url.scheme == "https" || url.scheme == "http"), url.host?.lowercased() != "downloads.dbdock.dev" {
            var req = URLRequest(url: url); req.timeoutInterval = 8
            if let (data, resp) = try? await URLSession.shared.data(for: req),
               let http = resp as? HTTPURLResponse, (200..<300).contains(http.statusCode),
               let m = try? dec.decode(RemoteManifest.self, from: data) {
                try? paths.ensureBaseDirectoriesExist(); try? data.write(to: paths.cachedManifestURL, options: .atomic)
                return m
            }
        }
        if let d = try? Data(contentsOf: paths.cachedManifestURL), let m = try? dec.decode(RemoteManifest.self, from: d) { return m }
        if let u = Bundle.module.url(forResource: "manifest.example", withExtension: "json"), let d = try? Data(contentsOf: u) { return try? dec.decode(RemoteManifest.self, from: d) }
        return nil
    }

    func removeManagedBinary(engine: DatabaseEngineType, version: String) throws {
        let dir = try paths.validatedManagedBinaryDirectory(engine: engine, version: version)
        if FileManager.default.fileExists(atPath: dir.path) { try FileManager.default.removeItem(at: dir) }
    }

    static func matchEngine(forFormula name: String) -> DatabaseEngineType? {
        DatabaseEngineType.allCases.first { $0.homebrewFormulaPrefixes.contains { name == $0 || name.hasPrefix("\($0)@") } }
    }

    static func matchRuntime(forFormula name: String) -> DevRuntimeType? {
        DevRuntimeType.allCases.first { name == $0.homebrewFormulaPrefix || name.hasPrefix("\($0.homebrewFormulaPrefix)@") }
    }

    static func extractVersionFromFormula(_ formula: String) -> String? {
        guard let at = formula.firstIndex(of: "@") else { return nil }
        let s = formula[formula.index(after: at)...]; return s.isEmpty ? nil : String(s)
    }

    static func extractVersionFromCellarPath(_ path: String) -> String? {
        guard let r = path.range(of: "/Cellar/") else { return nil }
        let parts = path[r.upperBound...].split(separator: "/"); guard parts.count >= 2 else { return nil }
        let keg = parts[1].split(separator: "_").first.map(String.init) ?? String(parts[1])
        let nums = SemanticVersion.extractNumericComponents(from: keg)
        return nums.count >= 2 ? nums.prefix(3).map(String.init).joined(separator: ".") : nil
    }

    static func extractVersion(fromOutput output: String, executablePath: String) -> String? {
        var text = output
        if text.hasPrefix(executablePath) { text = String(text.dropFirst(executablePath.count)) }
        else if let sp = text.firstIndex(where: \.isWhitespace), text[..<sp].contains("/") { text = String(text[sp...]) }
        return text.range(of: #"(?<![0-9.])\d+\.\d+(?:\.\d+)?(?![0-9.])"#, options: .regularExpression).map { String(text[$0]) }
    }

    private func scanManagedBinaries() async -> [InstalledBinary] {
        var results: [InstalledBinary] = []
        for engine in DatabaseEngineType.allCases {
            let dir = paths.binURL.appendingPathComponent(engine.rawValue, isDirectory: true)
            guard let dirs = try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) else { continue }
            for vDir in dirs {
                guard let server = findExecutable(engine.serverBinaryCandidates, in: vDir) else { continue }
                let ver = await resolveVersion(executablePath: server, resolvedRoot: vDir.path, fallback: vDir.lastPathComponent)
                results.append(InstalledBinary(id: "\(engine.rawValue)-managedDownload-\(vDir.path)", engine: engine, version: ver, source: .managedDownload, rootDirectory: vDir.path, serverBinaryPath: server, clientBinaryPath: findExecutable(engine.clientBinaryCandidates, in: vDir), requiresRosetta: false))
            }
        }
        return results
    }

    private func scanHomebrewOpt() async -> ([InstalledBinary], [InstalledRuntime]) {
        let fm = FileManager.default, defaults = resolvedDefaultRuntimePaths()
        var bins: [InstalledBinary] = [], rts: [InstalledRuntime] = [], seen = Set<String>()
        for root in ["/opt/homebrew/opt", "/usr/local/opt"] {
            guard let entries = try? fm.contentsOfDirectory(at: URL(fileURLWithPath: root, isDirectory: true), includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) else { continue }
            for entry in entries {
                let name = entry.lastPathComponent
                if let engine = Self.matchEngine(forFormula: name) {
                    let res = entry.resolvingSymlinksInPath()
                    guard seen.insert("db:\(engine.rawValue):\(res.path)").inserted,
                          let server = findExecutable(engine.serverBinaryCandidates, in: res) else { continue }
                    let actual = res.path.contains("/Cellar/") ? res.deletingLastPathComponent().lastPathComponent : name
                    let ver = await resolveVersion(executablePath: server, resolvedRoot: res.path, fallback: Self.extractVersionFromFormula(actual) ?? res.lastPathComponent)
                    bins.append(InstalledBinary(id: "\(engine.rawValue)-homebrew-\(res.path)", engine: engine, version: ver, source: .homebrew, rootDirectory: res.path, serverBinaryPath: server, clientBinaryPath: findExecutable(engine.clientBinaryCandidates, in: res), requiresRosetta: false, formulaName: actual))
                } else if let rt = Self.matchRuntime(forFormula: name) {
                    let res = entry.resolvingSymlinksInPath(), bin = res.appendingPathComponent("bin/\(rt.executableName)").path
                    guard seen.insert("rt:\(rt.rawValue):\(res.path)").inserted, fm.isExecutableFile(atPath: bin) else { continue }
                    let actual = res.path.contains("/Cellar/") ? res.deletingLastPathComponent().lastPathComponent : name
                    let ver = await resolveVersion(executablePath: bin, resolvedRoot: res.path, fallback: Self.extractVersionFromFormula(actual) ?? res.lastPathComponent)
                    rts.append(InstalledRuntime(id: "\(rt.rawValue)-\(res.path)", runtime: rt, version: ver, formulaName: actual, rootDirectory: res.path, binaryPath: bin, isDefault: defaults[rt]?.contains(bin) ?? false))
                }
            }
        }
        return (bins, rts)
    }

    private func resolveVersion(executablePath: String, resolvedRoot: String, fallback: String) async -> String {
        if let v = Self.extractVersionFromCellarPath(resolvedRoot) { return v }
        let key: CacheKey? = (try? FileManager.default.attributesOfItem(atPath: executablePath)).flatMap {
            guard let m = $0[.modificationDate] as? Date, let s = $0[.size] as? NSNumber else { return nil }
            return CacheKey(path: executablePath, mtime: m.timeIntervalSinceReferenceDate, size: s.int64Value)
        }
        if let key, let cached = versionCache[key] { return cached }
        if let res = try? await ProcessRunner.run(executable: executablePath, arguments: ["--version"]),
           let v = Self.extractVersion(fromOutput: res.output, executablePath: executablePath) {
            if let key { versionCache[key] = v }; return v
        }
        return fallback
    }

    private func resolvedDefaultRuntimePaths() -> [DevRuntimeType: Set<String>] {
        Dictionary(uniqueKeysWithValues: DevRuntimeType.allCases.map { rt in
            let paths = ["/opt/homebrew/bin", "/usr/local/bin"].compactMap { dir -> String? in
                let u = URL(fileURLWithPath: "\(dir)/\(rt.executableName)")
                return FileManager.default.isExecutableFile(atPath: u.path) ? u.resolvingSymlinksInPath().path : nil
            }
            return (rt, Set(paths))
        })
    }

    private func findExecutable(_ rels: [String], in root: URL) -> String? {
        rels.map { root.appendingPathComponent($0).path }.first { FileManager.default.isExecutableFile(atPath: $0) }
    }
}
