import SwiftUI

struct MainWindowView: View {
    @Environment(InstanceStore.self) private var store
    @Environment(\.openWindow) private var openWindow
    @State private var showCreateSheet = false

    var body: some View {
        @Bindable var bindableStore = store

        NavigationSplitView {
            List(selection: $bindableStore.selectedInstanceID) {
                if store.instances.isEmpty {
                    ContentUnavailableView {
                        Label("尚未建立資料庫實例", systemImage: "cylinder.split.1x2")
                    } description: {
                        Text("點擊右上角「+」建立第一個本地資料庫實例。")
                    }
                    .listRowSeparator(.hidden)
                } else {
                    ForEach(store.instances) { instance in
                        sidebarRow(instance).tag(instance.id)
                    }
                }
            }
            .listStyle(.sidebar)
            .navigationSplitViewColumnWidth(min: 240, ideal: 270, max: 340)
            .safeAreaInset(edge: .bottom) {
                HStack {
                    Label("已偵測 \(store.installedBinaries.count) 個執行檔", systemImage: "shippingbox")
                        .font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    Button("版本中心") { openWindow(id: "versions") }.buttonStyle(.link).font(.caption)
                }
                .padding(.horizontal, 14).padding(.vertical, 8).background(.bar)
            }
        } detail: {
            VStack(spacing: 0) {
                BannerBar(message: $bindableStore.bannerMessage)
                if let selected = store.selectedInstance {
                    InstanceDetailView(instance: selected)
                } else {
                    ContentUnavailableView {
                        Label("DBDock 本地資料庫中心", systemImage: "cylinder.split.1x2.fill")
                    } description: {
                        Text("原生 macOS 多引擎、多版本資料庫管理工具。\n支援 MySQL、MariaDB、PostgreSQL、Redis、Valkey、MongoDB 與 Memcached。")
                    } actions: {
                        Button("建立新實例") { showCreateSheet = true }.buttonStyle(.borderedProminent)
                        Button("開啟版本管理中心") { openWindow(id: "versions") }
                    }
                }
            }
        }
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                Button { Task { await store.startAll() } } label: { Label("全部啟動", systemImage: "play.fill") }
                    .disabled(store.instances.isEmpty)
                Button { Task { await store.stopAll() } } label: { Label("全部停止", systemImage: "stop.fill") }
                    .disabled(store.runningCount == 0)
                Button { openWindow(id: "versions") } label: { Label("版本中心", systemImage: "arrow.down.circle") }
                Button { showCreateSheet = true } label: { Label("新增實例", systemImage: "plus") }
            }
        }
        .sheet(isPresented: $showCreateSheet) { CreateInstanceSheet().environment(store) }
    }

    private func sidebarRow(_ instance: DatabaseInstance) -> some View {
        let state = store.runtimeState(for: instance.id)
        return HStack(spacing: 10) {
            Image(systemName: instance.engine.sfSymbol)
                .font(.title3).foregroundStyle(instance.engine.accentColor).frame(width: 24)
            VStack(alignment: .leading, spacing: 2) {
                Text(instance.name).font(.headline).lineLimit(1)
                HStack(spacing: 6) {
                    Text("\(instance.engine.displayName) \(instance.version)")
                    Text("·")
                    Text(":\(String(instance.port))").monospacedDigit()
                }
                .font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            StatusDot(status: state.status)
        }
        .padding(.vertical, 3)
    }
}
