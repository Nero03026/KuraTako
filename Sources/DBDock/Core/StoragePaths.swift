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

    func managedBinaryDirectory(engine: DatabaseEngineType, version: String) -> URL {
        binURL
            .appendingPathComponent(engine.rawValue, isDirectory: true)
            .appendingPathComponent(version, isDirectory: true)
    }

    func ensureBaseDirectoriesExist() throws {
        let fm = FileManager.default
        try fm.createDirectory(at: baseURL, withIntermediateDirectories: true)
        try fm.createDirectory(at: binURL, withIntermediateDirectories: true)
        try fm.createDirectory(at: cacheURL, withIntermediateDirectories: true)
        try fm.createDirectory(at: instancesURL, withIntermediateDirectories: true)
    }

    static func directorySizeBytes(at url: URL) -> Int64 {
        let fm = FileManager.default
        guard let enumerator = fm.enumerator(
            at: url,
            includingPropertiesForKeys: [.fileSizeKey, .isRegularFileKey],
            options: [.skipsHiddenFiles]
        ) else {
            return 0
        }

        var total: Int64 = 0
        for case let fileURL as URL in enumerator {
            guard let values = try? fileURL.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey]),
                  values.isRegularFile == true,
                  let size = values.fileSize else {
                continue
            }
            total += Int64(size)
        }
        return total
    }
}
