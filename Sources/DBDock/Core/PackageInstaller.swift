import CryptoKit
import Foundation

enum DownloadError: LocalizedError, Equatable, Sendable {
    case invalidURL(String), invalidVersion(String), placeholderHostNotConfigured
    case httpFailure(Int), checksumMismatch(expected: String, actual: String), extractionFailed(String), rosettaRequired

    var errorDescription: String? {
        switch self {
        case .invalidURL(let u): "無效的下載網址：\(u)"
        case .invalidVersion(let v): "無效或不安全的版本識別碼：\(v)"
        case .placeholderHostNotConfigured: "遠端下載伺服器尚未設定（目前為範例佔位網址）。請改用上方的「Homebrew 一鍵安裝」，或於偏好設定填入自訂 Manifest 網址。"
        case .httpFailure(let c): "下載失敗（HTTP \(c)）。請確認遠端 Manifest 下載源已部署。"
        case .checksumMismatch(let e, let a): "SHA256 校驗失敗（預期 \(e.prefix(12))…，實際 \(a.prefix(12))…）。"
        case .extractionFailed(let d): "解壓縮失敗：\(d)"
        case .rosettaRequired: "此版本需要 Rosetta 2。請先於終端機執行 softwareupdate --install-rosetta 後重試。"
        }
    }
}

actor DownloadManager {
    private let paths: StoragePaths
    init(paths: StoragePaths) { self.paths = paths }

    func downloadAndInstall(engine: DatabaseEngineType, entry: RemoteBinaryEntry, onProgress: @escaping @Sendable (Double) -> Void) async throws -> URL {
        if entry.requiresRosetta && !ResourceMonitor.isRosettaInstalled { throw DownloadError.rosettaRequired }
        let dest = try paths.validatedManagedBinaryDirectory(engine: engine, version: entry.version)
        guard let url = URL(string: entry.url) else { throw DownloadError.invalidURL(entry.url) }
        if url.host?.lowercased() == "downloads.dbdock.dev" { throw DownloadError.placeholderHostNotConfigured }

        try paths.ensureBaseDirectoriesExist(); onProgress(0.05)
        let (tmp, resp) = try await URLSession.shared.download(from: url)
        defer { try? FileManager.default.removeItem(at: tmp) }
        if let http = resp as? HTTPURLResponse, !(200..<300).contains(http.statusCode) { throw DownloadError.httpFailure(http.statusCode) }

        onProgress(0.70)
        if !entry.sha256.isEmpty && !entry.sha256.allSatisfy({ $0 == "0" }) {
            let actual = try Self.computeSHA256(of: tmp)
            if actual.lowercased() != entry.sha256.lowercased() { throw DownloadError.checksumMismatch(expected: entry.sha256, actual: actual) }
        }

        onProgress(0.82)
        if FileManager.default.fileExists(atPath: dest.path) { try FileManager.default.removeItem(at: dest) }
        try FileManager.default.createDirectory(at: dest, withIntermediateDirectories: true)
        let tar = try await ProcessRunner.run(executable: "/usr/bin/tar", arguments: ["-xf", tmp.path, "-C", dest.path])
        if tar.exitCode != 0 { throw DownloadError.extractionFailed(tar.output.isEmpty ? "tar exit code \(tar.exitCode)" : tar.output) }
        _ = try? await ProcessRunner.run(executable: "/usr/bin/xattr", arguments: ["-dr", "com.apple.quarantine", dest.path])
        onProgress(1.0); return dest
    }

    static func computeSHA256(of fileURL: URL) throws -> String {
        let fh = try FileHandle(forReadingFrom: fileURL); defer { try? fh.close() }
        var hasher = SHA256()
        while autoreleasepool(invoking: { let c = fh.readData(ofLength: 1024 * 1024); guard !c.isEmpty else { return false }; hasher.update(data: c); return true }) {}
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }
}

enum HomebrewError: LocalizedError, Sendable {
    case brewNotInstalled
    case commandFailed(action: String, formula: String, exitCode: Int32, detail: String)
    case invalidOutdatedOutput
    var errorDescription: String? {
        switch self {
        case .brewNotInstalled: "本機尚未安裝 Homebrew。請先於終端機安裝 Homebrew 後再點擊「重新掃描」。"
        case .invalidOutdatedOutput: "無法解析 Homebrew 的更新檢查結果，請稍後再試或於終端機執行 brew outdated 確認。"
        case .commandFailed(let a, let f, let c, let d): d.isEmpty ? "Homebrew \(a) \(f) 失敗（exit code \(c)）。" : "Homebrew \(a) \(f) 失敗：\(d)"
        }
    }
}

actor HomebrewManager {
    static let installCommand = #"/bin/bash -c "$(curl -fsSL https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh)""#
    static var brewExecutablePath: String? { ["/opt/homebrew/bin/brew", "/usr/local/bin/brew"].first { FileManager.default.isExecutableFile(atPath: $0) } }
    static var isInstalled: Bool { brewExecutablePath != nil }

    static func isFormulaInstalled(shortFormulaName: String) -> Bool {
        StoragePaths.isSafeVersionComponent(shortFormulaName)
            && ["/opt/homebrew/Cellar", "/usr/local/Cellar"].contains { FileManager.default.fileExists(atPath: "\($0)/\(shortFormulaName)") }
    }

    func installFormula(formula: String, tap: String?, onOutput: @escaping @Sendable (String) -> Void) async throws {
        guard let brew = Self.brewExecutablePath else { throw HomebrewError.brewNotInstalled }
        if let tap { onOutput("==> 正在加入 Homebrew Tap：\(tap)..."); try await runBrew(brew, ["tap", tap], "加入 Tap", tap, onOutput) }
        onOutput("==> 正在透過 Homebrew 安裝 \(formula)...")
        try await runBrew(brew, ["install", formula], "安裝", formula, onOutput)
        onOutput("==> 完成安裝 \(formula)")
    }

    func switchDefaultFormula(targetFormula: String, otherInstalledFormulas: [String], onOutput: @escaping @Sendable (String) -> Void) async throws {
        guard let brew = Self.brewExecutablePath else { throw HomebrewError.brewNotInstalled }
        for other in otherInstalledFormulas where other != targetFormula {
            onOutput("==> 正在解除連結 \(other)..."); _ = try? await runBrew(brew, ["unlink", other], "解除連結", other, onOutput)
        }
        onOutput("==> 正在將 \(targetFormula) 設為系統預設版本...")
        try await runBrew(brew, ["link", "--overwrite", "--force", targetFormula], "切換預設", targetFormula, onOutput)
        onOutput("==> 已切換預設版本為 \(targetFormula)")
    }

    func uninstall(formulaName: String, onOutput: @escaping @Sendable (String) -> Void) async throws {
        guard let brew = Self.brewExecutablePath else { throw HomebrewError.brewNotInstalled }
        onOutput("==> 正在透過 Homebrew 移除 \(formulaName)...")
        try await runBrew(brew, ["uninstall", formulaName], "移除", formulaName, onOutput)
        onOutput("==> 已移除 \(formulaName)")
    }

    /// `brew update`: refreshes the formula index so `outdated` sees the newest releases (network access).
    func refreshIndex(onOutput: @escaping @Sendable (String) -> Void) async throws {
        guard let brew = Self.brewExecutablePath else { throw HomebrewError.brewNotInstalled }
        onOutput("==> 正在取得 Homebrew 最新套件清單（brew update）...")
        try await runBrew(brew, ["update"], "更新套件清單", "Homebrew", onOutput)
    }

    /// Outdated formulae according to the local index (no network access; call `refreshIndex` first for fresh data).
    func outdated() async throws -> [HomebrewOutdatedFormula] {
        guard let brew = Self.brewExecutablePath else { throw HomebrewError.brewNotInstalled }
        let (code, output) = try await ProcessRunner.run(executable: brew, arguments: ["outdated", "--json=v2", "--formula"], environment: Self.brewEnvironment)
        // `brew outdated` exits 1 when something is outdated, so the exit code is not an error signal here.
        _ = code
        return try HomebrewOutdatedFormula.parse(brewOutput: output)
    }

    /// Stable versions Homebrew currently ships for the given formulae (local index, no network).
    /// Formulae from a tap that isn't added yet are simply missing from the result.
    func latestStableVersions(of formulae: [String]) async -> [String: String] {
        guard let brew = Self.brewExecutablePath else { return [:] }
        // One unknown formula fails the whole `brew info` call, so tap formulae are queried on their own.
        let core = formulae.filter { !$0.contains("/") }
        let groups = (core.isEmpty ? [] : [core]) + formulae.filter { $0.contains("/") }.map { [$0] }
        var result: [String: String] = [:]
        for group in groups {
            guard let (_, output) = try? await ProcessRunner.run(executable: brew, arguments: ["info", "--json=v2", "--formula"] + group, environment: Self.brewEnvironment) else { continue }
            result.merge(HomebrewFormulaInfo.parseStableVersions(brewOutput: output)) { _, new in new }
        }
        return result
    }

    func upgrade(formula: String, onOutput: @escaping @Sendable (String) -> Void) async throws {
        guard let brew = Self.brewExecutablePath else { throw HomebrewError.brewNotInstalled }
        onOutput("==> 正在透過 Homebrew 更新 \(formula)...")
        try await runBrew(brew, ["upgrade", formula], "更新", formula, onOutput)
        onOutput("==> 已更新 \(formula)")
    }

    private static let brewEnvironment = ["HOMEBREW_NO_AUTO_UPDATE": "1", "HOMEBREW_NO_ENV_HINTS": "1", "HOMEBREW_NO_COLOR": "1", "NO_COLOR": "1"]

    private func runBrew(_ brew: String, _ args: [String], _ action: String, _ formula: String, _ onOutput: @escaping @Sendable (String) -> Void) async throws {
        let (code, recent) = try await ProcessRunner.stream(executable: brew, arguments: args, environment: Self.brewEnvironment, onLine: onOutput)
        guard code == 0 else {
            throw HomebrewError.commandFailed(action: action, formula: formula, exitCode: code, detail: recent.last(where: { $0.localizedCaseInsensitiveContains("error") }) ?? recent.last ?? "")
        }
    }
}
