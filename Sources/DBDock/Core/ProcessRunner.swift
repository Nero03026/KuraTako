import Foundation
import os

struct RingBuffer<Element: Sendable>: Sendable {
    private var storage: [Element?]
    private var head = 0
    private(set) var count = 0
    let capacity: Int

    init(capacity: Int) { self.capacity = max(1, capacity); self.storage = [Element?](repeating: nil, count: self.capacity) }

    mutating func append(_ element: Element) {
        if count < capacity { storage[(head + count) % capacity] = element; count += 1 }
        else { storage[head] = element; head = (head + 1) % capacity }
    }

    mutating func append<S: Sequence>(contentsOf elements: S) where S.Element == Element {
        for el in elements { append(el) }
    }

    mutating func removeAll() { storage = [Element?](repeating: nil, count: capacity); head = 0; count = 0 }

    func toArray() -> [Element] {
        (0..<count).compactMap { storage[(head + $0) % capacity] }
    }
}

struct LineAccumulator: Sendable {
    private var pending = Data()

    mutating func append(_ chunk: Data) -> [String] {
        guard !chunk.isEmpty else { return [] }
        pending.append(chunk)
        var lines: [String] = [], start = pending.startIndex, idx = start
        let end = pending.endIndex
        while idx < end {
            let b = pending[idx]
            if b == 0x0A || b == 0x0D {
                if idx > start { lines.append(String(decoding: pending[start..<idx], as: UTF8.self)) }
                if b == 0x0D, idx + 1 < end, pending[idx + 1] == 0x0A { idx += 1 }
                idx += 1; start = idx
            } else { idx += 1 }
        }
        if start > pending.startIndex { pending.removeSubrange(pending.startIndex..<start) }
        return lines
    }

    mutating func flush() -> String? {
        guard !pending.isEmpty else { return nil }
        let tail = String(decoding: pending, as: UTF8.self)
        pending.removeAll(keepingCapacity: false)
        return tail.isEmpty ? nil : tail
    }
}

enum ProcessRunner {
    private static let brewPathPrefix = "/opt/homebrew/bin:/opt/homebrew/sbin:/usr/local/bin:/usr/local/sbin"

    static func buildEnvironment(extraPath: String? = nil, overrides: [String: String] = [:]) -> [String: String] {
        var env = ProcessInfo.processInfo.environment
        let prefix = extraPath.map { "\($0):\(brewPathPrefix)" } ?? brewPathPrefix
        env["PATH"] = "\(prefix):\(env["PATH"] ?? "/usr/bin:/bin:/usr/sbin:/sbin")"
        for (k, v) in overrides { env[k] = v }
        return env
    }

    static func run(executable: String, arguments: [String], extraPath: String? = nil, environment: [String: String] = [:]) async throws -> (exitCode: Int32, output: String) {
        let collected = OSAllocatedUnfairLock<Data>(initialState: Data())
        let code = try await execute(executable: executable, arguments: arguments, environment: buildEnvironment(extraPath: extraPath, overrides: environment)) { chunk in
            collected.withLock { $0.append(chunk) }
        }
        return (code, String(decoding: collected.withLock { $0 }, as: UTF8.self))
    }

    static func stream(executable: String, arguments: [String], environment: [String: String] = [:], recentLimit: Int = 12, onLine: @escaping @Sendable (String) -> Void) async throws -> (exitCode: Int32, recentLines: [String]) {
        struct State: Sendable { var acc = LineAccumulator(); var recent: RingBuffer<String> }
        let state = OSAllocatedUnfairLock(initialState: State(recent: RingBuffer(capacity: recentLimit)))
        let emit: @Sendable ([String]) -> Void = { raw in
            let cleaned = raw.map { stripANSI($0).trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
            guard !cleaned.isEmpty else { return }
            state.withLock { $0.recent.append(contentsOf: cleaned) }
            cleaned.forEach(onLine)
        }
        let code = try await execute(executable: executable, arguments: arguments, environment: buildEnvironment(overrides: environment)) { chunk in
            emit(state.withLock { $0.acc.append(chunk) })
        }
        if let tail = state.withLock({ $0.acc.flush() }) { emit([tail]) }
        return (code, state.withLock { $0.recent.toArray() })
    }

    static func stripANSI(_ text: String) -> String {
        guard text.utf8.contains(0x1B) else { return text }
        let bytes = Array(text.utf8)
        var out: [UInt8] = []; out.reserveCapacity(bytes.count); var i = 0
        while i < bytes.count {
            if bytes[i] == 0x1B, i + 1 < bytes.count, bytes[i + 1] == 0x5B {
                i += 2
                while i < bytes.count { let b = bytes[i]; i += 1; if (b >= 0x41 && b <= 0x5A) || (b >= 0x61 && b <= 0x7A) { break } }
            } else { out.append(bytes[i]); i += 1 }
        }
        return String(decoding: out, as: UTF8.self)
    }

    private static func execute(executable: String, arguments: [String], environment: [String: String], onChunk: @escaping @Sendable (Data) -> Void) async throws -> Int32 {
        try await withCheckedThrowingContinuation { cont in
            let proc = Process(), pipe = Pipe()
            proc.executableURL = URL(fileURLWithPath: executable); proc.arguments = arguments; proc.environment = environment
            proc.standardOutput = pipe; proc.standardError = pipe
            let fh = pipe.fileHandleForReading
            let done = OSAllocatedUnfairLock(initialState: false)
            let finish: @Sendable (Result<Int32, Error>) -> Void = { res in
                guard done.withLock({ if $0 { return false }; $0 = true; return true }) else { return }
                cont.resume(with: res)
            }
            fh.readabilityHandler = { h in let d = h.availableData; if d.isEmpty { h.readabilityHandler = nil } else { onChunk(d) } }
            proc.terminationHandler = { p in
                fh.readabilityHandler = nil
                let rem = fh.readDataToEndOfFile(); if !rem.isEmpty { onChunk(rem) }
                try? fh.close(); finish(.success(p.terminationStatus))
            }
            do { try proc.run() } catch { fh.readabilityHandler = nil; try? fh.close(); finish(.failure(error)) }
        }
    }
}
