import SwiftUI

struct CreateInstanceSheet: View {
    @Environment(InstanceStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openWindow) private var openWindow

    @State private var selectedEngine: DatabaseEngineType = .mysql
    @State private var selectedBinaryID: String = ""
    @State private var name: String = ""
    @State private var portText: String = "3306"
    @State private var username: String = "root"
    @State private var password: String = ""
    @State private var autoStart: Bool = false
    @State private var enableReplicaSet: Bool = false
    @State private var enableAOF: Bool = true
    @State private var memoryLimitMB: Int = 128
    @State private var startImmediately: Bool = true
    @State private var errorMessage: String?

    private var availableBinaries: [InstalledBinary] {
        store.installedBinaries.filter { $0.engine == selectedEngine }
    }

    private var selectedBinary: InstalledBinary? {
        availableBinaries.first { $0.id == selectedBinaryID } ?? availableBinaries.first
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("建立新資料庫實例")
                    .font(.headline)
                Spacer()
                Button("取消") { dismiss() }
                    .keyboardShortcut(.cancelAction)
            }
            .padding()

            Divider()

            Form {
                Section("資料庫引擎與版本") {
                    Picker("引擎類型", selection: $selectedEngine) {
                        ForEach(DatabaseEngineType.allCases) { engine in
                            Label(engine.displayName, systemImage: engine.sfSymbol)
                                .tag(engine)
                        }
                    }

                    if availableBinaries.isEmpty {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("本機尚未偵測到 \(selectedEngine.displayName) 執行檔。")
                                .foregroundStyle(.orange)
                                .font(.callout)
                            HStack {
                                Button("前往版本中心安裝") {
                                    dismiss()
                                    openWindow(id: "versions")
                                }
                                Button("重新掃描本機 Homebrew") {
                                    Task { await store.refreshBinariesAndManifest() }
                                }
                            }
                        }
                    } else {
                        Picker("版本與來源", selection: $selectedBinaryID) {
                            ForEach(availableBinaries) { binary in
                                Text("\(binary.version) — \(binary.source.badgeTitle)")
                                    .tag(binary.id)
                            }
                        }
                    }
                }

                Section("基本設定") {
                    TextField("實例名稱（留空將自動命名）", text: $name)
                    HStack {
                        TextField("Port", text: $portText)
                            .monospacedDigit()
                        if let port = Int(portText) {
                            let available = PortScanner.isPortAvailable(port)
                            Label(available ? "可用" : "已被佔用", systemImage: available ? "checkmark.circle.fill" : "xmark.circle.fill")
                                .font(.caption)
                                .foregroundStyle(available ? .green : .red)
                        }
                    }

                    if selectedEngine.defaultUsername != nil {
                        TextField("預設帳號", text: $username)
                    }
                    if selectedEngine != .memcached {
                        SecureField("密碼（可留空）", text: $password)
                    }
                }

                Section("引擎與啟動選項") {
                    if selectedEngine == .mongodb {
                        Toggle("啟用單節點 Replica Set (rs0) 以支援 Transaction", isOn: $enableReplicaSet)
                    }
                    if selectedEngine == .redis || selectedEngine == .valkey {
                        Toggle("啟用 AOF 磁碟持久化", isOn: $enableAOF)
                    }
                    if selectedEngine == .memcached {
                        Stepper("記憶體上限：\(memoryLimitMB) MB", value: $memoryLimitMB, in: 32...4096, step: 64)
                    }

                    Toggle("開啟 DBDock 時自動啟動", isOn: $autoStart)
                    Toggle("建立後立即啟動實例", isOn: $startImmediately)
                }

                if let errorMessage {
                    Section {
                        Text(errorMessage)
                            .foregroundStyle(.red)
                    }
                }
            }
            .formStyle(.grouped)

            Divider()

            HStack {
                Spacer()
                Button("建立實例") {
                    createAction()
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
                .disabled(selectedBinary == nil)
            }
            .padding()
        }
        .frame(width: 520, height: 520)
        .onAppear {
            syncDefaults(for: selectedEngine)
        }
        .onChange(of: selectedEngine) { _, newEngine in
            syncDefaults(for: newEngine)
        }
    }

    private func syncDefaults(for engine: DatabaseEngineType) {
        portText = String(store.nextSuggestedPort(for: engine))
        username = engine.defaultUsername ?? ""
        selectedBinaryID = availableBinaries.first?.id ?? ""
    }

    private func createAction() {
        guard let binary = selectedBinary else { return }
        guard let port = Int(portText), port > 1024, port <= 65535 else {
            errorMessage = "請輸入有效的 Port（1025 ~ 65535）。"
            return
        }

        let options = InstanceOptions(
            username: username.isEmpty ? nil : username,
            password: password.isEmpty ? nil : password,
            autoStart: autoStart,
            enableReplicaSet: enableReplicaSet,
            enableAOF: enableAOF,
            memoryLimitMB: memoryLimitMB
        )

        do {
            let instance = try store.createInstance(
                name: name,
                binary: binary,
                port: port,
                options: options
            )
            dismiss()
            if startImmediately {
                Task { await store.startInstance(instance) }
            }
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
