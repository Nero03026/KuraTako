import Darwin
import Foundation
import os

actor ProcessManager {
    private var activeProcesses: [UUID: Process] = [:]
    private var logBuffers: [UUID: RingBuffer<String>] = [:]
    private var logFDs: [UUID: Int32] = [:]
    private let maxBufferedLines = 600

    func isActive(_ id: UUID) -> Bool { activeProcesses[id]?.isRunning == true }

    func start(instance: DatabaseInstance, layout: InstanceDirectoryLayout, onLogs: @escaping @Sendable (UUID, [String]) -> Void, onTermination: @escaping @Sendable (UUID, Int32) -> Void) async throws -> Int32 {
        guard PortScanner.validPortRange.contains(instance.port) else { throw EngineError.invalidPort(instance.port) }
        try layout.ensureDirectoriesExist()
        if !PortScanner.isPortAvailable(instance.port) {
            throw EngineError.portConflict(port: instance.port, owner: PortScanner.portOwnerDescription(port: instance.port))
        }

        let engine = EngineRegistry.engine(for: instance.engine)
        if !engine.isInitialized(instance: instance, layout: layout) {
            appendLogLines(["[DBDock] 首次啟動，正在初始化 \(instance.engine.displayName) 資料目錄…"], for: instance.id, logURL: layout.serviceLogURL, onLogs: onLogs)
            do {
                try await engine.initialize(instance: instance, layout: layout)
                appendLogLines(["[DBDock] 資料目錄初始化完成。"], for: instance.id, logURL: layout.serviceLogURL, onLogs: onLogs)
            } catch {
                appendLogLines(["[DBDock] \(error.localizedDescription)"], for: instance.id, logURL: layout.serviceLogURL, onLogs: onLogs)
                throw error
            }
        }
        if !instance.options.lockCustomConfig || !FileManager.default.fileExists(atPath: layout.configFileURL(for: instance.engine).path) {
            try engine.generateConfig(instance: instance, layout: layout)
        }

        let spec = try engine.launchSpec(instance: instance, layout: layout)
        let process = Process(), pipe = Pipe()
        process.executableURL = URL(fileURLWithPath: spec.executablePath)
        process.arguments = spec.arguments
        process.currentDirectoryURL = spec.workingDirectory ?? layout.rootURL
        var env = ProcessInfo.processInfo.environment
        for (k, v) in spec.environment { env[k] = v }
        process.environment = env
        process.standardOutput = pipe; process.standardError = pipe

        let fh = pipe.fileHandleForReading, id = instance.id, logURL = layout.serviceLogURL
        let acc = OSAllocatedUnfairLock(initialState: LineAccumulator())

        fh.readabilityHandler = { [weak self] h in
            let data = h.availableData
            guard !data.isEmpty else { h.readabilityHandler = nil; return }
            let lines = acc.withLock { $0.append(data) }
            guard !lines.isEmpty else { return }
            Task { await self?.appendLogLines(lines, for: id, logURL: logURL, onLogs: onLogs) }
        }
        process.terminationHandler = { [weak self] proc in
            fh.readabilityHandler = nil
            let rem = fh.readDataToEndOfFile()
            let drained = acc.withLock { a -> [String] in var o = a.append(rem); if let t = a.flush() { o.append(t) }; return o }
            try? fh.close()
            let status = proc.terminationStatus
            Task {
                if !drained.isEmpty { await self?.appendLogLines(drained, for: id, logURL: logURL, onLogs: onLogs) }
                await self?.handleTermination(instanceID: id, process: proc, pidFileURL: layout.pidFileURL)
                onTermination(id, status)
            }
        }

        appendLogLines(["[DBDock] 啟動命令：\(spec.executablePath) \(spec.arguments.joined(separator: " "))"], for: id, logURL: logURL, onLogs: onLogs)
        try process.run()
        let pid = process.processIdentifier
        activeProcesses[id] = process
        try String(pid).write(to: layout.pidFileURL, atomically: true, encoding: .utf8)

        let clock = ContinuousClock(), deadline = clock.now.advanced(by: .seconds(15))
        var delayMs = 20
        while clock.now < deadline {
            if !process.isRunning {
                cleanupFailedStart(instanceID: id, process: process, pidFileURL: layout.pidFileURL)
                throw EngineError.startupTimeout(instance.name)
            }
            if await engine.healthCheck(instance: instance, layout: layout) {
                appendLogLines(["[DBDock] 服務已就緒 (PID \(pid), Port \(instance.port))。"], for: id, logURL: logURL, onLogs: onLogs)
                return pid
            }
            try await Task.sleep(for: .milliseconds(delayMs))
            delayMs = min(250, delayMs * 2)
        }
        cleanupFailedStart(instanceID: id, process: process, pidFileURL: layout.pidFileURL)
        throw EngineError.startupTimeout(instance.name)
    }

    func stop(instance: DatabaseInstance, layout: InstanceDirectoryLayout, knownPID: Int32?) async {
        let pid = activeProcesses[instance.id]?.processIdentifier ?? knownPID ?? readPID(from: layout.pidFileURL)
        guard let pid, ResourceMonitor.isProcessAlive(pid: pid) else {
            activeProcesses.removeValue(forKey: instance.id); closeLogFD(for: instance.id)
            try? FileManager.default.removeItem(at: layout.pidFileURL); return
        }
        if !(await EngineRegistry.engine(for: instance.engine).gracefulStop(instance: instance, layout: layout, pid: pid)) { kill(pid, SIGTERM) }
        let clock = ContinuousClock(), deadline = clock.now.advanced(by: .seconds(10))
        var delayMs = 25
        while clock.now < deadline && ResourceMonitor.isProcessAlive(pid: pid) {
            try? await Task.sleep(for: .milliseconds(delayMs)); delayMs = min(200, delayMs * 2)
        }
        if ResourceMonitor.isProcessAlive(pid: pid) { kill(pid, SIGKILL) }
        activeProcesses.removeValue(forKey: instance.id); closeLogFD(for: instance.id)
        try? FileManager.default.removeItem(at: layout.pidFileURL)
    }

    func recoverRunningPID(for instance: DatabaseInstance, layout: InstanceDirectoryLayout) -> Int32? {
        guard let pid = readPID(from: layout.pidFileURL), ResourceMonitor.isProcessAlive(pid: pid),
              let actualPath = ResourceMonitor.executablePath(for: pid),
              Self.matchesExpectedServerBinary(actualPath: actualPath, instance: instance) else { return nil }
        return pid
    }

    static func matchesExpectedServerBinary(actualPath: String, instance: DatabaseInstance) -> Bool {
        let actual = URL(fileURLWithPath: actualPath).lastPathComponent
        let expected = URL(fileURLWithPath: instance.serverBinaryPath).lastPathComponent
        return actual == expected || instance.engine.serverBinaryCandidates.contains { URL(fileURLWithPath: $0).lastPathComponent == actual }
    }

    func logs(for id: UUID, layout: InstanceDirectoryLayout) -> [String] {
        if let buf = logBuffers[id], buf.count > 0 { return buf.toArray() }
        guard let content = try? String(contentsOf: layout.serviceLogURL, encoding: .utf8) else { return [] }
        let lines = content.split(whereSeparator: \.isNewline).suffix(maxBufferedLines).map(String.init)
        var ring = RingBuffer<String>(capacity: maxBufferedLines); ring.append(contentsOf: lines); logBuffers[id] = ring
        return lines
    }

    func clearLogs(for id: UUID, layout: InstanceDirectoryLayout) {
        logBuffers[id]?.removeAll(); closeLogFD(for: id)
        try? "".write(to: layout.serviceLogURL, atomically: true, encoding: .utf8)
    }

    private func cleanupFailedStart(instanceID: UUID, process: Process, pidFileURL: URL) {
        let pid = process.processIdentifier
        if process.isRunning && pid > 0 {
            kill(pid, SIGTERM); usleep(100_000)
            if ResourceMonitor.isProcessAlive(pid: pid) { kill(pid, SIGKILL) }
        }
        handleTermination(instanceID: instanceID, process: process, pidFileURL: pidFileURL)
    }

    private func handleTermination(instanceID: UUID, process: Process, pidFileURL: URL) {
        if activeProcesses[instanceID] === process {
            activeProcesses.removeValue(forKey: instanceID); closeLogFD(for: instanceID)
            try? FileManager.default.removeItem(at: pidFileURL)
        }
    }

    private func readPID(from url: URL) -> Int32? {
        (try? String(contentsOf: url, encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines)).flatMap(Int32.init)
    }

    private func closeLogFD(for id: UUID) { if let fd = logFDs.removeValue(forKey: id), fd >= 0 { Darwin.close(fd) } }

    private func appendLogLines(_ lines: [String], for id: UUID, logURL: URL, onLogs: @Sendable (UUID, [String]) -> Void) {
        guard !lines.isEmpty else { return }
        var ring = logBuffers[id] ?? RingBuffer<String>(capacity: maxBufferedLines)
        ring.append(contentsOf: lines); logBuffers[id] = ring

        let fd = logFDs[id] ?? { let f = open(logURL.path, O_WRONLY | O_CREAT | O_APPEND, 0o644); if f >= 0 { logFDs[id] = f }; return f }()
        if fd >= 0 {
            var payload = Data(); payload.reserveCapacity(lines.reduce(0) { $0 + $1.utf8.count + 1 })
            for l in lines { payload.append(contentsOf: l.utf8); payload.append(0x0A) }
            payload.withUnsafeBytes { if let b = $0.baseAddress { _ = Darwin.write(fd, b, $0.count) } }
        }
        onLogs(id, lines)
    }
}
