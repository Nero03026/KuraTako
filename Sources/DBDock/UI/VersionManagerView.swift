import SwiftUI

private enum VersionManagerSelection: Hashable {
    case database(DatabaseEngineType)
    case runtime(DevRuntimeType)
}

struct VersionManagerView: View {
    @Environment(InstanceStore.self) private var store
    @State private var selection: VersionManagerSelection = .database(.mysql)
    @State private var onlyLTS = false
    @State private var showBrewLogs = false
    @State private var showRemoteManifest = false

    private var hasCustomManifest: Bool {
        let trimmed = store.settings.manifestURL.trimmingCharacters(in: .whitespacesAndNewlines)
        return !trimmed.isEmpty && !trimmed.contains("downloads.dbdock.dev")
    }

    var body: some View {
        NavigationSplitView {
            List(selection: $selection) {
                Section("資料庫引擎") {
                    ForEach(DatabaseEngineType.allCases) { engine in
                        HStack {
                            Image(systemName: engine.sfSymbol)
                                .foregroundStyle(engine.accentColor)
                                .frame(width: 20)
                            VStack(alignment: .leading) {
                                Text(engine.displayName)
                                    .font(.headline)
                                Text(engine.category)
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            let count = store.installedBinaries.filter { $0.engine == engine }.count
                            if count > 0 {
                                Text("\(count)")
                                    .font(.caption.monospacedDigit())
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 2)
                                    .background(.quaternary, in: Capsule())
                            }
                        }
                        .tag(VersionManagerSelection.database(engine))
                    }
                }

                Section("開發執行環境") {
                    ForEach(DevRuntimeType.allCases) { runtime in
                        HStack {
                            Image(systemName: runtime.sfSymbol)
                                .foregroundStyle(runtime.accentColor)
                                .frame(width: 20)
                            VStack(alignment: .leading) {
                                Text(runtime.displayName)
                                    .font(.headline)
                                Text(runtime.category)
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            let count = store.installedRuntimes.filter { $0.runtime == runtime }.count
                            if count > 0 {
                                Text("\(count)")
                                    .font(.caption.monospacedDigit())
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 2)
                                    .background(.quaternary, in: Capsule())
                            }
                        }
                        .tag(VersionManagerSelection.runtime(runtime))
                    }
                }
            }
            .navigationSplitViewColumnWidth(min: 210, ideal: 230)
        } detail: {
            VStack(spacing: 0) {
                if let banner = store.bannerMessage {
                    HStack(spacing: 8) {
                        Image(systemName: "info.circle.fill")
                            .foregroundStyle(.blue)
                        Text(banner)
                            .font(.callout)
                            .lineLimit(3)
                        Spacer()
                        Button {
                            store.bannerMessage = nil
                        } label: {
                            Image(systemName: "xmark")
                                .font(.caption)
                        }
                        .buttonStyle(.plain)
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .background(Color.blue.opacity(0.1))
                    Divider()
                }

                detailHeader

                if !store.isHomebrewAvailable {
                    Divider()
                    HStack(spacing: 12) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundStyle(.orange)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("尚未偵測到 Homebrew")
                                .font(.callout.weight(.semibold))
                            Text("安裝 Homebrew 後即可在此直接一鍵安裝所有資料庫與開發環境版本。")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button("複製安裝指令") {
                            ExternalAppBridge.copyToClipboard(HomebrewManager.installCommand)
                            store.bannerMessage = "已複製 Homebrew 安裝指令，請貼上到終端機執行，完成後點擊「重新掃描」。"
                        }
                        Button("在終端機安裝") {
                            ExternalAppBridge.openInTerminal(
                                command: HomebrewManager.installCommand,
                                preferredTerminalBundleID: store.settings.preferredTerminalBundleID
                            )
                        }
                        .buttonStyle(.borderedProminent)
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    .background(Color.orange.opacity(0.1))
                }

                if store.activeHomebrewFormula != nil || !store.homebrewOutputLines.isEmpty {
                    Divider()
                    HomebrewProgressBar(showLogs: $showBrewLogs)
                }

                Divider()

                switch selection {
                case .database(let engine):
                    databaseDetailList(for: engine)
                case .runtime(let runtime):
                    runtimeDetailList(for: runtime)
                }
            }
        }
    }

    private var detailHeader: some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                switch selection {
                case .database(let engine):
                    Text("\(engine.displayName) 版本管理")
                        .font(.title3.bold())
                    Text("透過本機 Homebrew 一鍵安裝與管理多版本資料庫，亦支援自訂遠端 Manifest。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                case .runtime(let runtime):
                    Text("\(runtime.displayName) 版本管理")
                        .font(.title3.bold())
                    Text("透過 Homebrew 一鍵安裝、移除多版本 \(runtime.displayName)，並可快速切換系統預設版本。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            Spacer()
            Toggle("僅顯示 LTS", isOn: $onlyLTS)
                .toggleStyle(.checkbox)
            Button {
                Task { await store.refreshBinariesAndManifest() }
            } label: {
                Label("重新掃描", systemImage: "arrow.clockwise")
            }
            .disabled(store.isScanningBinaries || store.activeHomebrewFormula != nil)
        }
        .padding()
    }

    private func databaseDetailList(for selectedEngine: DatabaseEngineType) -> some View {
        List {
            Section("本機已偵測 / 已安裝") {
                let installed = store.installedBinaries.filter { $0.engine == selectedEngine }
                if installed.isEmpty {
                    Text("尚未安裝任何 \(selectedEngine.displayName) 版本。請從下方「Homebrew 一鍵安裝」選擇版本。")
                        .foregroundStyle(.secondary)
                        .font(.callout)
                } else {
                    ForEach(installed) { binary in
                        InstalledBinaryRow(binary: binary)
                    }
                }
            }

            Section("Homebrew 一鍵安裝") {
                let specs = HomebrewFormulaCatalog.specs(for: selectedEngine)
                    .filter { !onlyLTS || $0.lts }

                if specs.isEmpty {
                    Text("目前篩選條件下無符合的 Homebrew 套件。")
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(specs) { spec in
                        HomebrewFormulaRow(spec: spec)
                    }
                }
            }

            Section {
                DisclosureGroup(
                    isExpanded: Binding(
                        get: { showRemoteManifest || hasCustomManifest },
                        set: { showRemoteManifest = $0 }
                    )
                ) {
                    if !hasCustomManifest {
                        Text("遠端獨立下載伺服器尚未設定（目前為範例清單）。建議使用上方「Homebrew 一鍵安裝」，或於「設定」填入你自己的 Manifest 網址。")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .padding(.vertical, 4)
                    }

                    let entries = (store.remoteManifest?.entries(for: selectedEngine) ?? [])
                        .filter { !onlyLTS || $0.lts }

                    if entries.isEmpty {
                        Text("目前清單中無符合條件的版本。")
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(entries) { entry in
                            RemoteEntryRow(engine: selectedEngine, entry: entry)
                        }
                    }
                } label: {
                    HStack(spacing: 6) {
                        Text("遠端獨立版本（自訂 Manifest）")
                            .font(.callout.weight(.medium))
                        if !hasCustomManifest {
                            Text("範例")
                                .font(.caption2)
                                .padding(.horizontal, 5)
                                .padding(.vertical, 1)
                                .background(.quaternary, in: Capsule())
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }
        }
    }

    private func runtimeDetailList(for selectedRuntime: DevRuntimeType) -> some View {
        List {
            Section("本機已安裝版本") {
                let installed = store.installedRuntimes.filter { $0.runtime == selectedRuntime }
                if installed.isEmpty {
                    Text("尚未安裝任何 \(selectedRuntime.displayName) 版本。請從下方「Homebrew 一鍵安裝」選擇版本。")
                        .foregroundStyle(.secondary)
                        .font(.callout)
                } else {
                    ForEach(installed) { item in
                        InstalledRuntimeRow(item: item)
                    }
                }
            }

            Section("Homebrew 一鍵安裝") {
                let specs = RuntimeFormulaCatalog.specs(for: selectedRuntime)
                    .filter { !onlyLTS || $0.lts }

                if specs.isEmpty {
                    Text("目前篩選條件下無符合的 Homebrew 套件。")
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(specs) { spec in
                        RuntimeFormulaRow(spec: spec)
                    }
                }
            }
        }
    }
}

private struct HomebrewProgressBar: View {
    @Environment(InstanceStore.self) private var store
    @Binding var showLogs: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                if let formula = store.activeHomebrewFormula {
                    ProgressView()
                        .controlSize(.small)
                    Text("Homebrew 正在\(store.activeHomebrewAction ?? "處理") \(formula)…")
                        .font(.callout.weight(.medium))
                } else {
                    Image(systemName: "terminal")
                        .foregroundStyle(.secondary)
                    Text("最近一次 Homebrew 執行紀錄")
                        .font(.callout.weight(.medium))
                        .foregroundStyle(.secondary)
                }

                Spacer()

                Button(showLogs ? "隱藏日誌" : "檢視日誌") {
                    showLogs.toggle()
                }
                .buttonStyle(.link)
                .font(.caption)

                if store.activeHomebrewFormula == nil {
                    Button {
                        store.clearHomebrewOutput()
                        showLogs = false
                    } label: {
                        Image(systemName: "xmark")
                            .font(.caption)
                    }
                    .buttonStyle(.plain)
                }
            }

            if let latest = store.homebrewOutputLines.last, !showLogs {
                Text(latest)
                    .font(.caption.monospaced())
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }

            if showLogs {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 2) {
                            ForEach(Array(store.homebrewOutputLines.enumerated()), id: \.offset) { idx, line in
                                Text(line)
                                    .font(.caption2.monospaced())
                                    .foregroundStyle(.secondary)
                                    .textSelection(.enabled)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .id(idx)
                            }
                        }
                        .padding(8)
                    }
                    .frame(height: 120)
                    .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 6))
                    .onChange(of: store.homebrewOutputLines.count) { _, newCount in
                        if newCount > 0 {
                            proxy.scrollTo(newCount - 1, anchor: .bottom)
                        }
                    }
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(.bar)
    }
}

private struct InstalledBinaryRow: View {
    @Environment(InstanceStore.self) private var store
    let binary: InstalledBinary

    var body: some View {
        let refs = store.instanceReferenceCount(for: binary.engine, version: binary.version)
        let isRemoving = binary.source == .homebrew
            && binary.formulaName != nil
            && store.activeHomebrewFormula == binary.formulaName

        HStack {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(binary.version)
                        .font(.headline.monospacedDigit())
                    Text(binary.source.badgeTitle)
                        .font(.caption2.weight(.medium))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Color.blue.opacity(0.12), in: Capsule())
                        .foregroundStyle(.blue)
                    if let formula = binary.formulaName {
                        Text(formula)
                            .font(.caption2.monospaced())
                            .foregroundStyle(.secondary)
                    }
                }
                Text(binary.serverBinaryPath)
                    .font(.caption.monospaced())
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }

            Spacer()

            if refs > 0 {
                Text("使用中 (\(refs))")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            if isRemoving {
                HStack(spacing: 6) {
                    ProgressView()
                        .controlSize(.small)
                    Text("移除中…")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            } else if binary.source == .managedDownload {
                Button("移除", role: .destructive) {
                    Task { await store.removeManagedBinary(binary) }
                }
                .disabled(refs > 0)
            } else if binary.source == .homebrew, binary.formulaName != nil {
                Button("移除", role: .destructive) {
                    Task { await store.uninstallHomebrewBinary(binary) }
                }
                .disabled(refs > 0 || store.activeHomebrewFormula != nil || !store.isHomebrewAvailable)
                .help(refs > 0 ? "仍有實例使用此版本，無法移除" : "透過 Homebrew 移除此套件")
            }
        }
        .padding(.vertical, 3)
    }
}

private struct InstalledRuntimeRow: View {
    @Environment(InstanceStore.self) private var store
    let item: InstalledRuntime

    var body: some View {
        let isBusyWithThis = store.activeHomebrewFormula == item.formulaName

        HStack {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(item.version)
                        .font(.headline.monospacedDigit())
                    if item.isDefault {
                        Text("目前預設")
                            .font(.caption2.bold())
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Color.green.opacity(0.15), in: Capsule())
                            .foregroundStyle(.green)
                    }
                    Text("Homebrew")
                        .font(.caption2.weight(.medium))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Color.blue.opacity(0.12), in: Capsule())
                        .foregroundStyle(.blue)
                    Text(item.formulaName)
                        .font(.caption2.monospaced())
                        .foregroundStyle(.secondary)
                }
                Text(item.binaryPath)
                    .font(.caption.monospaced())
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }

            Spacer()

            if isBusyWithThis {
                HStack(spacing: 6) {
                    ProgressView()
                        .controlSize(.small)
                    Text("\(store.activeHomebrewAction ?? "處理")中…")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            } else {
                HStack(spacing: 8) {
                    Button {
                        ExternalAppBridge.copyToClipboard(item.binaryPath)
                        store.bannerMessage = "已複製執行檔路徑：\(item.binaryPath)"
                    } label: {
                        Image(systemName: "doc.on.doc")
                    }
                    .buttonStyle(.borderless)
                    .help("複製執行檔路徑")

                    if !item.isDefault {
                        Button("設為預設") {
                            Task { await store.setDefaultRuntime(item) }
                        }
                        .buttonStyle(.bordered)
                        .disabled(store.activeHomebrewFormula != nil || !store.isHomebrewAvailable)
                        .help("透過 brew link 將此版本設為系統預設 \(item.runtime.executableName)")
                    }

                    Button("移除", role: .destructive) {
                        Task { await store.uninstallRuntime(item) }
                    }
                    .disabled(store.activeHomebrewFormula != nil || !store.isHomebrewAvailable)
                    .help("透過 Homebrew 移除此套件")
                }
            }
        }
        .padding(.vertical, 3)
    }
}

private struct HomebrewFormulaRow: View {
    @Environment(InstanceStore.self) private var store
    let spec: HomebrewFormulaSpec

    var body: some View {
        let isInstalled = store.isHomebrewFormulaInstalled(spec)
        let isInstalling = store.activeHomebrewFormula == spec.formula

        HStack {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(spec.displayVersion)
                        .font(.headline.monospacedDigit())
                    if spec.lts {
                        Text("LTS")
                            .font(.caption2.bold())
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1)
                            .background(Color.green.opacity(0.15), in: Capsule())
                            .foregroundStyle(.green)
                    }
                    Text(spec.formula)
                        .font(.caption2.monospaced())
                        .padding(.horizontal, 6)
                        .padding(.vertical, 1)
                        .background(.quaternary, in: Capsule())
                        .foregroundStyle(.secondary)
                }
                Text(spec.subtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Spacer()

            if isInstalling {
                HStack(spacing: 6) {
                    ProgressView()
                        .controlSize(.small)
                    Text("安裝中…")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
            } else if isInstalled {
                Label("已安裝", systemImage: "checkmark.circle.fill")
                    .font(.callout)
                    .foregroundStyle(.green)
            } else {
                Button("安裝") {
                    Task { await store.installHomebrewFormula(spec) }
                }
                .buttonStyle(.borderedProminent)
                .disabled(!store.isHomebrewAvailable || store.activeHomebrewFormula != nil)
            }
        }
        .padding(.vertical, 3)
    }
}

private struct RuntimeFormulaRow: View {
    @Environment(InstanceStore.self) private var store
    let spec: RuntimeFormulaSpec

    var body: some View {
        let isInstalled = store.isRuntimeFormulaInstalled(spec)
        let isInstalling = store.activeHomebrewFormula == spec.formula

        HStack {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(spec.displayVersion)
                        .font(.headline.monospacedDigit())
                    if spec.lts {
                        Text("LTS")
                            .font(.caption2.bold())
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1)
                            .background(Color.green.opacity(0.15), in: Capsule())
                            .foregroundStyle(.green)
                    }
                    Text(spec.formula)
                        .font(.caption2.monospaced())
                        .padding(.horizontal, 6)
                        .padding(.vertical, 1)
                        .background(.quaternary, in: Capsule())
                        .foregroundStyle(.secondary)
                }
                Text(spec.subtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Spacer()

            if isInstalling {
                HStack(spacing: 6) {
                    ProgressView()
                        .controlSize(.small)
                    Text("安裝中…")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
            } else if isInstalled {
                Label("已安裝", systemImage: "checkmark.circle.fill")
                    .font(.callout)
                    .foregroundStyle(.green)
            } else {
                Button("安裝") {
                    Task { await store.installRuntimeFormula(spec) }
                }
                .buttonStyle(.borderedProminent)
                .disabled(!store.isHomebrewAvailable || store.activeHomebrewFormula != nil)
            }
        }
        .padding(.vertical, 3)
    }
}

private struct RemoteEntryRow: View {
    @Environment(InstanceStore.self) private var store
    let engine: DatabaseEngineType
    let entry: RemoteBinaryEntry

    var body: some View {
        let key = "\(engine.rawValue)-\(entry.version)"
        let progress = store.downloadProgress[key]
        let isInstalled = store.installedBinaries.contains {
            $0.engine == engine && $0.version == entry.version && $0.source == .managedDownload
        }

        HStack {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(entry.version)
                        .font(.headline.monospacedDigit())
                    if entry.lts {
                        Text("LTS")
                            .font(.caption2.bold())
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1)
                            .background(Color.green.opacity(0.15), in: Capsule())
                            .foregroundStyle(.green)
                    }
                    if entry.requiresRosetta {
                        Text("Rosetta 2")
                            .font(.caption2.bold())
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1)
                            .background(Color.orange.opacity(0.15), in: Capsule())
                            .foregroundStyle(.orange)
                    }
                    Text(entry.arch)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                Text("大小：\(entry.formattedSize)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Spacer()

            if let progress {
                ProgressView(value: progress)
                    .frame(width: 110)
            } else if isInstalled {
                Label("已下載", systemImage: "checkmark.circle.fill")
                    .font(.callout)
                    .foregroundStyle(.green)
            } else {
                Button("下載") {
                    Task { await store.downloadRemoteBinary(engine: engine, entry: entry) }
                }
                .buttonStyle(.bordered)
            }
        }
        .padding(.vertical, 3)
    }
}
