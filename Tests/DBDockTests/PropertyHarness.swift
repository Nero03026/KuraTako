import Foundation
import XCTest
@testable import DBDock

/// Deterministic SplitMix64 PRNG so every property-based test run is 100% reproducible.
struct SeededRNG: RandomNumberGenerator, Sendable {
    private var state: UInt64
    init(seed: UInt64) { self.state = seed }

    mutating func next() -> UInt64 {
        state &+= 0x9E3779B97F4A7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
        z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
        return z ^ (z >> 31)
    }

    mutating func int(in range: ClosedRange<Int>) -> Int {
        Int.random(in: range, using: &self)
    }

    mutating func bool() -> Bool {
        (next() & 1) == 1
    }

    mutating func pick<T>(_ array: [T]) -> T {
        array[int(in: 0...(array.count - 1))]
    }

    mutating func adversarialString(maxLen: Int = 28) -> String {
        let alphabet: [Character] = Array("abcXYZ0123456789-_.:/@?#%&!$'\"\\`\n\r\t ;|()[]{}資料庫測試🚀")
        let len = int(in: 0...maxLen)
        return String((0..<len).map { _ in pick(alphabet) })
    }

    mutating func safeIdentifier(maxLen: Int = 12) -> String {
        let alphabet: [Character] = Array("abcdefghijklmnopqrstuvwxyz0123456789-_.")
        let len = int(in: 1...maxLen)
        return String((0..<len).map { _ in pick(alphabet) })
    }

    mutating func versionString() -> String {
        let style = int(in: 0...5)
        let a = int(in: 0...25), b = int(in: 0...30), c = int(in: 0...50)
        switch style {
        case 0: return "\(a).\(b).\(c)"
        case 1: return "\(a).\(b)"
        case 2: return "v\(a).\(b).\(c)"
        case 3: return "\(a).\(b).\(c)-beta.1"
        case 4: return "foo.bar \(a).\(b).\(c) (Homebrew)"
        default: return "\(a)"
        }
    }

    mutating func randomInstance(
        engine: DatabaseEngineType? = nil,
        port: Int? = nil,
        adversarialCredentials: Bool = true
    ) -> DatabaseInstance {
        let eng = engine ?? pick(DatabaseEngineType.allCases)
        let user = adversarialCredentials ? (bool() ? adversarialString(maxLen: 16) : nil) : "user"
        let pass = adversarialCredentials ? (bool() ? adversarialString(maxLen: 20) : nil) : "pass"
        return DatabaseInstance(
            id: UUID(),
            name: "inst-\(int(in: 1...9999))",
            engine: eng,
            version: "\(int(in: 5...17)).\(int(in: 0...9)).\(int(in: 0...20))",
            binarySource: pick([.homebrew, .managedDownload, .custom]),
            binaryRootPath: "/opt/homebrew/Cellar/\(eng.rawValue)/1.0.0",
            serverBinaryPath: "/opt/homebrew/Cellar/\(eng.rawValue)/1.0.0/\(eng.serverBinaryCandidates[0])",
            clientBinaryPath: eng.clientBinaryCandidates.first.map { "/opt/homebrew/Cellar/\(eng.rawValue)/1.0.0/\($0)" },
            port: port ?? int(in: 1025...65535),
            options: InstanceOptions(
                username: user,
                password: pass,
                autoStart: bool(),
                enableReplicaSet: bool(),
                enableAOF: bool(),
                memoryLimitMB: int(in: -100...4096),
                lockCustomConfig: bool()
            ),
            createdAt: Date()
        )
    }
}

func forAll(
    _ name: String,
    trials: Int = 250,
    seed: UInt64 = 0xD8D0C4_2026,
    file: StaticString = #filePath,
    line: UInt = #line,
    _ body: (inout SeededRNG, Int) throws -> Void
) rethrows {
    var rng = SeededRNG(seed: seed)
    for trial in 0..<trials {
        try body(&rng, trial)
    }
}
