import ServiceManagement
import SwiftUI

struct SettingsView: View {
    @Environment(InstanceStore.self) private var store
    @State private var launchAtLogin: Bool = SMAppService.mainApp.status == .enabled

    var body: some View {
        @Bindable var bindableStore = store

        Form {
            Section("一般設定") {
                Toggle("登入 macOS 時自動啟動 DBDock", isOn: $launchAtLogin)
                    .onChange(of: launchAtLogin) { _, enabled in
                        do {
                            if enabled {
                                try SMAppService.mainApp.register()
                            } else {
                                try SMAppService.mainApp.unregister()
                            }
                        } catch {
                            store.bannerMessage = "無法更新登入自啟動設定（需以 .app 打包執行）：\(error.localizedDescription)"
                            launchAtLogin = SMAppService.mainApp.status == .enabled
                        }
                    }

                Picker("結束應用程式時", selection: $bindableStore.settings.quitBehavior) {
                    ForEach(QuitBehavior.allCases) { behavior in
                        Text(behavior.label).tag(behavior)
                    }
                }

                Toggle("自動掃描本機 Homebrew 資料庫執行檔", isOn: $bindableStore.settings.autoScanHomebrew)
            }

            Section("外部工具整合") {
                let terminals = ExternalAppBridge.installedTerminals()
                Picker("預設終端機", selection: $bindableStore.settings.preferredTerminalBundleID) {
                    ForEach(terminals) { terminal in
                        Text(terminal.name).tag(terminal.id)
                    }
                }

                let clients = ExternalAppBridge.installedDBClients()
                if !clients.isEmpty {
                    Picker("偏好資料庫工具", selection: $bindableStore.settings.preferredDBClientBundleID) {
                        ForEach(clients) { client in
                            Text(client.name).tag(client.id)
                        }
                    }
                }
            }

            Section("遠端版本中心與儲存位置") {
                TextField("Manifest JSON URL", text: $bindableStore.settings.manifestURL)
                    .font(.callout.monospaced())

                LabeledContent("資料根目錄") {
                    HStack {
                        Text(store.paths.baseURL.path)
                            .font(.caption.monospaced())
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                        Button("在 Finder 顯示") {
                            ExternalAppBridge.revealInFinder(store.paths.baseURL)
                        }
                    }
                }
            }
        }
        .formStyle(.grouped)
        .frame(width: 560, height: 380)
        .onChange(of: store.settings.quitBehavior) { _, _ in store.saveSettings() }
        .onChange(of: store.settings.autoScanHomebrew) { _, _ in
            store.saveSettings()
            Task { await store.refreshBinariesAndManifest() }
        }
        .onChange(of: store.settings.preferredTerminalBundleID) { _, _ in store.saveSettings() }
        .onChange(of: store.settings.preferredDBClientBundleID) { _, _ in store.saveSettings() }
        .onChange(of: store.settings.manifestURL) { _, _ in store.saveSettings() }
    }
}
