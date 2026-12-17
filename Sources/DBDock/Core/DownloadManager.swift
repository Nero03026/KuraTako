import CryptoKit
import Foundation

enum DownloadError: LocalizedError {
    case invalidURL(String)
    case placeholderHostNotConfigured
    case httpFailure(Int)
    case checksumMismatch(expected: String, actual: String)
    case extractionFailed(String)
    case rosettaRequired

    var errorDescription: String? {
        switch self {
        case .invalidURL(let url):
            "無效的下載網址：\(url)"
        case .placeholderHostNotConfigured:
            "遠端下載伺服器尚未設定（目前為範例佔位網址）。請改用上方的「Homebrew 一鍵安裝」，或於偏好設定填入自訂 Manifest 網址。"
        case .httpFailure(let code):
            "下載失敗（HTTP \(code)）。請確認遠端 Manifest 下載源已部署。"
        case .checksumMismatch(let expected, let actual):
            "SHA256 校驗失敗（預期 \(expected.prefix(12))…，實際 \(actual.prefix(12))…）。"
        case .extractionFailed(let detail):
            "解壓縮失敗：\(detail)"
        case .rosettaRequired:
            "此版本需要 Rosetta 2。請先於終端機執行 softwareupdate --install-rosetta 後重試。"
        }
    }
}

actor DownloadManager {
    private let paths: StoragePaths

    init(paths: StoragePaths) {
        self.paths = paths
    }

    func downloadAndInstall(
        engine: DatabaseEngineType,
        entry: RemoteBinaryEntry,
        onProgress: @escaping @Sendable (Double) -> Void
    ) async throws -> URL {
        if entry.requiresRosetta && !ResourceMonitor.isRosettaInstalled {
            throw DownloadError.rosettaRequired
        }

        guard let url = URL(string: entry.url) else {
            throw DownloadError.invalidURL(entry.url)
        }

        if url.host?.lowercased() == "downloads.dbdock.dev" {
            throw DownloadError.placeholderHostNotConfigured
        }

        try paths.ensureBaseDirectoriesExist()
        onProgress(0.05)

        let (tempFileURL, response) = try await URLSession.shared.download(from: url)
        defer { try? FileManager.default.removeItem(at: tempFileURL) }

        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            throw DownloadError.httpFailure(http.statusCode)
        }

        onProgress(0.70)

        // Verify SHA256 when a real checksum is configured
        let isPlaceholderHash = entry.sha256.allSatisfy { $0 == "0" }
        if !entry.sha256.isEmpty && !isPlaceholderHash {
            let actualHash = try computeSHA256(of: tempFileURL)
            if actualHash.lowercased() != entry.sha256.lowercased() {
                throw DownloadError.checksumMismatch(expected: entry.sha256, actual: actualHash)
            }
        }

        onProgress(0.82)

        let destinationDir = paths.managedBinaryDirectory(engine: engine, version: entry.version)
        let fm = FileManager.default
        if fm.fileExists(atPath: destinationDir.path) {
            try fm.removeItem(at: destinationDir)
        }
        try fm.createDirectory(at: destinationDir, withIntermediateDirectories: true)

        try extractTarArchive(from: tempFileURL, to: destinationDir)
        clearQuarantineAttribute(at: destinationDir)

        onProgress(1.0)
        return destinationDir
    }

    private func computeSHA256(of fileURL: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: fileURL)
        defer { try? handle.close() }

        var hasher = SHA256()
        while autoreleasepool(invoking: {
            let chunk = handle.readData(ofLength: 1024 * 1024)
            guard !chunk.isEmpty else { return false }
            hasher.update(data: chunk)
            return true
        }) {}

        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    private func extractTarArchive(from archiveURL: URL, to destinationDir: URL) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/tar")
        process.arguments = ["-xf", archiveURL.path, "-C", destinationDir.path]

        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe

        try process.run()
        process.waitUntilExit()

        if process.terminationStatus != 0 {
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            let message = String(data: data, encoding: .utf8) ?? "tar exit code \(process.terminationStatus)"
            throw DownloadError.extractionFailed(message)
        }
    }

    private func clearQuarantineAttribute(at directory: URL) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/xattr")
        process.arguments = ["-dr", "com.apple.quarantine", directory.path]
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try? process.run()
        process.waitUntilExit()
    }
}
