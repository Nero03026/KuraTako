import Foundation
import Observation

@MainActor
@Observable
final class InstanceStore {
    var settings: AppSettings = AppSettings()
    var instances: [DatabaseInstance] = []
    var runtimeStates: [UUID: InstanceRuntimeState] = [:]
    var logsByInstance: [UUID: [String]] = [:]

    var installedBinaries: [InstalledBinary] = []
    var installedRuntimes: [InstalledRuntime] = []
    var remoteManifest: RemoteManifest?
    var downloadProgress: [String: Double] = [:]
    var connectionTestResults: [UUID: ConnectionTestResult] = [:]
    var testingConnectionIDs: Set<UUID> = []

    var isHomebrewAvailable: Bool = HomebrewManager.isInstalled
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

    init() {
        let defaultPaths = StoragePaths()
        self.paths = defaultPaths
        self.binaryManager = BinaryManager(paths: defaultPaths)
        self.downloadManager = DownloadManager(paths: defaultPaths)

        loadSettings()
        if let custom = settings.customDataDirectory, !custom.isEmpty {
            let customPaths = StoragePaths(customPath: custom)
            self.paths = customPaths
            self.binaryManager = BinaryManager(paths: customPaths)
            self.downloadManager = DownloadManager(paths: customPaths)
        }

        try? paths.ensureBaseDirectoriesExist()
        loadInstances()

        Task {
            await recoverRunningInstances()
            await refreshBinariesAndManifest()
            await autoStartConfiguredInstances()
            startResourceMonitoring()
        }
    }

    // MARK: - Computed Helpers

    var runningCount: Int {
        runtimeStates.values.filter { $0.status == .running }.count
    }

    var selectedInstance: DatabaseInstance? {
        instances.first { $0.id == selectedInstanceID }
    }

    func runtimeState(for id: UUID) -> InstanceRuntimeState {
        runtimeStates[id] ?? InstanceRuntimeState()
    }

    func layout(for instance: DatabaseInstance) -> InstanceDirectoryLayout {
        paths.instanceLayout(for: instance.id)
    }

    func nextSuggestedPort(for engine: DatabaseEngineType) -> Int {
        let reserved = Set(instances.map(\.port))
        return PortScanner.nextAvailablePort(startingFrom: engine.defaultPort, excluding: reserved)
    }

    func instanceReferenceCount(for engine: DatabaseEngineType, version: String) -> Int {
        instances.filter { $0.engine == engine && $0.version == version }.count
    }

    func connectionURL(for instance: DatabaseInstance) -> String {
        EngineRegistry.engine(for: instance.engine).connectionURL(instance: instance)
    }

    func cliCommand(for instance: DatabaseInstance) -> String {
        EngineRegistry.engine(for: instance.engine).cliCommand(instance: instance)
    }

    // MARK: - Instance CRUD

    func createInstance(
        name: String,
        binary: InstalledBinary,
        port: Int,
        options: InstanceOptions
    ) throws -> DatabaseInstance {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let finalName = trimmed.isEmpty ? "\(binary.engine.displayName) \(binary.version)" : trimmed

        let instance = DatabaseInstance(
            id: UUID(),
            name: finalName,
            engine: binary.engine,
            version: binary.version,
            binarySource: binary.source,
            binaryRootPath: binary.rootDirectory,
            serverBinaryPath: binary.serverBinaryPath,
            clientBinaryPath: binary.clientBinaryPath,
            port: port,
            options: options,
            createdAt: Date()
        )

        let layout = paths.instanceLayout(for: instance.id)
        try layout.ensureDirectoriesExist()

        let engine = EngineRegistry.engine(for: instance.engine)
        try engine.generateConfig(instance: instance, layout: layout)
        try saveInstanceMeta(instance, layout: layout)

        instances.append(instance)
        runtimeStates[instance.id] = InstanceRuntimeState()
        selectedInstanceID = instance.id
        return instance
    }

    func updateInstance(_ updated: DatabaseInstance) {
        guard let idx = instances.firstIndex(where: { $0.id == updated.id }) else { return }
        instances[idx] = updated
        let layout = paths.instanceLayout(for: updated.id)
        try? saveInstanceMeta(updated, layout: layout)
    }

    func deleteInstance(_ instance: DatabaseInstance) async {
        await stopInstance(instance)
        let layout = paths.instanceLayout(for: instance.id)
        try? FileManager.default.removeItem(at: layout.rootURL)

        instances.removeAll { $0.id == instance.id }
        runtimeStates.removeValue(forKey: instance.id)
        logsByInstance.removeValue(forKey: instance.id)
        connectionTestResults.removeValue(forKey: instance.id)
        testingConnectionIDs.remove(instance.id)
        if selectedInstanceID == instance.id {
            selectedInstanceID = instances.first?.id
        }
    }

    // MARK: - Lifecycle Actions

    func startInstance(_ instance: DatabaseInstance) async {
        var state = runtimeState(for: instance.id)
        guard state.status != .running && state.status != .starting else { return }

        state.status = .starting
        state.lastError = nil
        runtimeStates[instance.id] = state

        let layout = paths.instanceLayout(for: instance.id)
        let instanceID = instance.id

        do {
            let pid = try await processManager.start(
                instance: instance,
                layout: layout,
                onLog: { [weak self] id, line in
                    Task { @MainActor in
                        self?.appendLogLine(for: id, line: line)
                    }
                },
                onTermination: { [weak self] id, exitCode in
                    Task { @MainActor in
                        guard let self else { return }
                        var current = self.runtimeState(for: id)
                        if current.status != .stopping {
                            current.status = exitCode == 0 ? .stopped : .error
                            if exitCode != 0 {
                                current.lastError = "行程異常結束（exit code \(exitCode)）"
                            }
                        } else {
                            current.status = .stopped
                        }
                        current.pid = nil
                        current.memoryBytes = 0
                        current.startedAt = nil
                        self.runtimeStates[id] = current
                    }
                }
            )

            var runningState = runtimeState(for: instanceID)
            runningState.status = .running
            runningState.pid = pid
            runningState.startedAt = Date()
            runningState.lastError = nil
            runtimeStates[instanceID] = runningState
        } catch {
            var errState = runtimeState(for: instanceID)
            errState.status = .error
            errState.pid = nil
            errState.lastError = error.localizedDescription
            runtimeStates[instanceID] = errState
            bannerMessage = error.localizedDescription
        }
    }

    func stopInstance(_ instance: DatabaseInstance) async {
        var state = runtimeState(for: instance.id)
        guard state.status == .running || state.status == .starting else { return }

        state.status = .stopping
        runtimeStates[instance.id] = state

        let layout = paths.instanceLayout(for: instance.id)
        await processManager.stop(instance: instance, layout: layout, knownPID: state.pid)

        runtimeStates[instance.id] = InstanceRuntimeState(status: .stopped)
        connectionTestResults.removeValue(forKey: instance.id)
    }

    func testConnection(for instance: DatabaseInstance) async {
        guard !testingConnectionIDs.contains(instance.id) else { return }
        testingConnectionIDs.insert(instance.id)
        defer { testingConnectionIDs.remove(instance.id) }

        let engine = EngineRegistry.engine(for: instance.engine)
        let layout = paths.instanceLayout(for: instance.id)
        let result = await engine.testConnection(instance: instance, layout: layout)
        connectionTestResults[instance.id] = result

        var state = runtimeState(for: instance.id)
        if state.status == .running {
            let port = instance.port
            let pid = state.pid
            let connections = await Task.detached(priority: .utility) {
                PortScanner.activeClientConnections(port: port, serverPID: pid)
            }.value
            state.activeConnections = connections
            runtimeStates[instance.id] = state
        }
    }

    func restartInstance(_ instance: DatabaseInstance) async {
        await stopInstance(instance)
        await startInstance(instance)
    }

    func startAll() async {
        for instance in instances {
            if runtimeState(for: instance.id).status != .running {
                await startInstance(instance)
            }
        }
    }

    func stopAll() async {
        for instance in instances {
            if runtimeState(for: instance.id).isActive {
                await stopInstance(instance)
            }
        }
    }

    // MARK: - Logs

    func loadLogs(for instance: DatabaseInstance) async {
        let layout = paths.instanceLayout(for: instance.id)
        let lines = await processManager.logs(for: instance.id, layout: layout)
        logsByInstance[instance.id] = lines
    }

    func clearLogs(for instance: DatabaseInstance) async {
        let layout = paths.instanceLayout(for: instance.id)
        await processManager.clearLogs(for: instance.id, layout: layout)
        logsByInstance[instance.id] = []
    }

    // MARK: - Binaries & Remote Downloads

    func refreshBinariesAndManifest() async {
        isScanningBinaries = true
        defer { isScanningBinaries = false }

        isHomebrewAvailable = HomebrewManager.isInstalled
        let scanned = await binaryManager.scanInstalledBinaries(includeHomebrew: settings.autoScanHomebrew)
        installedBinaries = scanned
        installedRuntimes = settings.autoScanHomebrew ? await binaryManager.scanInstalledRuntimes() : []
        remoteManifest = await binaryManager.loadManifest(from: settings.manifestURL)
    }

    func isRuntimeFormulaInstalled(_ spec: RuntimeFormulaSpec) -> Bool {
        if installedRuntimes.contains(where: { $0.runtime == spec.runtime && $0.formulaName == spec.shortFormulaName }) {
            return true
        }
        return HomebrewManager.isRuntimeFormulaInstalled(spec)
    }

    func installRuntimeFormula(_ spec: RuntimeFormulaSpec) async {
        guard activeHomebrewFormula == nil else {
            bannerMessage = "目前已有 Homebrew 任務執行中，請稍候完成。"
            return
        }

        activeHomebrewFormula = spec.formula
        activeHomebrewAction = "安裝"
        homebrewOutputLines = []
        bannerMessage = nil

        do {
            try await homebrewManager.install(spec: spec) { [weak self] line in
                Task { @MainActor in
                    self?.appendHomebrewOutput(line)
                }
            }
            activeHomebrewFormula = nil
            activeHomebrewAction = nil
            if !settings.autoScanHomebrew {
                settings.autoScanHomebrew = true
                saveSettings()
            }
            await refreshBinariesAndManifest()
            bannerMessage = "已透過 Homebrew 安裝 \(spec.runtime.displayName) \(spec.displayVersion)"
        } catch {
            activeHomebrewFormula = nil
            activeHomebrewAction = nil
            bannerMessage = error.localizedDescription
        }
    }

    func uninstallRuntime(_ runtime: InstalledRuntime) async {
        guard activeHomebrewFormula == nil else {
            bannerMessage = "目前已有 Homebrew 任務執行中，請稍候完成。"
            return
        }

        activeHomebrewFormula = runtime.formulaName
        activeHomebrewAction = "移除"
        homebrewOutputLines = []
        bannerMessage = nil

        do {
            try await homebrewManager.uninstall(formulaName: runtime.formulaName) { [weak self] line in
                Task { @MainActor in
                    self?.appendHomebrewOutput(line)
                }
            }
            activeHomebrewFormula = nil
            activeHomebrewAction = nil
            await refreshBinariesAndManifest()
            bannerMessage = "已透過 Homebrew 移除 \(runtime.formulaName)"
        } catch {
            activeHomebrewFormula = nil
            activeHomebrewAction = nil
            bannerMessage = error.localizedDescription
        }
    }

    func setDefaultRuntime(_ runtime: InstalledRuntime) async {
        guard activeHomebrewFormula == nil else {
            bannerMessage = "目前已有 Homebrew 任務執行中，請稍候完成。"
            return
        }

        let siblingFormulas = installedRuntimes
            .filter { $0.runtime == runtime.runtime }
            .map(\.formulaName)

        activeHomebrewFormula = runtime.formulaName
        activeHomebrewAction = "切換預設"
        homebrewOutputLines = []
        bannerMessage = nil

        do {
            try await homebrewManager.switchDefaultFormula(
                targetFormula: runtime.formulaName,
                otherInstalledFormulas: siblingFormulas
            ) { [weak self] line in
                Task { @MainActor in
                    self?.appendHomebrewOutput(line)
                }
            }
            activeHomebrewFormula = nil
            activeHomebrewAction = nil
            await refreshBinariesAndManifest()
            bannerMessage = "已將系統預設 \(runtime.runtime.displayName) 切換為 \(runtime.version)（\(runtime.formulaName)）"
        } catch {
            activeHomebrewFormula = nil
            activeHomebrewAction = nil
            bannerMessage = error.localizedDescription
        }
    }

    func isHomebrewFormulaInstalled(_ spec: HomebrewFormulaSpec) -> Bool {
        if installedBinaries.contains(where: { $0.source == .homebrew && $0.formulaName == spec.shortFormulaName }) {
            return true
        }
        return HomebrewManager.isFormulaInstalled(spec)
    }

    func installHomebrewFormula(_ spec: HomebrewFormulaSpec) async {
        guard activeHomebrewFormula == nil else {
            bannerMessage = "目前已有 Homebrew 任務執行中，請稍候完成。"
            return
        }

        activeHomebrewFormula = spec.formula
        activeHomebrewAction = "安裝"
        homebrewOutputLines = []
        bannerMessage = nil

        do {
            try await homebrewManager.install(spec: spec) { [weak self] line in
                Task { @MainActor in
                    self?.appendHomebrewOutput(line)
                }
            }
            activeHomebrewFormula = nil
            activeHomebrewAction = nil
            if !settings.autoScanHomebrew {
                settings.autoScanHomebrew = true
                saveSettings()
            }
            await refreshBinariesAndManifest()
            bannerMessage = "已透過 Homebrew 安裝 \(spec.engine.displayName) \(spec.displayVersion)"
        } catch {
            activeHomebrewFormula = nil
            activeHomebrewAction = nil
            bannerMessage = error.localizedDescription
        }
    }

    func uninstallHomebrewBinary(_ binary: InstalledBinary) async {
        guard binary.source == .homebrew, let formula = binary.formulaName else { return }
        guard activeHomebrewFormula == nil else {
            bannerMessage = "目前已有 Homebrew 任務執行中，請稍候完成。"
            return
        }
        if instanceReferenceCount(for: binary.engine, version: binary.version) > 0 {
            bannerMessage = "仍有實例正在使用 \(binary.engine.displayName) \(binary.version)，請先刪除或遷移實例。"
            return
        }

        activeHomebrewFormula = formula
        activeHomebrewAction = "移除"
        homebrewOutputLines = []
        bannerMessage = nil

        do {
            try await homebrewManager.uninstall(formulaName: formula) { [weak self] line in
                Task { @MainActor in
                    self?.appendHomebrewOutput(line)
                }
            }
            activeHomebrewFormula = nil
            activeHomebrewAction = nil
            await refreshBinariesAndManifest()
            bannerMessage = "已透過 Homebrew 移除 \(formula)"
        } catch {
            activeHomebrewFormula = nil
            activeHomebrewAction = nil
            bannerMessage = error.localizedDescription
        }
    }

    func clearHomebrewOutput() {
        guard activeHomebrewFormula == nil else { return }
        homebrewOutputLines = []
    }

    private func appendHomebrewOutput(_ line: String) {
        homebrewOutputLines.append(line)
        if homebrewOutputLines.count > 250 {
            homebrewOutputLines.removeFirst(homebrewOutputLines.count - 250)
        }
    }

    func downloadRemoteBinary(engine: DatabaseEngineType, entry: RemoteBinaryEntry) async {
        let key = "\(engine.rawValue)-\(entry.version)"
        downloadProgress[key] = 0.01

        do {
            _ = try await downloadManager.downloadAndInstall(engine: engine, entry: entry) { [weak self] progress in
                Task { @MainActor in
                    self?.downloadProgress[key] = progress
                }
            }
            downloadProgress.removeValue(forKey: key)
            await refreshBinariesAndManifest()
            bannerMessage = "已安裝 \(engine.displayName) \(entry.version)"
        } catch {
            downloadProgress.removeValue(forKey: key)
            bannerMessage = error.localizedDescription
        }
    }

    func removeManagedBinary(_ binary: InstalledBinary) async {
        guard binary.source == .managedDownload else { return }
        if instanceReferenceCount(for: binary.engine, version: binary.version) > 0 {
            bannerMessage = "仍有實例正在使用 \(binary.engine.displayName) \(binary.version)，請先刪除或遷移實例。"
            return
        }
        do {
            try await binaryManager.removeManagedBinary(engine: binary.engine, version: binary.version)
            await refreshBinariesAndManifest()
        } catch {
            bannerMessage = error.localizedDescription
        }
    }

    // MARK: - Settings Persistence

    func saveSettings() {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        if let data = try? encoder.encode(settings) {
            try? paths.ensureBaseDirectoriesExist()
            try? data.write(to: paths.settingsFileURL, options: .atomic)
        }
    }

    private func loadSettings() {
        guard let data = try? Data(contentsOf: paths.settingsFileURL),
              let decoded = try? JSONDecoder().decode(AppSettings.self, from: data) else {
            return
        }
        settings = decoded
    }

    private func loadInstances() {
        let fm = FileManager.default
        guard let dirs = try? fm.contentsOfDirectory(
            at: paths.instancesURL,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        ) else {
            return
        }

        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601

        var loaded: [DatabaseInstance] = []
        for dir in dirs {
            let metaURL = dir.appendingPathComponent("meta.json")
            guard let data = try? Data(contentsOf: metaURL),
                  let instance = try? decoder.decode(DatabaseInstance.self, from: data) else {
                continue
            }
            loaded.append(instance)
            runtimeStates[instance.id] = InstanceRuntimeState()
        }

        instances = loaded.sorted { $0.createdAt < $1.createdAt }
        if selectedInstanceID == nil {
            selectedInstanceID = instances.first?.id
        }
    }

    private func saveInstanceMeta(_ instance: DatabaseInstance, layout: InstanceDirectoryLayout) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        let data = try encoder.encode(instance)
        try data.write(to: layout.metaFileURL, options: .atomic)
    }

    private func recoverRunningInstances() async {
        for instance in instances {
            let layout = paths.instanceLayout(for: instance.id)
            if let pid = await processManager.recoverRunningPID(for: instance, layout: layout) {
                runtimeStates[instance.id] = InstanceRuntimeState(
                    status: .running,
                    pid: pid,
                    memoryBytes: ResourceMonitor.residentMemoryBytes(for: pid),
                    lastError: nil,
                    startedAt: nil
                )
            }
        }
    }

    private func autoStartConfiguredInstances() async {
        for instance in instances where instance.options.autoStart {
            if runtimeState(for: instance.id).status == .stopped {
                await startInstance(instance)
            }
        }
    }

    private func startResourceMonitoring() {
        monitorTask?.cancel()
        monitorTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(3))
                guard let self else { break }
                for instance in self.instances {
                    var state = self.runtimeState(for: instance.id)
                    if state.status == .running, let pid = state.pid {
                        if ResourceMonitor.isProcessAlive(pid: pid) {
                            state.memoryBytes = ResourceMonitor.residentMemoryBytes(for: pid)
                            let port = instance.port
                            let connections = await Task.detached(priority: .utility) {
                                PortScanner.activeClientConnections(port: port, serverPID: pid)
                            }.value
                            var latest = self.runtimeState(for: instance.id)
                            if latest.status == .running {
                                latest.memoryBytes = state.memoryBytes
                                latest.activeConnections = connections
                                self.runtimeStates[instance.id] = latest
                            }
                        } else {
                            self.runtimeStates[instance.id] = InstanceRuntimeState(status: .stopped)
                        }
                    }
                }
            }
        }
    }

    private func appendLogLine(for id: UUID, line: String) {
        var list = logsByInstance[id, default: []]
        list.append(line)
        if list.count > 600 {
            list.removeFirst(list.count - 600)
        }
        logsByInstance[id] = list
    }
}
