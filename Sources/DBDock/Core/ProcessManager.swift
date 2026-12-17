import Darwin
import Foundation

actor ProcessManager {
    private var activeProcesses: [UUID: Process] = [:]
    private var logBuffers: [UUID: [String]] = [:]
    private let maxBufferedLines = 600

    /// Starts an instance, initializing its data dir and config as needed, and waits until it accepts connections.
    func start(
        instance: DatabaseInstance,
        layout: InstanceDirectoryLayout,
        onLog: @escaping @Sendable (UUID, String) -> Void,
        onTermination: @escaping @Sendable (UUID, Int32) -> Void
    ) async throws -> Int32 {
        try layout.ensureDirectoriesExist()

        if !PortScanner.isPortAvailable(instance.port) {
            let owner = PortScanner.portOwnerDescription(port: instance.port)
            throw EngineError.portConflict(port: instance.port, owner: owner)
        }

        let engine = EngineRegistry.engine(for: instance.engine)

        if !engine.isInitialized(instance: instance, layout: layout) {
            appendLog(for: instance.id, line: "[DBDock] 首次啟動，正在初始化 \(instance.engine.displayName) 資料目錄…", logURL: layout.serviceLogURL, onLog: onLog)
            do {
                try await engine.initialize(instance: instance, layout: layout)
                appendLog(for: instance.id, line: "[DBDock] 資料目錄初始化完成。", logURL: layout.serviceLogURL, onLog: onLog)
            } catch {
                appendLog(for: instance.id, line: "[DBDock] \(error.localizedDescription)", logURL: layout.serviceLogURL, onLog: onLog)
                throw error
            }
        }

        if !instance.options.lockCustomConfig || !FileManager.default.fileExists(atPath: layout.configFileURL(for: instance.engine).path) {
            try engine.generateConfig(instance: instance, layout: layout)
        }

        let spec = try engine.launchSpec(instance: instance, layout: layout)
        let process = Process()
        process.executableURL = URL(fileURLWithPath: spec.executablePath)
        process.arguments = spec.arguments
        process.currentDirectoryURL = spec.workingDirectory ?? layout.rootURL

        var env = ProcessInfo.processInfo.environment
        for (key, value) in spec.environment {
            env[key] = value
        }
        process.environment = env

        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe

        let instanceID = instance.id
        let logURL = layout.serviceLogURL
        let handle = pipe.fileHandleForReading

        handle.readabilityHandler = { [weak self] fh in
            let data = fh.availableData
            guard !data.isEmpty else {
                fh.readabilityHandler = nil
                return
            }
            if let text = String(data: data, encoding: .utf8) {
                let lines = text.split(whereSeparator: \.isNewline).map(String.init)
                Task {
                    for line in lines {
                        await self?.appendLog(for: instanceID, line: line, logURL: logURL, onLog: onLog)
                    }
                }
            }
        }

        process.terminationHandler = { [weak self] proc in
            handle.readabilityHandler = nil
            let status = proc.terminationStatus
            Task {
                await self?.handleTermination(instanceID: instanceID, pidFileURL: layout.pidFileURL)
                onTermination(instanceID, status)
            }
        }

        appendLog(
            for: instanceID,
            line: "[DBDock] 啟動命令：\(spec.executablePath) \(spec.arguments.joined(separator: " "))",
            logURL: logURL,
            onLog: onLog
        )

        try process.run()
        let pid = process.processIdentifier
        activeProcesses[instanceID] = process
        try String(pid).write(to: layout.pidFileURL, atomically: true, encoding: .utf8)

        // Wait up to 15 seconds for healthCheck to succeed
        for _ in 0..<60 {
            if !process.isRunning {
                throw EngineError.startupTimeout(instance.name)
            }
            if await engine.healthCheck(instance: instance, layout: layout) {
                appendLog(for: instanceID, line: "[DBDock] 服務已就緒 (PID \(pid), Port \(instance.port))。", logURL: logURL, onLog: onLog)
                return pid
            }
            try await Task.sleep(for: .milliseconds(250))
        }

        throw EngineError.startupTimeout(instance.name)
    }

    /// Gracefully stops a running instance (either managed by this session or recovered orphan PID).
    func stop(instance: DatabaseInstance, layout: InstanceDirectoryLayout, knownPID: Int32?) async {
        let engine = EngineRegistry.engine(for: instance.engine)
        let process = activeProcesses[instance.id]
        let pid = process?.processIdentifier ?? knownPID ?? readPID(from: layout.pidFileURL)

        guard let pid, ResourceMonitor.isProcessAlive(pid: pid) else {
            activeProcesses.removeValue(forKey: instance.id)
            try? FileManager.default.removeItem(at: layout.pidFileURL)
            return
        }

        let handled = await engine.gracefulStop(instance: instance, layout: layout, pid: pid)
        if !handled {
            kill(pid, SIGTERM)
        }

        // Wait up to 10 seconds for clean shutdown
        for _ in 0..<40 {
            if !ResourceMonitor.isProcessAlive(pid: pid) {
                break
            }
            try? await Task.sleep(for: .milliseconds(250))
        }

        // Fallback to SIGKILL only if the process refuses to exit
        if ResourceMonitor.isProcessAlive(pid: pid) {
            kill(pid, SIGKILL)
        }

        activeProcesses.removeValue(forKey: instance.id)
        try? FileManager.default.removeItem(at: layout.pidFileURL)
    }

    /// Checks whether a previously recorded PID is still running the expected database binary.
    func recoverRunningPID(for instance: DatabaseInstance, layout: InstanceDirectoryLayout) -> Int32? {
        guard let pid = readPID(from: layout.pidFileURL),
              ResourceMonitor.isProcessAlive(pid: pid) else {
            return nil
        }

        if let actualPath = ResourceMonitor.executablePath(for: pid) {
            let expectedName = URL(fileURLWithPath: instance.serverBinaryPath).lastPathComponent
            let actualName = URL(fileURLWithPath: actualPath).lastPathComponent
            if actualName == expectedName || actualPath.contains(instance.engine.rawValue) {
                return pid
            }
        }
        return nil
    }

    func logs(for instanceID: UUID, layout: InstanceDirectoryLayout) -> [String] {
        if let buffered = logBuffers[instanceID], !buffered.isEmpty {
            return buffered
        }
        guard let content = try? String(contentsOf: layout.serviceLogURL, encoding: .utf8) else {
            return []
        }
        let lines = content.split(whereSeparator: \.isNewline).suffix(maxBufferedLines).map(String.init)
        logBuffers[instanceID] = lines
        return lines
    }

    func clearLogs(for instanceID: UUID, layout: InstanceDirectoryLayout) {
        logBuffers[instanceID] = []
        try? "".write(to: layout.serviceLogURL, atomically: true, encoding: .utf8)
    }

    private func handleTermination(instanceID: UUID, pidFileURL: URL) {
        activeProcesses.removeValue(forKey: instanceID)
        try? FileManager.default.removeItem(at: pidFileURL)
    }

    private func readPID(from url: URL) -> Int32? {
        guard let raw = try? String(contentsOf: url, encoding: .utf8)
            .trimmingCharacters(in: .whitespacesAndNewlines) else {
            return nil
        }
        return Int32(raw)
    }

    private func appendLog(
        for instanceID: UUID,
        line: String,
        logURL: URL,
        onLog: @Sendable (UUID, String) -> Void
    ) {
        var list = logBuffers[instanceID, default: []]
        list.append(line)
        if list.count > maxBufferedLines {
            list.removeFirst(list.count - maxBufferedLines)
        }
        logBuffers[instanceID] = list

        if let data = (line + "\n").data(using: .utf8) {
            if FileManager.default.fileExists(atPath: logURL.path),
               let fileHandle = try? FileHandle(forWritingTo: logURL) {
                fileHandle.seekToEndOfFile()
                fileHandle.write(data)
                try? fileHandle.close()
            } else {
                try? data.write(to: logURL)
            }
        }

        onLog(instanceID, line)
    }
}
