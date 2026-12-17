import SwiftUI

struct InstanceDetailView: View {
    @Environment(InstanceStore.self) private var store
    let instance: DatabaseInstance

    @State private var selectedTab: DetailTab = .overview
    @State private var logSearch = ""
    @State private var copiedFeedback = false
    @State private var showDeleteConfirm = false

    enum DetailTab: String, CaseIterable, Identifiable {
        case overview = "總覽與連線", logs = "即時日誌"
        var id: String { rawValue }
    }

    var body: some View {
        let state = store.runtimeState(for: instance.id)
        let url = store.connectionURL(for: instance)
        let cli = store.cliCommand(for: instance)
        let layout = store.layout(for: instance)

        VStack(alignment: .leading, spacing: 0) {
            header(state)
            if let err = state.lastError {
                HStack(spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.red)
                    Text(err).font(.callout).foregroundStyle(.red); Spacer()
                }
                .padding(.horizontal, 18).padding(.bottom, 12)
            }
            Divider()
            Picker("", selection: $selectedTab) { ForEach(DetailTab.allCases) { Text($0.rawValue).tag($0) } }
                .pickerStyle(.segmented).frame(width: 240).padding(.horizontal, 18).padding(.vertical, 10)
            Divider()
            if selectedTab == .overview { overviewContent(state, url, cli, layout) } else { logsContent }
        }
        .task(id: instance.id) { await store.loadLogs(for: instance) }
        .confirmationDialog("確定要刪除實例「\(instance.name)」？", isPresented: $showDeleteConfirm, titleVisibility: .visible) {
            Button("刪除實例與所有資料", role: .destructive) { Task { await store.deleteInstance(instance) } }
            Button("取消", role: .cancel) {}
        } message: { Text("此操作會停止服務並永久移除該實例的 data、config 與 logs 目錄。") }
    }

    private func header(_ state: InstanceRuntimeState) -> some View {
        HStack(spacing: 14) {
            Image(systemName: instance.engine.sfSymbol).font(.system(size: 34)).foregroundStyle(instance.engine.accentColor)
                .frame(width: 48, height: 48).background(instance.engine.accentColor.opacity(0.12), in: RoundedRectangle(cornerRadius: 12))
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 8) {
                    Text(instance.name).font(.title2.bold())
                    StatusPill(status: state.status)
                    if state.status == .running && !state.activeConnections.isEmpty {
                        Label("已連線 \(state.activeConnections.count)", systemImage: "link").font(.caption.weight(.semibold))
                            .padding(.horizontal, 8).padding(.vertical, 3).background(Color.teal.opacity(0.15), in: Capsule()).foregroundStyle(.teal)
                    }
                }
                HStack(spacing: 8) {
                    Text("\(instance.engine.displayName) \(instance.version)"); Text("·"); Text(instance.binarySource.badgeTitle); Text("·")
                    Text("127.0.0.1:\(String(instance.port))").monospaced()
                }
                .font(.subheadline).foregroundStyle(.secondary)
            }
            Spacer()
            HStack(spacing: 8) {
                if state.isActive {
                    Button { Task { await store.restartInstance(instance) } } label: { Label("重啟", systemImage: "arrow.clockwise") }.disabled(state.status == .starting)
                    Button { Task { await store.stopInstance(instance) } } label: { Label("停止", systemImage: "stop.fill") }.buttonStyle(.borderedProminent).tint(.red)
                } else {
                    Button { Task { await store.startInstance(instance) } } label: { Label("啟動", systemImage: "play.fill") }.buttonStyle(.borderedProminent).tint(.green)
                }
            }
        }
        .padding(18)
    }

    private func overviewContent(_ state: InstanceRuntimeState, _ url: String, _ cli: String, _ layout: InstanceDirectoryLayout) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 4), spacing: 12) {
                    MetricCard(title: "Port", value: String(instance.port), icon: "network")
                    MetricCard(title: "PID", value: state.pid.map(String.init) ?? "—", icon: "cpu")
                    MetricCard(title: "記憶體", value: state.formattedMemory, icon: "memorychip")
                    MetricCard(title: "資料大小", value: state.formattedDataSize, icon: "internaldrive")
                }

                GroupBox("連線資訊與狀態檢查") {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            Text(url).font(.system(.callout, design: .monospaced)).textSelection(.enabled).lineLimit(1)
                            Spacer()
                            Button {
                                ExternalAppBridge.copyToClipboard(url); copiedFeedback = true
                                Task { try? await Task.sleep(for: .milliseconds(1500)); copiedFeedback = false }
                            } label: { Label(copiedFeedback ? "已複製" : "複製 URL", systemImage: copiedFeedback ? "checkmark" : "doc.on.doc") }
                                .buttonStyle(.bordered)
                        }
                        HStack(spacing: 14) {
                            Label("Host: 127.0.0.1", systemImage: "server.rack")
                            Label("Port: \(String(instance.port))", systemImage: "number")
                            if let u = instance.options.username ?? instance.engine.defaultUsername { Label("帳號: \(u)", systemImage: "person") }
                        }
                        .font(.caption.monospaced()).foregroundStyle(.secondary).textSelection(.enabled)
                        Divider()
                        connectionStatusRow(state)
                        if let res = store.connectionTestResults[instance.id] {
                            HStack(spacing: 8) {
                                Image(systemName: res.succeeded ? "checkmark.circle.fill" : "xmark.circle.fill").foregroundStyle(res.succeeded ? .green : .red)
                                Text(res.detail).font(.caption).foregroundStyle(res.succeeded ? Color.primary : Color.red)
                                Spacer()
                                Text("\(res.latencyMs) ms · \(res.checkedAt.formatted(date: .omitted, time: .standard))").font(.caption2.monospacedDigit()).foregroundStyle(.secondary)
                            }
                            .padding(.horizontal, 10).padding(.vertical, 6)
                            .background((res.succeeded ? Color.green : Color.red).opacity(0.08), in: RoundedRectangle(cornerRadius: 6))
                        }
                        Divider()
                        actionButtonsRow(url, cli, layout)
                    }
                    .padding(6)
                }

                GroupBox("實例設定與路徑") {
                    VStack(alignment: .leading, spacing: 8) {
                        Toggle("開啟 DBDock 時自動啟動此實例", isOn: optionBinding(\.autoStart))
                        Toggle("鎖定自訂設定檔（啟動時不覆寫 \(instance.engine.configFileName)）", isOn: optionBinding(\.lockCustomConfig))
                        Divider()
                        LabeledContent("執行檔") { Text(instance.serverBinaryPath).font(.caption.monospaced()).foregroundStyle(.secondary).textSelection(.enabled) }
                        LabeledContent("資料目錄") { Text(layout.dataURL.path).font(.caption.monospaced()).foregroundStyle(.secondary).textSelection(.enabled) }
                    }
                    .padding(6)
                }

                HStack { Spacer(); Button(role: .destructive) { showDeleteConfirm = true } label: { Label("刪除此實例", systemImage: "trash") } }
            }
            .padding(18)
        }
    }

    private func optionBinding(_ kp: WritableKeyPath<InstanceOptions, Bool>) -> Binding<Bool> {
        Binding(get: { instance.options[keyPath: kp] }, set: { v in var c = instance; c.options[keyPath: kp] = v; store.updateInstance(c) })
    }

    private func connectionStatusRow(_ state: InstanceRuntimeState) -> some View {
        let dot: Color = state.status != .running ? .gray.opacity(0.45) : (state.activeConnections.isEmpty ? .blue : .green)
        let txt = state.status != .running ? "服務未啟動，目前無外部連線" : (state.activeConnections.isEmpty ? "服務已就緒，目前尚無外部用戶端連線" : state.connectedClientSummary)
        let testing = store.testingConnectionIDs.contains(instance.id)
        return HStack(spacing: 10) {
            HStack(spacing: 6) {
                Circle().fill(dot).frame(width: 8, height: 8)
                Text(txt).font(.callout).foregroundStyle(state.status == .running && !state.activeConnections.isEmpty ? .primary : .secondary)
            }
            Spacer()
            Button { Task { await store.testConnection(for: instance) } } label: {
                if testing { HStack(spacing: 6) { ProgressView().controlSize(.small); Text("測試中…") } }
                else { Label("測試連線", systemImage: "antenna.radiowaves.left.and.right") }
            }
            .buttonStyle(.bordered).disabled(testing)
        }
    }

    private func actionButtonsRow(_ url: String, _ cli: String, _ layout: InstanceDirectoryLayout) -> some View {
        HStack(spacing: 10) {
            Button { ExternalAppBridge.openInTerminal(command: cli, preferredTerminalBundleID: store.settings.preferredTerminalBundleID) } label: { Label("開啟終端機 CLI", systemImage: "terminal") }
            let clients = ExternalAppBridge.installedDBClients(for: instance.engine)
            if clients.isEmpty {
                Button { ExternalAppBridge.openConnectionURL(url, preferredClientBundleID: nil) } label: { Label("以預設工具開啟", systemImage: "arrow.up.right.square") }
            } else {
                Menu { ForEach(clients) { c in Button(c.name) { ExternalAppBridge.openConnectionURL(url, preferredClientBundleID: c.id) } } } label: { Label("開啟 DB 工具", systemImage: "macwindow") }
            }
            Button { ExternalAppBridge.openFileInDefaultEditor(layout.configFileURL(for: instance.engine)) } label: { Label("編輯設定檔", systemImage: "slider.horizontal.3") }
            Button { ExternalAppBridge.revealInFinder(layout.rootURL) } label: { Label("開啟資料夾", systemImage: "folder") }
        }
    }

    private var logsContent: some View {
        let all = store.logsByInstance[instance.id] ?? []
        let filtered = logSearch.isEmpty ? all : all.filter { $0.localizedCaseInsensitiveContains(logSearch) }
        return VStack(spacing: 0) {
            HStack {
                TextField("篩選日誌關鍵字…", text: $logSearch).textFieldStyle(.roundedBorder).frame(maxWidth: 280)
                Spacer()
                Button("重新整理") { Task { await store.loadLogs(for: instance) } }
                Button("清空日誌") { Task { await store.clearLogs(for: instance) } }
            }
            .padding(.horizontal, 18).padding(.vertical, 8)
            Divider()
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 3) {
                    if filtered.isEmpty { Text("尚無日誌紀錄。").foregroundStyle(.secondary).padding() }
                    else { ForEach(Array(filtered.enumerated()), id: \.offset) { _, l in Text(l).font(.system(size: 11.5, design: .monospaced)).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading) } }
                }
                .padding(14)
            }
            .background(Color(nsColor: .textBackgroundColor))
        }
    }
}
