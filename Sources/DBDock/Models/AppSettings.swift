import Foundation

enum QuitBehavior: String, Codable, CaseIterable, Identifiable, Sendable {
    case stopAll
    case keepRunning

    var id: String { rawValue }

    var label: String {
        switch self {
        case .stopAll: "結束 App 時停止所有資料庫"
        case .keepRunning: "結束 App 時保持資料庫在背景執行"
        }
    }
}

struct AppSettings: Codable, Sendable {
    var customDataDirectory: String?
    var manifestURL: String = "https://downloads.dbdock.dev/manifest.json"
    var preferredTerminalBundleID: String = "com.apple.Terminal"
    var preferredDBClientBundleID: String = "com.tinyapp.TablePlus"
    var quitBehavior: QuitBehavior = .stopAll
    var autoScanHomebrew: Bool = true
}
