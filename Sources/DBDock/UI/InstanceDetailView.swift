import SwiftUI

struct InstanceDetailView: View {
    @Environment(InstanceStore.self) private var store
    let instance: DatabaseInstance

    @State private var selectedTab: DetailTab = .overview
    @State private var logSearch = ""
    @State private var copiedFeedback = false
    @State private var showDeleteConfirm = false

    enum DetailTab: String, CaseIterable, Identifiable {
        case overview = "總覽與連線"
        case logs = "即時日誌"
        var id: String { rawValue }
    }

    var body: some View {
        let state = store.runtimeState(for: instance.id)
        let connectionURL = store.connectionURL(for: instance)
        let cliCommand = store.cliCommand(for: instance)
        let layout = store.layout(for: instance)

        VStack(alignment: .leading, spacing: 0) {
            // Header
            HStack(alignment: .center, spacing: 14) {
                Image(systemName: instance.engine.sfSymbol)
                    .font(.system(size: 34))
                    .foregroundStyle(instance.engine.accentColor)
                    .frame(width: 48, height: 48)
                    .background(instance.engine.accentColor.opacity(0.12), in: RoundedRectangle(cornerRadius: 12))

                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 8) {
                        Text(instance.name)
                            .font(.title2.bold())
                        StatusPill(status: state.status)
                        if state.status == .running && !state.activeConnections.isEmpty {
                            Label("已連線 \(state.activeConnections.count)", systemImage: "link")
                                .font(.caption.weight(.semibold))
                                .padding(.horizontal, 8)
                                .padding(.vertical, 3)
                                .background(Color.teal.opacity(0.15), in: Capsule())
                                .foregroundStyle(.teal)
                        }
                    }
                    HStack(spacing: 8) {
                        Text("\(instance.engine.displayName) \(instance.version)")
                        Text("·")
                        Text(instance.binarySource.badgeTitle)
                        Text("·")
                        Text("127.0.0.1:\(String(instance.port))")
                            .monospaced()
                    }
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                }

                Spacer()

                HStack(spacing: 8) {
                    if state.isActive {
                        Button {
                            Task { await store.restartInstance(instance) }
                        } label: {
                            Label("重啟", systemImage: "arrow.clockwise")
                        }
                        .disabled(state.status == .starting)

                        Button {
                            Task { await store.stopInstance(instance) }
                        } label: {
                            Label("停止", systemImage: "stop.fill")
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(.red)
                    } else {
                        Button {
                            Task { await store.startInstance(instance) }
                        } label: {
                            Label("啟動", systemImage: "play.fill")
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(.green)
                    }
                }
            }
            .padding(18)

            if let error = state.lastError {
                HStack(spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(.red)
                    Text(error)
                        .font(.callout)
                        .foregroundStyle(.red)
                    Spacer()
                }
                .padding(.horizontal, 18)
                .padding(.bottom, 12)
            }

            Divider()

            Picker("", selection: $selectedTab) {
                ForEach(DetailTab.allCases) { tab in
                    Text(tab.rawValue).tag(tab)
                }
            }
            .pickerStyle(.segmented)
            .frame(width: 240)
            .padding(.horizontal, 18)
            .padding(.vertical, 10)

            Divider()

            switch selectedTab {
            case .overview:
                overviewContent(state: state, connectionURL: connectionURL, cliCommand: cliCommand, layout: layout)
            case .logs:
                logsContent
            }
        }
        .task(id: instance.id) {
            await store.loadLogs(for: instance)
        }
        .confirmationDialog(
            "確定要刪除實例「\(instance.name)」？",
            isPresented: $showDeleteConfirm,
            titleVisibility: .visible
        ) {
            Button("刪除實例與所有資料", role: .destructive) {
                Task { await store.deleteInstance(instance) }
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("此操作會停止服務並永久移除該實例的 data、config 與 logs 目錄。")
        }
    }

    private func overviewContent(
        state: InstanceRuntimeState,
        connectionURL: String,
        cliCommand: String,
        layout: InstanceDirectoryLayout
    ) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                // Metrics Grid
                LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible()), GridItem(.flexible()), GridItem(.flexible())], spacing: 12) {
                    MetricCard(title: "Port", value: String(instance.port), icon: "network")
                    MetricCard(title: "PID", value: state.pid.map(String.init) ?? "—", icon: "cpu")
                    MetricCard(title: "記憶體", value: state.formattedMemory, icon: "memorychip")
                    MetricCard(
                        title: "資料大小",
                        value: ByteCountFormatter.string(fromByteCount: StoragePaths.directorySizeBytes(at: layout.dataURL), countStyle: .file),
                        icon: "internaldrive"
                    )
                }

                // Connection URL Box
                GroupBox("連線資訊與狀態檢查") {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            Text(connectionURL)
                                .font(.system(.callout, design: .monospaced))
                                .textSelection(.enabled)
                                .lineLimit(1)
                            Spacer()
                            Button {
                                ExternalAppBridge.copyToClipboard(connectionURL)
                                copiedFeedback = true
                                DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                                    copiedFeedback = false
                                }
                            } label: {
                                Label(copiedFeedback ? "已複製" : "複製 URL", systemImage: copiedFeedback ? "checkmark" : "doc.on.doc")
                            }
                            .buttonStyle(.bordered)
                        }

                        HStack(spacing: 14) {
                            Label("Host: 127.0.0.1", systemImage: "server.rack")
                            Label("Port: \(String(instance.port))", systemImage: "number")
                            if let user = instance.options.username ?? instance.engine.defaultUsername {
                                Label("帳號: \(user)", systemImage: "person")
                            }
                        }
                        .font(.caption.monospaced())
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)

                        Divider()

                        // Live external connections + Test Connection button
                        HStack(spacing: 10) {
                            HStack(spacing: 6) {
                                Circle()
                                    .fill(connectionIndicatorColor(state: state))
                                    .frame(width: 8, height: 8)
                                Text(connectionStatusText(state: state))
                                    .font(.callout)
                                    .foregroundStyle(state.status == .running && !state.activeConnections.isEmpty ? .primary : .secondary)
                            }

                            Spacer()

                            let isTesting = store.testingConnectionIDs.contains(instance.id)
                            Button {
                                Task { await store.testConnection(for: instance) }
                            } label: {
                                if isTesting {
                                    HStack(spacing: 6) {
                                        ProgressView()
                                            .controlSize(.small)
                                        Text("測試中…")
                                    }
                                } else {
                                    Label("測試連線", systemImage: "antenna.radiowaves.left.and.right")
                                }
                            }
                            .buttonStyle(.bordered)
                            .disabled(isTesting)
                        }

                        if let testResult = store.connectionTestResults[instance.id] {
                            HStack(spacing: 8) {
                                Image(systemName: testResult.succeeded ? "checkmark.circle.fill" : "xmark.circle.fill")
                                    .foregroundStyle(testResult.succeeded ? .green : .red)
                                Text(testResult.detail)
                                    .font(.caption)
                                    .foregroundStyle(testResult.succeeded ? Color.primary : Color.red)
                                Spacer()
                                Text("\(testResult.latencyMs) ms · \(testResult.checkedAt.formatted(date: .omitted, time: .standard))")
                                    .font(.caption2.monospacedDigit())
                                    .foregroundStyle(.secondary)
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(
                                (testResult.succeeded ? Color.green : Color.red).opacity(0.08),
                                in: RoundedRectangle(cornerRadius: 6)
                            )
                        }

                        Divider()

                        HStack(spacing: 10) {
                            Button {
                                ExternalAppBridge.openInTerminal(
                                    command: cliCommand,
                                    preferredTerminalBundleID: store.settings.preferredTerminalBundleID
                                )
                            } label: {
                                Label("開啟終端機 CLI", systemImage: "terminal")
                            }

                            let clients = ExternalAppBridge.installedDBClients(for: instance.engine)
                            if clients.isEmpty {
                                Button {
                                    ExternalAppBridge.openConnectionURL(connectionURL, preferredClientBundleID: nil)
                                } label: {
                                    Label("以預設工具開啟", systemImage: "arrow.up.right.square")
                                }
                            } else {
                                Menu {
                                    ForEach(clients) { client in
                                        Button(client.name) {
                                            ExternalAppBridge.openConnectionURL(connectionURL, preferredClientBundleID: client.id)
                                        }
                                    }
                                } label: {
                                    Label("開啟 DB 工具", systemImage: "macwindow")
                                }
                            }

                            Button {
                                ExternalAppBridge.openFileInDefaultEditor(layout.configFileURL(for: instance.engine))
                            } label: {
                                Label("編輯設定檔", systemImage: "slider.horizontal.3")
                            }

                            Button {
                                ExternalAppBridge.revealInFinder(layout.rootURL)
                            } label: {
                                Label("開啟資料夾", systemImage: "folder")
                            }
                        }
                    }
                    .padding(6)
                }

                // Instance Settings & Paths
                GroupBox("實例設定與路徑") {
                    VStack(alignment: .leading, spacing: 8) {
                        Toggle("開啟 DBDock 時自動啟動此實例", isOn: Binding(
                            get: { instance.options.autoStart },
                            set: { newValue in
                                var copy = instance
                                copy.options.autoStart = newValue
                                store.updateInstance(copy)
                            }
                        ))

                        Toggle("鎖定自訂設定檔（啟動時不覆寫 \(instance.engine.configFileName)）", isOn: Binding(
                            get: { instance.options.lockCustomConfig },
                            set: { newValue in
                                var copy = instance
                                copy.options.lockCustomConfig = newValue
                                store.updateInstance(copy)
                            }
                        ))

                        Divider()

                        LabeledContent("執行檔") {
                            Text(instance.serverBinaryPath)
                                .font(.caption.monospaced())
                                .foregroundStyle(.secondary)
                                .textSelection(.enabled)
                        }
                        LabeledContent("資料目錄") {
                            Text(layout.dataURL.path)
                                .font(.caption.monospaced())
                                .foregroundStyle(.secondary)
                                .textSelection(.enabled)
                        }
                    }
                    .padding(6)
                }

                HStack {
                    Spacer()
                    Button(role: .destructive) {
                        showDeleteConfirm = true
                    } label: {
                        Label("刪除此實例", systemImage: "trash")
                    }
                }
            }
            .padding(18)
        }
    }

    private func connectionIndicatorColor(state: InstanceRuntimeState) -> Color {
        guard state.status == .running else { return .gray.opacity(0.45) }
        return state.activeConnections.isEmpty ? .blue : .green
    }

    private func connectionStatusText(state: InstanceRuntimeState) -> String {
        guard state.status == .running else {
            return "服務未啟動，目前無外部連線"
        }
        if state.activeConnections.isEmpty {
            return "服務已就緒，目前尚無外部用戶端連線"
        }
        return state.connectedClientSummary
    }

    private var logsContent: some View {
        let allLines = store.logsByInstance[instance.id] ?? []
        let filtered = logSearch.isEmpty
            ? allLines
            : allLines.filter { $0.localizedCaseInsensitiveContains(logSearch) }

        return VStack(spacing: 0) {
            HStack {
                TextField("篩選日誌關鍵字…", text: $logSearch)
                    .textFieldStyle(.roundedBorder)
                    .frame(maxWidth: 280)
                Spacer()
                Button("重新整理") {
                    Task { await store.loadLogs(for: instance) }
                }
                Button("清空日誌") {
                    Task { await store.clearLogs(for: instance) }
                }
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 8)

            Divider()

            ScrollView {
                LazyVStack(alignment: .leading, spacing: 3) {
                    if filtered.isEmpty {
                        Text("尚無日誌紀錄。")
                            .foregroundStyle(.secondary)
                            .padding()
                    } else {
                        ForEach(Array(filtered.enumerated()), id: \.offset) { _, line in
                            Text(line)
                                .font(.system(size: 11.5, design: .monospaced))
                                .textSelection(.enabled)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                }
                .padding(14)
            }
            .background(Color(nsColor: .textBackgroundColor))
        }
    }
}

private struct StatusPill: View {
    let status: InstanceStatus

    var body: some View {
        Text(status.label)
            .font(.caption.weight(.semibold))
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(tintColor.opacity(0.15), in: Capsule())
            .foregroundStyle(tintColor)
    }

    private var tintColor: Color {
        switch status {
        case .running: .green
        case .starting, .stopping: .orange
        case .error: .red
        case .stopped: .secondary
        }
    }
}

private struct MetricCard: View {
    let title: String
    let value: String
    let icon: String

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label(title, systemImage: icon)
                .font(.caption)
                .foregroundStyle(.secondary)
            Text(value)
                .font(.title3.weight(.semibold).monospacedDigit())
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 10))
    }
}
