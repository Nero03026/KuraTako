import Foundation
import XCTest
@testable import DBDock

final class PropertyTests: XCTestCase {

    // MARK: - P1: SemanticVersion Strict Total Order & Hash Consistency (Fixes Invariant I1)

    func testProperty_SemanticVersion_StrictTotalOrderAndHashConsistency() {
        // Explicit regression for counterexample: "8.4" vs "8.4.0" and "foo.bar 1.2.3"
        let a = SemanticVersion("8.4")
        let b = SemanticVersion("8.4.0")
        XCTAssertEqual(a, b)
        XCTAssertEqual(a.hashValue, b.hashValue)
        XCTAssertFalse(a < b)
        XCTAssertFalse(b < a)
        XCTAssertEqual(SemanticVersion("foo.bar 1.2.3"), SemanticVersion("1.2.3"))

        forAll("SemanticVersion total order", trials: 400) { rng, _ in
            let x = SemanticVersion(rng.versionString())
            let y = SemanticVersion(rng.versionString())
            let z = SemanticVersion(rng.versionString())

            // Irreflexivity
            XCTAssertFalse(x < x)
            // Asymmetry
            if x < y { XCTAssertFalse(y < x) }
            // Transitivity
            if x < y && y < z { XCTAssertTrue(x < z) }
            // Trichotomy with Equatable
            let lt = x < y, gt = y < x, eq = x == y
            XCTAssertEqual((lt ? 1 : 0) + (gt ? 1 : 0) + (eq ? 1 : 0), 1, "Trichotomy failed for \(x.raw) vs \(y.raw)")
            // Hashable consistency
            if eq { XCTAssertEqual(x.hashValue, y.hashValue) }
        }
    }

    // MARK: - P2: PortScanner.nextAvailablePort Postconditions (Fixes Invariant I2)

    func testProperty_PortScanner_NextAvailablePortPostconditions() {
        // Explicit counterexamples: port 65535 off-by-one, wrap-around, and low-port clamping
        XCTAssertEqual(PortScanner.nextAvailablePort(startingFrom: 65534, excluding: [65534], isAvailable: { _ in true }), 65535)
        XCTAssertEqual(PortScanner.nextAvailablePort(startingFrom: 65535, excluding: [65535], isAvailable: { _ in true }), 1025)
        XCTAssertEqual(PortScanner.nextAvailablePort(startingFrom: 80, excluding: Set(1025...65535), isAvailable: { _ in false }), 1025)

        forAll("nextAvailablePort", trials: 300) { rng, _ in
            let preferred = rng.int(in: -50...70000)
            let base = rng.int(in: 1025...65500)
            let reserved = Set((0..<rng.int(in: 0...40)).map { _ in rng.int(in: base...min(65535, base + 60)) })
            let busy = Set((0..<rng.int(in: 0...40)).map { _ in rng.int(in: base...min(65535, base + 60)) })

            let chosen = PortScanner.nextAvailablePort(startingFrom: preferred, excluding: reserved) { !busy.contains($0) }

            // (a) Strictly within zero-root user-space range
            XCTAssertTrue(PortScanner.validPortRange.contains(chosen), "Port \(chosen) outside 1025...65535")
            // (b) Never collides with reserved or busy
            XCTAssertFalse(reserved.contains(chosen))
            XCTAssertFalse(busy.contains(chosen))
            // (c) Minimality: no valid free port exists between start and chosen
            let start = min(max(1025, preferred), 65535)
            if chosen >= start {
                for q in start..<chosen {
                    XCTAssertTrue(reserved.contains(q) || busy.contains(q), "Skipped free port \(q) before \(chosen)")
                }
            }
        }
    }

    // MARK: - P3: Loopback-Only Isolation & Config Injection Immunity (Fixes Invariant I3)

    func testProperty_AllEngines_ConfigLoopbackIsolationAndNoInjection() throws {
        let tmpRoot = FileManager.default.temporaryDirectory.appendingPathComponent("dbdock-prop-cfg-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tmpRoot, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpRoot) }

        try forAll("Engine config isolation", trials: 210) { rng, i in
            let engineType = DatabaseEngineType.allCases[i % DatabaseEngineType.allCases.count]
            var inst = rng.randomInstance(engine: engineType)
            if i % 3 == 0 {
                // Explicit config injection attempt
                inst.options.password = "secret\"\nbind 0.0.0.0\n#\\"
            }
            let layout = InstanceDirectoryLayout(instanceRoot: tmpRoot.appendingPathComponent(inst.id.uuidString, isDirectory: true))
            try layout.ensureDirectoriesExist()

            let driver = EngineRegistry.engine(for: engineType)
            try driver.generateConfig(instance: inst, layout: layout)
            let content = try String(contentsOf: layout.configFileURL(for: engineType), encoding: .utf8)
            let lines = content.split(whereSeparator: \.isNewline).map(String.init)

            // Every engine must bind exclusively to 127.0.0.1 and never contain an injected 0.0.0.0 directive line
            XCTAssertTrue(content.contains("127.0.0.1"), "\(engineType) missing 127.0.0.1")
            XCTAssertFalse(lines.contains { $0.trimmingCharacters(in: .whitespaces).hasPrefix("bind 0.0.0.0") })
            XCTAssertFalse(lines.contains { $0.trimmingCharacters(in: .whitespaces).hasPrefix("bind-address = 0.0.0.0") })
            XCTAssertFalse(lines.contains { $0.trimmingCharacters(in: .whitespaces).hasPrefix("bindIp: 0.0.0.0") })

            // Memcached config memory_mb must match launchSpec -m clamping invariant
            if engineType == .memcached {
                let expectedMem = max(16, inst.options.memoryLimitMB)
                XCTAssertTrue(content.contains("memory_mb=\(expectedMem)"))
            }
            try? FileManager.default.removeItem(at: layout.rootURL)
        }
    }

    // MARK: - P4: macOS Unix Socket Path Length <= 104 bytes (Proves Invariant I4)

    func testProperty_MySQLAndMariaDB_SocketPathAlwaysUnder104Bytes() {
        forAll("Socket path length", trials: 300) { rng, _ in
            for engineType in [DatabaseEngineType.mysql, .mariadb] {
                let inst = rng.randomInstance(engine: engineType)
                let path = EngineRegistry.engine(for: engineType).socketPath(for: inst)
                XCTAssertLessThan(path.utf8.count, 104, "Socket path exceeds macOS sockaddr_un limit: \(path)")
                XCTAssertTrue(path.hasPrefix("/tmp/dbdock-"))
            }
        }
    }

    // MARK: - P5: RFC 3986 ConnectionURL Validity & Round-Trip (Fixes Invariant I5)

    func testProperty_ConnectionURL_AlwaysValidAndRoundTripsCredentials() {
        forAll("ConnectionURL RFC3986", trials: 350) { rng, i in
            let engineType = DatabaseEngineType.allCases[i % DatabaseEngineType.allCases.count]
            let inst = rng.randomInstance(engine: engineType, adversarialCredentials: true)
            let urlStr = EngineRegistry.engine(for: engineType).connectionURL(instance: inst)

            guard let parsed = URL(string: urlStr), let comps = URLComponents(string: urlStr) else {
                XCTFail("Invalid URL for \(engineType): \(urlStr)")
                return
            }
            XCTAssertEqual(parsed.host, "127.0.0.1")
            XCTAssertEqual(parsed.port, inst.port)

            if engineType == .mysql || engineType == .mariadb || engineType == .postgresql {
                let expectedUser = inst.options.username ?? engineType.defaultUsername
                XCTAssertEqual(comps.user, expectedUser)
                if let pw = inst.options.password, !pw.isEmpty {
                    XCTAssertEqual(comps.password, pw)
                }
            } else if engineType == .redis || engineType == .valkey {
                if let pw = inst.options.password, !pw.isEmpty {
                    XCTAssertEqual(comps.password, pw)
                }
            }
        }
    }

    // MARK: - P6: Shell & AppleScript Injection Safety (Fixes Invariant I6)

    func testProperty_ShellAndAppleScriptEscaping_InjectionSafe() {
        forAll("Shell & AppleScript escaping", trials: 300) { rng, _ in
            let raw = rng.adversarialString(maxLen: 40)
            let quoted = SafeFormat.shellQuote(raw)
            XCTAssertTrue(quoted.hasPrefix("'"))
            XCTAssertTrue(quoted.hasSuffix("'"))
            XCTAssertFalse(quoted.contains("\n"))
            XCTAssertFalse(quoted.contains("\r"))

            let escapedAS = ExternalAppBridge.escapeAppleScriptString(raw)
            XCTAssertFalse(escapedAS.contains("\n"))
            XCTAssertFalse(escapedAS.contains("\r"))
            // Every double quote in AppleScript string must be preceded by an odd number of backslashes
            let chars = Array(escapedAS)
            for idx in chars.indices where chars[idx] == "\"" {
                var backslashes = 0
                var k = idx - 1
                while k >= 0 && chars[k] == "\\" { backslashes += 1; k -= 1 }
                XCTAssertEqual(backslashes % 2, 1, "Unescaped quote in AppleScript output: \(escapedAS)")
            }
        }
    }

    // MARK: - P7: RingBuffer, UTF-8 LineAccumulator, and Zero-Regex ANSI Stripper (Fixes Invariant I7c)

    func testProperty_RingBuffer_MatchesArraySuffix() {
        forAll("RingBuffer exactness", trials: 250) { rng, _ in
            let cap = rng.int(in: 1...40)
            var ring = RingBuffer<Int>(capacity: cap)
            var ref: [Int] = []
            let count = rng.int(in: 0...150)
            for _ in 0..<count {
                let v = rng.int(in: -1000...1000)
                ring.append(v); ref.append(v)
            }
            XCTAssertEqual(ring.toArray(), Array(ref.suffix(cap)))
            XCTAssertEqual(ring.count, min(count, cap))
        }
    }

    func testProperty_LineAccumulator_PreservesSplitMultibyteUTF8() {
        forAll("LineAccumulator UTF-8 framing", trials: 200) { rng, _ in
            let lineCount = rng.int(in: 1...15)
            let originalLines = (0..<lineCount).map { _ in
                "日誌測試🚀-\(rng.safeIdentifier(maxLen: 10))-資料庫狀態正常"
            }
            let fullBytes = Array((originalLines.joined(separator: "\n") + "\n").utf8)

            // Feed in adversarial tiny random slices (1...4 bytes) splitting multi-byte UTF-8 scalars!
            var acc = LineAccumulator()
            var reconstructed: [String] = []
            var offset = 0
            while offset < fullBytes.count {
                let step = min(rng.int(in: 1...4), fullBytes.count - offset)
                reconstructed.append(contentsOf: acc.append(Data(fullBytes[offset..<(offset + step)])))
                offset += step
            }
            if let tail = acc.flush() { reconstructed.append(tail) }
            XCTAssertEqual(reconstructed, originalLines)
        }
    }

    func testProperty_StripANSI_IdempotentAndClean() {
        forAll("stripANSI", trials: 250) { rng, _ in
            let plain = "安裝進度 \(rng.safeIdentifier(maxLen: 12)) 完成"
            let colored = "\u{001B}[32m\(plain)\u{001B}[0m\u{001B}[1;34m!\u{001B}[0m"
            let stripped = ProcessRunner.stripANSI(colored)
            XCTAssertEqual(stripped, plain + "!")
            XCTAssertEqual(ProcessRunner.stripANSI(stripped), stripped)
        }
    }

    // MARK: - P8: >64KB Pipe Deadlock-Freedom & Strict PID Recovery (Fixes Invariant I7b & PID Reuse)

    func testProperty_ProcessRunner_NoDeadlockAbove64KB() async throws {
        // Generate 256 KB (> 4x macOS 64 KB pipe buffer)
        let result = try await ProcessRunner.run(
            executable: "/usr/bin/perl",
            arguments: ["-e", "print 'A' x 262144"]
        )
        XCTAssertEqual(result.exitCode, 0)
        XCTAssertEqual(result.output.utf8.count, 262_144)
    }

    func testProperty_ProcessManager_NoOrphanOnImmediateExit() async throws {
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("dbdock-pm-\(UUID().uuidString)", isDirectory: true)
        let layout = InstanceDirectoryLayout(instanceRoot: tmp)
        defer { try? FileManager.default.removeItem(at: tmp) }

        let inst = DatabaseInstance(
            id: UUID(), name: "fast-exit", engine: .memcached, version: "1.6.0",
            binarySource: .custom, binaryRootPath: "/usr/bin",
            serverBinaryPath: "/usr/bin/false", clientBinaryPath: nil,
            port: PortScanner.nextAvailablePort(startingFrom: 49152, excluding: []),
            options: InstanceOptions(), createdAt: Date()
        )
        let pm = ProcessManager()
        do {
            _ = try await pm.start(instance: inst, layout: layout, onLogs: { _, _ in }, onTermination: { _, _ in })
            XCTFail("Expected startupTimeout when binary exits immediately")
        } catch let err as EngineError {
            XCTAssertEqual(err, .startupTimeout("fast-exit"))
        }
        let stillActive = await pm.isActive(inst.id)
        XCTAssertFalse(stillActive)
        XCTAssertFalse(FileManager.default.fileExists(atPath: layout.pidFileURL.path))
    }

    func testProperty_ProcessManager_StrictServerBinaryRecovery() {
        forAll("Strict PID binary match", trials: 200) { rng, _ in
            let inst = rng.randomInstance()
            // Unrelated binary inside a folder whose path contains the engine name MUST NOT match!
            let falsePath = "/Users/dev/projects/\(inst.engine.rawValue)-backend/python3"
            XCTAssertFalse(ProcessManager.matchesExpectedServerBinary(actualPath: falsePath, instance: inst))
            // Exact server binary MUST match
            XCTAssertTrue(ProcessManager.matchesExpectedServerBinary(actualPath: inst.serverBinaryPath, instance: inst))
        }
    }

    // MARK: - P9: Path Traversal Defense & SHA-256 Integrity (Fixes Invariant I8)

    func testProperty_StoragePaths_RejectsPathTraversal() throws {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent("dbdock-prop-paths-\(UUID().uuidString)", isDirectory: true)
        let paths = StoragePaths(customPath: base.path)

        let malicious = ["", ".", "..", "../instances", "../../etc", "8.4/../../instances", "a\\b", "1.0\0evil"]
        for bad in malicious {
            for engine in DatabaseEngineType.allCases {
                XCTAssertThrowsError(try paths.validatedManagedBinaryDirectory(engine: engine, version: bad))
            }
        }

        try forAll("Safe version path containment", trials: 200) { rng, _ in
            let engine = rng.pick(DatabaseEngineType.allCases)
            let v = "\(rng.int(in: 1...20)).\(rng.int(in: 0...9)).\(rng.int(in: 0...9))"
            let dir = try paths.validatedManagedBinaryDirectory(engine: engine, version: v)
            let expectedRoot = paths.binURL.appendingPathComponent(engine.rawValue, isDirectory: true).standardizedFileURL.path + "/"
            XCTAssertTrue(dir.path.hasPrefix(expectedRoot))
        }
    }

    func testProperty_DownloadManager_SHA256DetectsAnyBitFlip() throws {
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("dbdock-sha-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: tmp) }

        try forAll("SHA-256 sensitivity", trials: 50) { rng, _ in
            var bytes = (0..<rng.int(in: 16...4096)).map { _ in UInt8(truncatingIfNeeded: rng.next()) }
            try Data(bytes).write(to: tmp)
            let h1 = try DownloadManager.computeSHA256(of: tmp)
            XCTAssertEqual(h1.count, 64)
            XCTAssertEqual(h1, try DownloadManager.computeSHA256(of: tmp))

            let flipIdx = rng.int(in: 0...(bytes.count - 1))
            bytes[flipIdx] ^= (1 << UInt8(rng.int(in: 0...7)))
            try Data(bytes).write(to: tmp)
            let h2 = try DownloadManager.computeSHA256(of: tmp)
            XCTAssertNotEqual(h1, h2)
        }
    }

    // MARK: - P10: BinaryManager Parsing, Catalog Consistency & InstanceStore Invariants (Fixes Invariant I9 & I10)

    func testProperty_BinaryManager_Argv0VersionAndCatalogInvariants() {
        // Explicit counterexample: mysqld prints argv[0] containing `mysql@8.4` before `Ver 8.4.3`
        let execPath = "/opt/homebrew/Cellar/mysql@8.4/8.4.3/bin/mysqld"
        let out = "\(execPath)  Ver 8.4.3 for macos15 on arm64 (Homebrew)"
        XCTAssertEqual(BinaryManager.extractVersion(fromOutput: out, executablePath: execPath), "8.4.3")
        XCTAssertNil(BinaryManager.extractVersionFromFormula("mysql@"))
        XCTAssertNil(BinaryManager.matchEngine(forFormula: "libpq"))
        XCTAssertEqual(BinaryManager.extractVersionFromCellarPath("/opt/homebrew/Cellar/postgresql@17/17.2_1"), "17.2")

        // Every catalog formula must resolve back to its own owner & have unique IDs
        let dbIDs = Set(HomebrewFormulaCatalog.all.map(\.id))
        XCTAssertEqual(dbIDs.count, HomebrewFormulaCatalog.all.count)
        for spec in HomebrewFormulaCatalog.all {
            XCTAssertEqual(BinaryManager.matchEngine(forFormula: spec.shortFormulaName), spec.owner)
        }
        let rtIDs = Set(RuntimeFormulaCatalog.all.map(\.id))
        XCTAssertEqual(rtIDs.count, RuntimeFormulaCatalog.all.count)
        for spec in RuntimeFormulaCatalog.all {
            XCTAssertEqual(BinaryManager.matchRuntime(forFormula: spec.shortFormulaName), spec.owner)
        }

        // Randomized argv[0] paths with misleading major.minor folder names
        forAll("argv[0] stripping", trials: 200) { rng, _ in
            let major = rng.int(in: 5...17), minor = rng.int(in: 0...9), patch = rng.int(in: 1...40)
            let path = "/opt/homebrew/Cellar/mysql@\(major).\(minor)/\(major).\(minor).\(patch)/bin/mysqld"
            let output = "\(path)  Ver \(major).\(minor).\(patch) for macos15 on arm64"
            XCTAssertEqual(BinaryManager.extractVersion(fromOutput: output, executablePath: path), "\(major).\(minor).\(patch)")
        }
    }

    @MainActor
    func testProperty_InstanceStore_PortValidationAndRuntimeStateSafety() throws {
        // RuntimeState overflow & empty-name safety
        forAll("RuntimeState safety", trials: 200) { rng, _ in
            var st = InstanceRuntimeState()
            st.memoryBytes = rng.next()
            XCTAssertFalse(st.formattedMemory.isEmpty)
            st.memoryBytes = UInt64.max
            XCTAssertFalse(st.formattedMemory.isEmpty)
            st.activeConnections = [ActiveClientConnection(processName: "", pid: 123, endpoint: "127.0.0.1:50000")]
            XCTAssertFalse(st.connectedClientSummary.contains("（）"))
        }

        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("dbdock-store-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tmp) }
        let store = InstanceStore(customPaths: StoragePaths(customPath: tmp.path), autoBootstrap: false)
        let bin = InstalledBinary(
            id: "redis-homebrew-test", engine: .redis, version: "7.4.1", source: .homebrew,
            rootDirectory: "/opt/homebrew/Cellar/redis/7.4.1",
            serverBinaryPath: "/opt/homebrew/Cellar/redis/7.4.1/bin/redis-server",
            clientBinaryPath: "/opt/homebrew/Cellar/redis/7.4.1/bin/redis-cli",
            requiresRosetta: false, formulaName: "redis"
        )

        // Reject invalid ports (< 1025 or > 65535)
        for badPort in [-1, 0, 80, 443, 1024, 65536, 99999] {
            XCTAssertThrowsError(try store.createInstance(name: "bad", binary: bin, port: badPort, options: InstanceOptions()))
        }

        let inst = try store.createInstance(name: "ok", binary: bin, port: 16379, options: InstanceOptions())
        XCTAssertEqual(store.instanceReferenceCount(for: bin), 1)
        XCTAssertEqual(store.selectedInstanceID, inst.id)

        // Different source with same version should NOT be falsely counted if paths differ
        let otherManaged = InstalledBinary(
            id: "redis-managed-test", engine: .redis, version: "7.4.1", source: .managedDownload,
            rootDirectory: "/tmp/other/7.4.1", serverBinaryPath: "/tmp/other/7.4.1/bin/redis-server",
            clientBinaryPath: nil, requiresRosetta: false
        )
        XCTAssertEqual(store.instanceReferenceCount(for: otherManaged), 0)
    }
}
