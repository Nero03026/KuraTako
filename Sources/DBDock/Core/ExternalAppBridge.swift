import AppKit
import Foundation

struct DetectedExternalApp: Identifiable, Hashable, Sendable {
    let id: String, name: String, appURL: URL
}

@MainActor
enum ExternalAppBridge {
    static let knownDBClients: [(bundleID: String, name: String, engines: Set<DatabaseEngineType>)] = [
        ("com.tinyapp.TablePlus", "TablePlus", Set(DatabaseEngineType.allCases)),
        ("com.sequel-ace.sequel-ace", "Sequel Ace", [.mysql, .mariadb]),
        ("org.jkiss.dbeaver.core.product", "DBeaver", Set(DatabaseEngineType.allCases)),
        ("at.eggerapps.Postico", "Postico", [.postgresql]),
        ("com.jetbrains.datagrip", "DataGrip", Set(DatabaseEngineType.allCases)),
        ("com.mongodb.compass", "MongoDB Compass", [.mongodb]),
        ("me.qii404.another-redis-desktop-manager", "Another Redis Desktop Manager", [.redis, .valkey]),
        ("com.redis.RedisInsight", "Redis Insight", [.redis, .valkey])
    ]
    static let knownTerminals: [(bundleID: String, name: String)] = [
        ("com.apple.Terminal", "Terminal"), ("com.googlecode.iterm2", "iTerm2"),
        ("com.mitchellh.ghostty", "Ghostty"), ("dev.warp.Warp-Stable", "Warp")
    ]

    static func installedDBClients(for engine: DatabaseEngineType? = nil) -> [DetectedExternalApp] {
        knownDBClients.compactMap { e in
            guard (engine == nil || e.engines.contains(engine!)),
                  let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: e.bundleID) else { return nil }
            return DetectedExternalApp(id: e.bundleID, name: e.name, appURL: url)
        }
    }

    static func installedTerminals() -> [DetectedExternalApp] {
        knownTerminals.compactMap { e in
            NSWorkspace.shared.urlForApplication(withBundleIdentifier: e.bundleID).map { DetectedExternalApp(id: e.bundleID, name: e.name, appURL: $0) }
        }
    }

    static func copyToClipboard(_ text: String) {
        NSPasteboard.general.clearContents(); NSPasteboard.general.setString(text, forType: .string)
    }

    static func openConnectionURL(_ urlString: String, preferredClientBundleID: String?) {
        guard let url = URL(string: urlString) else { return }
        if let id = preferredClientBundleID, let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) {
            NSWorkspace.shared.open([url], withApplicationAt: app, configuration: NSWorkspace.OpenConfiguration())
        } else { NSWorkspace.shared.open(url) }
    }

    nonisolated static func escapeAppleScriptString(_ text: String) -> String {
        SafeFormat.stripLineBreaks(text).replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
    }

    static func openInTerminal(command: String, preferredTerminalBundleID: String) {
        let escaped = escapeAppleScriptString(command)
        let script = preferredTerminalBundleID == "com.googlecode.iterm2"
            ? "tell application \"iTerm\"\nactivate\ncreate window with default profile command \"\(escaped)\"\nend tell"
            : "tell application \"Terminal\"\nactivate\ndo script \"\(escaped)\"\nend tell"
        var err: NSDictionary?; NSAppleScript(source: script)?.executeAndReturnError(&err)
    }

    static func openFileInDefaultEditor(_ url: URL) { NSWorkspace.shared.open(url) }
    static func revealInFinder(_ url: URL) { NSWorkspace.shared.activateFileViewerSelecting([url]) }
}
