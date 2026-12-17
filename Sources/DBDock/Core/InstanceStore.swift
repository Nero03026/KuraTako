import Foundation
import Observation

@MainActor
@Observable
final class InstanceStore {
    var settings = AppSettings()
    var instances: [DatabaseInstance] = []
    var runtimeStates: [UUID: InstanceRuntimeState] = [:]
    var logsByInstance: [UUID: [String]] = [:]
    var installedBinaries: [InstalledBinary] = []
    var installedRuntimes: [InstalledRuntime] = []
    var remoteManifest: RemoteManifest?
    var downloadProgress: [String: Double] = [:]
    var connectionTestResults: [UUID: ConnectionTestResult] = [:]
    var testingConnectionIDs: Set<UUID> = []
    var isHomebrewAvailable = HomebrewManager.isInstalled
    var activeHomebrewFormula: String?
    var activeHomebrewAction: String?
    var homebrewOutputLines: [String] = []
    var selectedInstanceID: UUID?
    var isScanningBinaries = false
    var bannerMessage: String?

    private(set) var paths: StoragePaths
    private let processManager = ProcessManager()
    private let homebrewManager = HomebrewManager()
    private var binaryManager: BinaryManager
    private var downloadManager: DownloadManager
    private var monitorTask: Task<Void, Never>?

    init(customPaths: StoragePaths? = nil, autoBootstrap: Bool = true) {
        let initial = customPaths ?? StoragePaths()
        self.paths = initial; self.binaryManager = BinaryManager(paths: initial); self.downloadManager = DownloadManager(paths: initial)
        loadSettings()
        if customPaths == nil, let custom = settings.customDataDirectory, !custom.isEmpty {
            let p = StoragePaths(customPath: custom)
            self.paths = p; self.binaryManager = BinaryManager(paths: p); self.downloadManager = DownloadManager(paths: p)
        }
        try? paths.ensureBaseDirectoriesExist()
        loadInstances()
        if autoBootstrap {
            Task { await recoverRunningInstances(); await refreshBinariesAndManifest(); await autoStartConfiguredInstances(); startResourceMonitoring() }
        }
    }

    var runningCount: Int { runtimeStates.values.filter { $0.status == .running }.count }
    var selectedInstance: DatabaseInstance? { instances.first { $0.id == selectedInstanceID } }
    func runtimeState(for id: UUID) -> InstanceRuntimeState { runtimeStates[id] ?? InstanceRuntimeState() }
    func layout(for instance: DatabaseInstance) -> InstanceDirectoryLayout { paths.instanceLayout(for: instance.id) }
    func connectionURL(for instance: DatabaseInstance) -> String { EngineRegistry.engine(for: instance.engine).connectionURL(instance: instance) }
    func cliCommand(for instance: DatabaseInstance) -> String { EngineRegistry.engine(for: instance.engine).cliCommand(instance: instance) }
    func nextSuggestedPort(for engine: DatabaseEngineType) -> Int { PortScanner.nextAvailablePort(startingFrom: engine.defaultPort, excluding: Set(instances.map(\.port))) }

    func instanceReferenceCount(for binary: InstalledBinary) -> Int {
        instances.filter {
            $0.engine == binary.engine && ($0.serverBinaryPath == binary.serverBinaryPath || $0.binaryRootPath == binary.rootDirectory || ($0.binarySource == binary.source && $0.version == binary.version))
        }.count
    }

    // MARK: - Instance CRUD

    func createInstance(name: String, binary: InstalledBinary, port: Int, options: InstanceOptions) throws -> DatabaseInstance {
        guard PortScanner.validPortRange.contains(port) else { throw EngineError.invalidPort(port) }
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let inst = DatabaseInstance(
            id: UUID(), name: trimmed.isEmpty ? "\(binary.engine.displayName) \(binary.version)" : trimmed,
            engine: binary.engine, version: binary.version, binarySource: binary.source,
            binaryRootPath: binary.rootDirectory, serverBinaryPath: binary.serverBinaryPath,
            clientBinaryPath: binary.clientBinaryPath, port: port, options: options, createdAt: Date()
        )
        let layout = paths.instanceLayout(for: inst.id)
        try layout.ensureDirectoriesExist()
        try EngineRegistry.engine(for: inst.engine).generateConfig(instance: inst, layout: layout)
        try saveInstanceMeta(inst, layout: layout)
        instances.append(inst); runtimeStates[inst.id] = InstanceRuntimeState(); selectedInstanceID = inst.id
        return inst
    }

    func updateInstance(_ updated: DatabaseInstance) {
        guard let idx = instances.firstIndex(where: { $0.id == updated.id }) else { return }
        instances[idx] = updated; try? saveInstanceMeta(updated, layout: paths.instanceLayout(for: updated.id))
    }

    func deleteInstance(_ instance: DatabaseInstance) async {
        await stopInstance(instance, forceProcessStop: true)
        try? FileManager.default.removeItem(at: paths.instanceLayout(for: instance.id).rootURL)
        instances.removeAll { $0.id == instance.id }; runtimeStates.removeValue(forKey: instance.id)
        logsByInstance.removeValue(forKey: instance.id); connectionTestResults.removeValue(forKey: instance.id)
        testingConnectionIDs.remove(instance.id)
        if selectedInstanceID == instance.id { selectedInstanceID = instances.first?.id }
    }

    // MARK: - Lifecycle & Logs

    func startInstance(_ instance: DatabaseInstance) async {
        var state = runtimeState(for: instance.id)
        guard !state.isActive else { return }
        state.status = .starting; state.lastError = nil; runtimeStates[instance.id] = state
        let id = instance.id
        do {
            let pid = try await processManager.start(
                instance: instance, layout: paths.instanceLayout(for: id),
                onLogs: { [weak self] targetID, lines in Task { @MainActor in self?.appendLogLines(for: targetID, lines: lines) } },
                onTermination: { [weak self] targetID, code in
                    Task { @MainActor in
                        guard let self else { return }
                        var cur = self.runtimeState(for: targetID)
                        cur.status = cur.status == .stopping ? .stopped : (code == 0 ? .stopped : .error)
                        if cur.status == .error { cur.lastError = "行程異常結束（exit code \(code)）" }
                        cur.pid = nil; cur.memoryBytes = 0; cur.activeConnections = []; cur.startedAt = nil
                        self.runtimeStates[targetID] = cur
                    }
                }
            )
            if await processManager.isActive(id) {
                var running = runtimeState(for: id)
                running.status = .running; running.pid = pid; running.startedAt = Date(); running.lastError = nil
                runtimeStates[id] = running
            }
        } catch {
            var err = runtimeState(for: id); err.status = .error; err.pid = nil; err.lastError = error.localizedDescription
            runtimeStates[id] = err; bannerMessage = error.localizedDescription
        }
    }

    func stopInstance(_ instance: DatabaseInstance, forceProcessStop: Bool = false) async {
        var state = runtimeState(for: instance.id)
        guard forceProcessStop || state.isActive else { return }
        state.status = .stopping; runtimeStates[instance.id] = state
        await processManager.stop(instance: instance, layout: paths.instanceLayout(for: instance.id), knownPID: state.pid)
        runtimeStates[instance.id] = InstanceRuntimeState(status: .stopped, dataSizeBytes: state.dataSizeBytes)
        connectionTestResults.removeValue(forKey: instance.id)
    }

    func restartInstance(_ instance: DatabaseInstance) async { await stopInstance(instance); await startInstance(instance) }

    func startAll() async {
        let targets = instances.filter { runtimeState(for: $0.id).status != .running }
        await withTaskGroup(of: Void.self) { g in for i in targets { g.addTask { await self.startInstance(i) } } }
    }

    func stopAll() async {
        let targets = instances.filter { runtimeState(for: $0.id).isActive }
        await withTaskGroup(of: Void.self) { g in for i in targets { g.addTask { await self.stopInstance(i) } } }
    }

    func testConnection(for instance: DatabaseInstance) async {
        guard testingConnectionIDs.insert(instance.id).inserted else { return }
        defer { testingConnectionIDs.remove(instance.id) }
        connectionTestResults[instance.id] = await EngineRegistry.engine(for: instance.engine).testConnection(instance: instance, layout: paths.instanceLayout(for: instance.id))
        let state = runtimeState(for: instance.id)
        if state.status == .running {
            let port = instance.port, pid = state.pid
            let conns = await Task.detached(priority: .utility) { PortScanner.activeClientConnections(port: port, serverPID: pid) }.value
            var latest = runtimeState(for: instance.id)
            if latest.status == .running { latest.activeConnections = conns; runtimeStates[instance.id] = latest }
        }
    }

    func loadLogs(for instance: DatabaseInstance) async { logsByInstance[instance.id] = await processManager.logs(for: instance.id, layout: paths.instanceLayout(for: instance.id)) }
    func clearLogs(for instance: DatabaseInstance) async { await processManager.clearLogs(for: instance.id, layout: paths.instanceLayout(for: instance.id)); logsByInstance[instance.id] = [] }

    // MARK: - Binaries, Runtimes & Homebrew

    func refreshBinariesAndManifest() async {
        isScanningBinaries = true; defer { isScanningBinaries = false }
        isHomebrewAvailable = HomebrewManager.isInstalled
        async let scan = binaryManager.scanAll(includeHomebrew: settings.autoScanHomebrew)
        async let manifest = binaryManager.loadManifest(from: settings.manifestURL)
        (installedBinaries, installedRuntimes) = await scan
        remoteManifest = await manifest
    }

    func isHomebrewFormulaInstalled(_ spec: HomebrewFormulaSpec) -> Bool {
        installedBinaries.contains { $0.source == .homebrew && $0.formulaName == spec.shortFormulaName } || HomebrewManager.isFormulaInstalled(shortFormulaName: spec.shortFormulaName)
    }

    func isRuntimeFormulaInstalled(_ spec: RuntimeFormulaSpec) -> Bool {
        installedRuntimes.contains { $0.runtime == spec.owner && $0.formulaName == spec.shortFormulaName } || HomebrewManager.isFormulaInstalled(shortFormulaName: spec.shortFormulaName)
    }

    func installFormula<Owner: Hashable & Sendable>(_ spec: FormulaSpec<Owner>, displayName: String) async {
        await runHomebrewTask(spec.formula, "安裝", enableAutoScan: true, "已透過 Homebrew 安裝 \(displayName) \(spec.displayVersion)") { try await self.homebrewManager.installFormula(formula: spec.formula, tap: spec.tap, onOutput: $0) }
    }

    func uninstallHomebrewBinary(_ binary: InstalledBinary) async {
        guard binary.source == .homebrew, let f = binary.formulaName else { return }
        guard instanceReferenceCount(for: binary) == 0 else { bannerMessage = "仍有實例正在使用 \(binary.engine.displayName) \(binary.version)，請先刪除或遷移實例。"; return }
        await runHomebrewTask(f, "移除", "已透過 Homebrew 移除 \(f)") { try await self.homebrewManager.uninstall(formulaName: f, onOutput: $0) }
    }

    func uninstallRuntime(_ rt: InstalledRuntime) async {
        await runHomebrewTask(rt.formulaName, "移除", "已透過 Homebrew 移除 \(rt.formulaName)") { try await self.homebrewManager.uninstall(formulaName: rt.formulaName, onOutput: $0) }
    }

    func setDefaultRuntime(_ rt: InstalledRuntime) async {
        let siblings = installedRuntimes.filter { $0.runtime == rt.runtime }.map(\.formulaName)
        await runHomebrewTask(rt.formulaName, "切換預設", "已將系統預設 \(rt.runtime.displayName) 切換為 \(rt.version)（\(rt.formulaName)）") { try await self.homebrewManager.switchDefaultFormula(targetFormula: rt.formulaName, otherInstalledFormulas: siblings, onOutput: $0) }
    }

    func clearHomebrewOutput() { if activeHomebrewFormula == nil { homebrewOutputLines = [] } }

    func downloadRemoteBinary(engine: DatabaseEngineType, entry: RemoteBinaryEntry) async {
        let key = "\(engine.rawValue)-\(entry.version)"; downloadProgress[key] = 0.01
        do {
            _ = try await downloadManager.downloadAndInstall(engine: engine, entry: entry) { [weak self] p in Task { @MainActor in self?.downloadProgress[key] = p } }
            downloadProgress.removeValue(forKey: key); await refreshBinariesAndManifest(); bannerMessage = "已安裝 \(engine.displayName) \(entry.version)"
        } catch { downloadProgress.removeValue(forKey: key); bannerMessage = error.localizedDescription }
    }

    func removeManagedBinary(_ binary: InstalledBinary) async {
        guard binary.source == .managedDownload else { return }
        guard instanceReferenceCount(for: binary) == 0 else { bannerMessage = "仍有實例正在使用 \(binary.engine.displayName) \(binary.version)，請先刪除或遷移實例。"; return }
        do { try await binaryManager.removeManagedBinary(engine: binary.engine, version: binary.version); await refreshBinariesAndManifest() }
        catch { bannerMessage = error.localizedDescription }
    }

    func saveSettings() {
        let enc = JSONEncoder(); enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        if let d = try? enc.encode(settings) { try? paths.ensureBaseDirectoriesExist(); try? d.write(to: paths.settingsFileURL, options: .atomic) }
    }

    // MARK: - Internal

    private func runHomebrewTask(_ formula: String, _ action: String, enableAutoScan: Bool = false, _ success: String, op: (@escaping @Sendable (String) -> Void) async throws -> Void) async {
        guard activeHomebrewFormula == nil else { bannerMessage = "目前已有 Homebrew 任務執行中，請稍候完成。"; return }
        activeHomebrewFormula = formula; activeHomebrewAction = action; homebrewOutputLines = []; bannerMessage = nil
        do {
            try await op { [weak self] line in Task { @MainActor in
                guard let self else { return }
                self.homebrewOutputLines.append(line)
                if self.homebrewOutputLines.count > 250 { self.homebrewOutputLines.removeFirst(self.homebrewOutputLines.count - 250) }
            } }
            activeHomebrewFormula = nil; activeHomebrewAction = nil
            if enableAutoScan && !settings.autoScanHomebrew { settings.autoScanHomebrew = true; saveSettings() }
            await refreshBinariesAndManifest(); bannerMessage = success
        } catch { activeHomebrewFormula = nil; activeHomebrewAction = nil; bannerMessage = error.localizedDescription }
    }

    private func appendLogLines(for id: UUID, lines: [String]) {
        var list = logsByInstance[id, default: []]; list.append(contentsOf: lines)
        if list.count > 600 { list.removeFirst(list.count - 600) }
        logsByInstance[id] = list
    }

    private func loadSettings() {
        if let d = try? Data(contentsOf: paths.settingsFileURL), let s = try? JSONDecoder().decode(AppSettings.self, from: d) { settings = s }
    }

    private func loadInstances() {
        guard let dirs = try? FileManager.default.contentsOfDirectory(at: paths.instancesURL, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) else { return }
        let dec = JSONDecoder(); dec.dateDecodingStrategy = .iso8601
        instances = dirs.compactMap { (try? Data(contentsOf: $0.appendingPathComponent("meta.json"))).flatMap { try? dec.decode(DatabaseInstance.self, from: $0) } }.sorted { $0.createdAt < $1.createdAt }
        instances.forEach { runtimeStates[$0.id] = InstanceRuntimeState() }
        if selectedInstanceID == nil { selectedInstanceID = instances.first?.id }
    }

    private func saveInstanceMeta(_ inst: DatabaseInstance, layout: InstanceDirectoryLayout) throws {
        let enc = JSONEncoder(); enc.outputFormatting = [.prettyPrinted, .sortedKeys]; enc.dateEncodingStrategy = .iso8601
        try enc.encode(inst).write(to: layout.metaFileURL, options: .atomic)
    }

    private func recoverRunningInstances() async {
        for inst in instances {
            if let pid = await processManager.recoverRunningPID(for: inst, layout: paths.instanceLayout(for: inst.id)) {
                runtimeStates[inst.id] = InstanceRuntimeState(status: .running, pid: pid, memoryBytes: ResourceMonitor.residentMemoryBytes(for: pid))
            }
        }
    }

    private func autoStartConfiguredInstances() async {
        let targets = instances.filter { $0.options.autoStart && runtimeState(for: $0.id).status == .stopped }
        await withTaskGroup(of: Void.self) { g in for i in targets { g.addTask { await self.startInstance(i) } } }
    }

    private func startResourceMonitoring() {
        monitorTask?.cancel()
        monitorTask = Task { [weak self] in
            var tick = 0
            while !Task.isCancelled {
                guard let self else { break }
                let snap = self.instances.map { ($0.id, $0.port, self.runtimeState(for: $0.id), self.paths.instanceLayout(for: $0.id).dataURL) }
                let refreshDisk = (tick % 5 == 0); tick += 1
                var portMap: [Int: Int32?] = [:], aliveMem: [UUID: UInt64?] = [:]
                for (id, port, st, _) in snap where st.status == .running {
                    guard let pid = st.pid else { continue }
                    if ResourceMonitor.isProcessAlive(pid: pid) { portMap[port] = pid; aliveMem[id] = ResourceMonitor.residentMemoryBytes(for: pid) }
                    else { aliveMem[id] = nil }
                }
                let (connsByPort, sizesByID) = await Task.detached(priority: .utility) {
                    let c = portMap.isEmpty ? [:] : PortScanner.activeClientConnections(forPorts: portMap)
                    var sz: [UUID: Int64] = [:]; if refreshDisk { for s in snap { sz[s.0] = StoragePaths.directorySizeBytes(at: s.3) } }
                    return (c, sz)
                }.value
                for (id, port, _, _) in snap {
                    var latest = self.runtimeState(for: id)
                    if let sz = sizesByID[id] { latest.dataSizeBytes = sz }
                    if let memOpt = aliveMem[id], latest.status == .running {
                        if let mem = memOpt { latest.memoryBytes = mem; latest.activeConnections = connsByPort[port] ?? [] }
                        else { latest = InstanceRuntimeState(status: .stopped, dataSizeBytes: latest.dataSizeBytes) }
                    }
                    self.runtimeStates[id] = latest
                }
                try? await Task.sleep(for: .seconds(3))
            }
        }
    }
}
