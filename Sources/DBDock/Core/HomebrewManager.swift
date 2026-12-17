import Foundation
import os

struct HomebrewFormulaSpec: Identifiable, Hashable, Sendable {
    let engine: DatabaseEngineType
    let formula: String
    let tap: String?
    let displayVersion: String
    let subtitle: String
    let lts: Bool

    var id: String { formula }

    /// The short formula name as it appears under `/opt/homebrew/opt/` (without tap prefix).
    var shortFormulaName: String {
        formula.split(separator: "/").last.map(String.init) ?? formula
    }
}

enum HomebrewFormulaCatalog {
    static let all: [HomebrewFormulaSpec] = [
        // MySQL
        HomebrewFormulaSpec(
            engine: .mysql,
            formula: "mysql@8.4",
            tap: nil,
            displayVersion: "8.4 LTS",
            subtitle: "官方長期支援版本（推薦）",
            lts: true
        ),
        HomebrewFormulaSpec(
            engine: .mysql,
            formula: "mysql",
            tap: nil,
            displayVersion: "最新穩定版 (9.x)",
            subtitle: "官方最新主線版本",
            lts: false
        ),
        HomebrewFormulaSpec(
            engine: .mysql,
            formula: "mysql@8.0",
            tap: nil,
            displayVersion: "8.0 LTS",
            subtitle: "廣泛相容的經典穩定版本",
            lts: true
        ),

        // MariaDB
        HomebrewFormulaSpec(
            engine: .mariadb,
            formula: "mariadb",
            tap: nil,
            displayVersion: "最新穩定版 (11.x)",
            subtitle: "官方最新穩定版本（推薦）",
            lts: true
        ),
        HomebrewFormulaSpec(
            engine: .mariadb,
            formula: "mariadb@11.4",
            tap: nil,
            displayVersion: "11.4 LTS",
            subtitle: "11.4 長期支援版本",
            lts: true
        ),
        HomebrewFormulaSpec(
            engine: .mariadb,
            formula: "mariadb@10.11",
            tap: nil,
            displayVersion: "10.11 LTS",
            subtitle: "10.11 長期支援版本（相容舊專案）",
            lts: true
        ),
        HomebrewFormulaSpec(
            engine: .mariadb,
            formula: "mariadb@10.6",
            tap: nil,
            displayVersion: "10.6 LTS",
            subtitle: "10.6 長期支援版本",
            lts: true
        ),

        // PostgreSQL
        HomebrewFormulaSpec(
            engine: .postgresql,
            formula: "postgresql@17",
            tap: nil,
            displayVersion: "17",
            subtitle: "最新主流版本（推薦）",
            lts: true
        ),
        HomebrewFormulaSpec(
            engine: .postgresql,
            formula: "postgresql@16",
            tap: nil,
            displayVersion: "16",
            subtitle: "穩定企業常用版本",
            lts: true
        ),
        HomebrewFormulaSpec(
            engine: .postgresql,
            formula: "postgresql@15",
            tap: nil,
            displayVersion: "15",
            subtitle: "PostgreSQL 15 系列",
            lts: false
        ),
        HomebrewFormulaSpec(
            engine: .postgresql,
            formula: "postgresql@14",
            tap: nil,
            displayVersion: "14",
            subtitle: "PostgreSQL 14 系列",
            lts: false
        ),

        // Redis
        HomebrewFormulaSpec(
            engine: .redis,
            formula: "redis",
            tap: nil,
            displayVersion: "最新穩定版",
            subtitle: "官方最新穩定版本（推薦）",
            lts: true
        ),
        HomebrewFormulaSpec(
            engine: .redis,
            formula: "redis@6.2",
            tap: nil,
            displayVersion: "6.2",
            subtitle: "相容舊版應用程式的 6.2 系列",
            lts: false
        ),

        // Valkey
        HomebrewFormulaSpec(
            engine: .valkey,
            formula: "valkey",
            tap: nil,
            displayVersion: "最新穩定版 (8.x)",
            subtitle: "Linux Foundation 開源 Redis 相容分支（推薦）",
            lts: true
        ),

        // MongoDB
        HomebrewFormulaSpec(
            engine: .mongodb,
            formula: "mongodb/brew/mongodb-community",
            tap: "mongodb/brew",
            displayVersion: "最新穩定版 (8.0)",
            subtitle: "官方 Community 最新版（將自動加入 mongodb/brew tap）",
            lts: true
        ),
        HomebrewFormulaSpec(
            engine: .mongodb,
            formula: "mongodb/brew/mongodb-community@7.0",
            tap: "mongodb/brew",
            displayVersion: "7.0 LTS",
            subtitle: "MongoDB 7.0 穩定版本",
            lts: true
        ),
        HomebrewFormulaSpec(
            engine: .mongodb,
            formula: "mongodb/brew/mongodb-community@6.0",
            tap: "mongodb/brew",
            displayVersion: "6.0",
            subtitle: "MongoDB 6.0 系列",
            lts: false
        ),

        // Memcached
        HomebrewFormulaSpec(
            engine: .memcached,
            formula: "memcached",
            tap: nil,
            displayVersion: "1.6.x",
            subtitle: "輕量高速記憶體快取服務",
            lts: true
        )
    ]

    static func specs(for engine: DatabaseEngineType) -> [HomebrewFormulaSpec] {
        all.filter { $0.engine == engine }
    }
}

enum HomebrewError: LocalizedError, Sendable {
    case brewNotInstalled
    case commandFailed(action: String, formula: String, exitCode: Int32, detail: String)

    var errorDescription: String? {
        switch self {
        case .brewNotInstalled:
            return "本機尚未安裝 Homebrew。請先於終端機安裝 Homebrew 後再點擊「重新掃描」。"
        case .commandFailed(let action, let formula, let exitCode, let detail):
            if detail.isEmpty {
                return "Homebrew \(action) \(formula) 失敗（exit code \(exitCode)）。"
            }
            return "Homebrew \(action) \(formula) 失敗：\(detail)"
        }
    }
}

actor HomebrewManager {
    static let installCommand = #"/bin/bash -c "$(curl -fsSL https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh)""#

    static var brewExecutablePath: String? {
        let candidates = ["/opt/homebrew/bin/brew", "/usr/local/bin/brew"]
        let fm = FileManager.default
        return candidates.first { fm.isExecutableFile(atPath: $0) }
    }

    static var isInstalled: Bool {
        brewExecutablePath != nil
    }

    static func isFormulaInstalled(shortFormulaName: String) -> Bool {
        let fm = FileManager.default
        let cellarRoots = ["/opt/homebrew/Cellar", "/usr/local/Cellar"]
        return cellarRoots.contains { root in
            fm.fileExists(atPath: "\(root)/\(shortFormulaName)")
        }
    }

    static func isFormulaInstalled(_ spec: HomebrewFormulaSpec) -> Bool {
        isFormulaInstalled(shortFormulaName: spec.shortFormulaName)
    }

    static func isRuntimeFormulaInstalled(_ spec: RuntimeFormulaSpec) -> Bool {
        isFormulaInstalled(shortFormulaName: spec.shortFormulaName)
    }

    func install(
        spec: HomebrewFormulaSpec,
        onOutput: @escaping @Sendable (String) -> Void
    ) async throws {
        try await installFormula(formula: spec.formula, tap: spec.tap, onOutput: onOutput)
    }

    func install(
        spec: RuntimeFormulaSpec,
        onOutput: @escaping @Sendable (String) -> Void
    ) async throws {
        try await installFormula(formula: spec.formula, tap: spec.tap, onOutput: onOutput)
    }

    func installFormula(
        formula: String,
        tap: String?,
        onOutput: @escaping @Sendable (String) -> Void
    ) async throws {
        guard let brewPath = Self.brewExecutablePath else {
            throw HomebrewError.brewNotInstalled
        }

        if let tap {
            onOutput("==> 正在加入 Homebrew Tap：\(tap)...")
            try await runBrew(
                executablePath: brewPath,
                arguments: ["tap", tap],
                actionLabel: "加入 Tap",
                formulaLabel: tap,
                onOutput: onOutput
            )
        }

        onOutput("==> 正在透過 Homebrew 安裝 \(formula)...")
        try await runBrew(
            executablePath: brewPath,
            arguments: ["install", formula],
            actionLabel: "安裝",
            formulaLabel: formula,
            onOutput: onOutput
        )
        onOutput("==> 完成安裝 \(formula)")
    }

    func switchDefaultFormula(
        targetFormula: String,
        otherInstalledFormulas: [String],
        onOutput: @escaping @Sendable (String) -> Void
    ) async throws {
        guard let brewPath = Self.brewExecutablePath else {
            throw HomebrewError.brewNotInstalled
        }

        for other in otherInstalledFormulas where other != targetFormula {
            onOutput("==> 正在解除連結 \(other)...")
            _ = try? await runBrew(
                executablePath: brewPath,
                arguments: ["unlink", other],
                actionLabel: "解除連結",
                formulaLabel: other,
                onOutput: onOutput
            )
        }

        onOutput("==> 正在將 \(targetFormula) 設為系統預設版本...")
        try await runBrew(
            executablePath: brewPath,
            arguments: ["link", "--overwrite", "--force", targetFormula],
            actionLabel: "切換預設",
            formulaLabel: targetFormula,
            onOutput: onOutput
        )
        onOutput("==> 已切換預設版本為 \(targetFormula)")
    }

    func uninstall(
        formulaName: String,
        onOutput: @escaping @Sendable (String) -> Void
    ) async throws {
        guard let brewPath = Self.brewExecutablePath else {
            throw HomebrewError.brewNotInstalled
        }

        onOutput("==> 正在透過 Homebrew 移除 \(formulaName)...")
        try await runBrew(
            executablePath: brewPath,
            arguments: ["uninstall", formulaName],
            actionLabel: "移除",
            formulaLabel: formulaName,
            onOutput: onOutput
        )
        onOutput("==> 已移除 \(formulaName)")
    }

    private func runBrew(
        executablePath: String,
        arguments: [String],
        actionLabel: String,
        formulaLabel: String,
        onOutput: @escaping @Sendable (String) -> Void
    ) async throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executablePath)
        process.arguments = arguments

        var env = ProcessInfo.processInfo.environment
        let existingPath = env["PATH"] ?? "/usr/bin:/bin:/usr/sbin:/sbin"
        env["PATH"] = "/opt/homebrew/bin:/opt/homebrew/sbin:/usr/local/bin:/usr/local/sbin:\(existingPath)"
        env["HOMEBREW_NO_AUTO_UPDATE"] = "1"
        env["HOMEBREW_NO_ENV_HINTS"] = "1"
        env["HOMEBREW_NO_COLOR"] = "1"
        env["NO_COLOR"] = "1"
        env.removeValue(forKey: "HOMEBREW_COLOR")
        process.environment = env

        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe

        let recentLines = OSAllocatedUnfairLock<[String]>(initialState: [])

        pipe.fileHandleForReading.readabilityHandler = { handle in
            let data = handle.availableData
            guard !data.isEmpty, let chunk = String(data: data, encoding: .utf8) else { return }
            let lines = chunk
                .split(whereSeparator: \.isNewline)
                .map { Self.stripANSI(String($0)).trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
            guard !lines.isEmpty else { return }

            recentLines.withLock { buffer in
                buffer.append(contentsOf: lines)
                if buffer.count > 12 {
                    buffer.removeFirst(buffer.count - 12)
                }
            }
            for line in lines {
                onOutput(line)
            }
        }

        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            let resumed = OSAllocatedUnfairLock<Bool>(initialState: false)

            process.terminationHandler = { proc in
                pipe.fileHandleForReading.readabilityHandler = nil
                let remaining = pipe.fileHandleForReading.readDataToEndOfFile()
                if !remaining.isEmpty, let chunk = String(data: remaining, encoding: .utf8) {
                    let lines = chunk
                        .split(whereSeparator: \.isNewline)
                        .map { Self.stripANSI(String($0)).trimmingCharacters(in: .whitespacesAndNewlines) }
                        .filter { !$0.isEmpty }
                    if !lines.isEmpty {
                        recentLines.withLock { buffer in
                            buffer.append(contentsOf: lines)
                            if buffer.count > 12 {
                                buffer.removeFirst(buffer.count - 12)
                            }
                        }
                        for line in lines {
                            onOutput(line)
                        }
                    }
                }

                let alreadyResumed = resumed.withLock { flag -> Bool in
                    if flag { return true }
                    flag = true
                    return false
                }
                guard !alreadyResumed else { return }

                if proc.terminationStatus == 0 {
                    continuation.resume()
                } else {
                    let tail = recentLines.withLock { buffer in
                        buffer.last(where: { $0.localizedCaseInsensitiveContains("error") })
                            ?? buffer.last
                            ?? ""
                    }
                    continuation.resume(throwing: HomebrewError.commandFailed(
                        action: actionLabel,
                        formula: formulaLabel,
                        exitCode: proc.terminationStatus,
                        detail: tail
                    ))
                }
            }

            do {
                try process.run()
            } catch {
                pipe.fileHandleForReading.readabilityHandler = nil
                let alreadyResumed = resumed.withLock { flag -> Bool in
                    if flag { return true }
                    flag = true
                    return false
                }
                if !alreadyResumed {
                    continuation.resume(throwing: error)
                }
            }
        }
    }

    private static func stripANSI(_ text: String) -> String {
        text.replacingOccurrences(
            of: "\u{001B}\\[[0-9;]*[A-Za-z]",
            with: "",
            options: .regularExpression
        )
    }
}
