import AppKit
import Foundation

struct DetectedExternalApp: Identifiable, Hashable, Sendable {
    let id: String // Bundle Identifier
    let name: String
    let appURL: URL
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
        ("com.apple.Terminal", "Terminal"),
        ("com.googlecode.iterm2", "iTerm2"),
        ("com.mitchellh.ghostty", "Ghostty"),
        ("dev.warp.Warp-Stable", "Warp")
    ]

    static func installedDBClients(for engine: DatabaseEngineType? = nil) -> [DetectedExternalApp] {
        knownDBClients.compactMap { entry in
            if let engine, !entry.engines.contains(engine) {
                return nil
            }
            guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: entry.bundleID) else {
                return nil
            }
            return DetectedExternalApp(id: entry.bundleID, name: entry.name, appURL: url)
        }
    }

    static func installedTerminals() -> [DetectedExternalApp] {
        knownTerminals.compactMap { entry in
            guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: entry.bundleID) else {
                return nil
            }
            return DetectedExternalApp(id: entry.bundleID, name: entry.name, appURL: url)
        }
    }

    static func copyToClipboard(_ text: String) {
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(text, forType: .string)
    }

    static func openConnectionURL(_ urlString: String, preferredClientBundleID: String?) {
        guard let url = URL(string: urlString) else { return }

        if let preferredClientBundleID,
           let appURL = NSWorkspace.shared.urlForApplication(withBundleIdentifier: preferredClientBundleID) {
            let config = NSWorkspace.OpenConfiguration()
            NSWorkspace.shared.open([url], withApplicationAt: appURL, configuration: config)
            return
        }

        NSWorkspace.shared.open(url)
    }

    static func openInTerminal(command: String, preferredTerminalBundleID: String) {
        let escaped = command.replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")

        if preferredTerminalBundleID == "com.googlecode.iterm2" {
            let script = """
            tell application "iTerm"
                activate
                create window with default profile command "\(escaped)"
            end tell
            """
            runAppleScript(script)
            return
        }

        // Default to Apple Terminal.app
        let script = """
        tell application "Terminal"
            activate
            do script "\(escaped)"
        end tell
        """
        runAppleScript(script)
    }

    static func openFileInDefaultEditor(_ url: URL) {
        NSWorkspace.shared.open(url)
    }

    static func revealInFinder(_ url: URL) {
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    private static func runAppleScript(_ source: String) {
        guard let script = NSAppleScript(source: source) else { return }
        var error: NSDictionary?
        script.executeAndReturnError(&error)
    }
}
