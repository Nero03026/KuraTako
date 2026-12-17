import Foundation

struct StoragePaths: Sendable {
    let baseURL: URL

    init(customPath: String? = nil) {
        if let customPath, !customPath.isEmpty {
            self.baseURL = URL(fileURLWithPath: (customPath as NSString).expandingTildeInPath, isDirectory: true)
        } else {
            let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support", isDirectory: true)
            self.baseURL = appSupport.appendingPathComponent("DBDock", isDirectory: true)
        }
    }

    var binURL: URL { baseURL.appendingPathComponent("bin", isDirectory: true) }
    var cacheURL: URL { baseURL.appendingPathComponent("cache", isDirectory: true) }
    var instancesURL: URL { baseURL.appendingPathComponent("instances", isDirectory: true) }
    var settingsFileURL: URL { baseURL.appendingPathComponent("settings.json") }
    var cachedManifestURL: URL { cacheURL.appendingPathComponent("manifest.json") }

    func instanceLayout(for id: UUID) -> InstanceDirectoryLayout {
        InstanceDirectoryLayout(instanceRoot: instancesURL.appendingPathComponent(id.uuidString, isDirectory: true))
    }

    static func isSafeVersionComponent(_ version: String) -> Bool {
        !version.isEmpty && version != "." && version != ".." && !version.contains("/") && !version.contains("\\") && !version.contains("\0")
    }

    func managedBinaryDirectory(engine: DatabaseEngineType, version: String) -> URL {
        binURL.appendingPathComponent(engine.rawValue, isDirectory: true).appendingPathComponent(version, isDirectory: true)
    }

    func validatedManagedBinaryDirectory(engine: DatabaseEngineType, version: String) throws -> URL {
        guard Self.isSafeVersionComponent(version) else { throw DownloadError.invalidVersion(version) }
        let root = binURL.appendingPathComponent(engine.rawValue, isDirectory: true).standardizedFileURL
        let target = root.appendingPathComponent(version, isDirectory: true).standardizedFileURL
        guard target.path.hasPrefix(root.path + "/") else { throw DownloadError.invalidVersion(version) }
        return target
    }

    func ensureBaseDirectoriesExist() throws {
        for url in [baseURL, binURL, cacheURL, instancesURL] { try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true) }
    }

    static func directorySizeBytes(at url: URL) -> Int64 {
        guard let e = FileManager.default.enumerator(at: url, includingPropertiesForKeys: [.fileSizeKey, .isRegularFileKey], options: [.skipsHiddenFiles]) else { return 0 }
        var total: Int64 = 0
        for case let f as URL in e {
            if let v = try? f.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey]), v.isRegularFile == true, let s = v.fileSize { total += Int64(s) }
        }
        return total
    }
}
