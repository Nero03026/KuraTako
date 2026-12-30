import SwiftUI

private enum VersionManagerSelection: Hashable {
    case database(DatabaseEngineType), runtime(DevRuntimeType)
}

struct VersionManagerView: View {
    @Environment(InstanceStore.self) private var store
    @State private var selection: VersionManagerSelection = .database(.mysql)
    @State private var onlyLTS = false
    @State private var showBrewLogs = false
    @State private var showRemoteManifest = false
    @State private var pendingUpgrade: PendingUpgrade?

    private var hasCustomManifest: Bool {
        let t = store.settings.manifestURL.trimmingCharacters(in: .whitespacesAndNewlines)
        return !t.isEmpty && !t.contains("downloads.dbdock.dev")
    }

    var body: some View {
        @Bindable var bindableStore = store
        NavigationSplitView {
            List(selection: $selection) {
                Section("資料庫引擎") {
                    ForEach(DatabaseEngineType.allCases) { e in
                        sidebarItem(e.displayName, e.category, e.sfSymbol, e.accentColor, store.installedBinaries.filter { $0.engine == e }.count,
                                    updates: store.installedBinaries.filter { $0.engine == e && store.outdatedInfo(forFormula: $0.formulaName) != nil }.count)
                            .tag(VersionManagerSelection.database(e))
                    }
                }
                Section("開發執行環境") {
                    ForEach(DevRuntimeType.allCases) { r in
                        sidebarItem(r.displayName, r.category, r.sfSymbol, r.accentColor, store.installedRuntimes.filter { $0.runtime == r }.count,
                                    updates: store.installedRuntimes.filter { $0.runtime == r && store.outdatedInfo(forFormula: $0.formulaName) != nil }.count)
                            .tag(VersionManagerSelection.runtime(r))
                    }
                }
            }
            .navigationSplitViewColumnWidth(min: 210, ideal: 230)
        } detail: {
            VStack(spacing: 0) {
                BannerBar(message: $bindableStore.bannerMessage, lineLimit: 3)
                detailHeader
                if !store.isHomebrewAvailable { Divider(); homebrewMissingBanner }
                if store.activeHomebrewFormula != nil || !store.homebrewOutputLines.isEmpty { Divider(); HomebrewProgressBar(showLogs: $showBrewLogs) }
                Divider()
                switch selection {
                case .database(let e): databaseDetailList(for: e)
                case .runtime(let r): runtimeDetailList(for: r)
                }
            }
        }
        .alert(pendingUpgrade?.title ?? "", isPresented: Binding(get: { pendingUpgrade != nil }, set: { if !$0 { pendingUpgrade = nil } }), presenting: pendingUpgrade) { pending in
            Button(pending.confirmTitle) {
                Task {
                    switch pending.target {
                    case .binary(let b): await store.upgradeHomebrewBinary(b)
                    case .runtime(let r): await store.upgradeRuntime(r)
                    }
                }
            }
            Button("取消", role: .cancel) {}
        } message: { pending in
            Text(pending.message)
        }
    }

    private func sidebarItem(_ title: String, _ subtitle: String, _ icon: String, _ color: Color, _ count: Int, updates: Int) -> some View {
        HStack {
            Image(systemName: icon).foregroundStyle(color).frame(width: 20)
            VStack(alignment: .leading) { Text(title).font(.headline); Text(subtitle).font(.caption2).foregroundStyle(.secondary) }
            Spacer()
            if updates > 0 {
                Image(systemName: "arrow.up.circle.fill").foregroundStyle(.orange).help("\(updates) 個版本可以更新")
            }
            if count > 0 { CapsuleBadge(text: "\(count)", monospaced: true, useQuaternary: true) }
        }
    }

    private var detailHeader: some View {
        let (title, sub): (String, String) = switch selection {
        case .database(let e): ("\(e.displayName) 版本管理", "透過本機 Homebrew 一鍵安裝與管理多版本資料庫，亦支援自訂遠端 Manifest。")
        case .runtime(let r): ("\(r.displayName) 版本管理", "透過 Homebrew 一鍵安裝、移除多版本 \(r.displayName)，並可快速切換系統預設版本。")
        }
        return HStack {
            VStack(alignment: .leading, spacing: 2) { Text(title).font(.title3.bold()); Text(sub).font(.caption).foregroundStyle(.secondary) }
            Spacer()
            Toggle("僅顯示 LTS", isOn: $onlyLTS).toggleStyle(.checkbox)
            Button { Task { await store.checkForUpdates() } } label: {
                if store.isCheckingUpdates { ProgressView().controlSize(.small) } else { Label("檢查更新", systemImage: "arrow.down.circle") }
            }
            .disabled(!store.isHomebrewAvailable || store.isCheckingUpdates || store.activeHomebrewFormula != nil)
            .help(lastCheckDescription)
            Button { Task { await store.refreshBinariesAndManifest() } } label: { Label("重新掃描", systemImage: "arrow.clockwise") }
                .disabled(store.isScanningBinaries || store.activeHomebrewFormula != nil)
        }
        .padding()
    }

    private var lastCheckDescription: String {
        guard let date = store.lastUpdateCheck else { return "向 Homebrew 取得最新套件清單並檢查可更新的版本" }
        return "上次檢查：\(date.formatted(date: .abbreviated, time: .shortened))"
    }

    private var homebrewMissingBanner: some View {
        HStack(spacing: 12) {
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
            VStack(alignment: .leading, spacing: 2) {
                Text("尚未偵測到 Homebrew").font(.callout.weight(.semibold))
                Text("安裝 Homebrew 後即可在此直接一鍵安裝所有資料庫與開發環境版本。").font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            Button("複製安裝指令") {
                ExternalAppBridge.copyToClipboard(HomebrewManager.installCommand)
                store.bannerMessage = "已複製 Homebrew 安裝指令，請貼上到終端機執行，完成後點擊「重新掃描」。"
            }
            Button("在終端機安裝") {
                ExternalAppBridge.openInTerminal(command: HomebrewManager.installCommand, preferredTerminalBundleID: store.settings.preferredTerminalBundleID)
            }
            .buttonStyle(.borderedProminent)
        }
        .padding(.horizontal, 14).padding(.vertical, 10).background(Color.orange.opacity(0.1))
    }

    private func databaseDetailList(for engine: DatabaseEngineType) -> some View {
        let installed = store.installedBinaries.filter { $0.engine == engine }
        let specs = HomebrewFormulaCatalog.specs(for: engine).filter { !onlyLTS || $0.lts }
        let entries = (store.remoteManifest?.entries(for: engine) ?? []).filter { !onlyLTS || $0.lts }
        return List {
            Section("本機已偵測 / 已安裝") {
                if installed.isEmpty {
                    Text("尚未安裝任何 \(engine.displayName) 版本。請從下方「Homebrew 一鍵安裝」選擇版本。").foregroundStyle(.secondary).font(.callout)
                } else {
                    ForEach(installed) { binary in installedBinaryRow(binary) }
                }
            }
            formulaSection(specs, isInstalled: store.isHomebrewFormulaInstalled) { await store.installFormula($0, displayName: $0.owner.displayName) }
            Section {
                DisclosureGroup(isExpanded: Binding(get: { showRemoteManifest || hasCustomManifest }, set: { showRemoteManifest = $0 })) {
                    if !hasCustomManifest {
                        Text("遠端獨立下載伺服器尚未設定（目前為範例清單）。建議使用上方「Homebrew 一鍵安裝」，或於「設定」填入你自己的 Manifest 網址。")
                            .font(.caption).foregroundStyle(.secondary).padding(.vertical, 4)
                    }
                    if entries.isEmpty { Text("目前清單中無符合條件的版本。").foregroundStyle(.secondary) }
                    else { ForEach(entries) { remoteEntryRow(engine: engine, entry: $0) } }
                } label: {
                    HStack(spacing: 6) {
                        Text("遠端獨立版本（自訂 Manifest）").font(.callout.weight(.medium))
                        if !hasCustomManifest { CapsuleBadge(text: "範例", useQuaternary: true) }
                    }
                }
            }
        }
    }

    private func runtimeDetailList(for runtime: DevRuntimeType) -> some View {
        let installed = store.installedRuntimes.filter { $0.runtime == runtime }
        let specs = RuntimeFormulaCatalog.specs(for: runtime).filter { !onlyLTS || $0.lts }
        return List {
            Section("本機已安裝版本") {
                if installed.isEmpty {
                    Text("尚未安裝任何 \(runtime.displayName) 版本。請從下方「Homebrew 一鍵安裝」選擇版本。").foregroundStyle(.secondary).font(.callout)
                } else {
                    ForEach(installed) { item in installedRuntimeRow(item) }
                }
            }
            formulaSection(specs, isInstalled: store.isRuntimeFormulaInstalled) { await store.installFormula($0, displayName: $0.owner.displayName) }
            autoSwitchSection(for: runtime)
        }
    }

    @ViewBuilder
    private func autoSwitchSection(for runtime: DevRuntimeType) -> some View {
        Section("依專案自動切換") {
            VStack(alignment: .leading, spacing: 6) {
                switch store.autoSwitchStatus {
                case .active:
                    Label("已啟用：新開的終端機（zsh）進入專案目錄時會自動切換 \(runtime.displayName) 版本", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                case .removedByUser:
                    HStack {
                        Label("已停用：~/.zshrc 中的 KuraTako 設定已被移除", systemImage: "pause.circle").foregroundStyle(.secondary)
                        Spacer()
                        Button("重新加入") { Task { await store.installAutoSwitch(force: true) } }.buttonStyle(.bordered)
                    }
                case .failed(let message):
                    Label(message, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                case .unknown:
                    Label("正在設定…", systemImage: "hourglass").foregroundStyle(.secondary)
                }
                Text(.init("版本來源（由目前目錄往上層尋找）：\(runtime.versionSourcesDescription)")).font(.caption).foregroundStyle(.secondary)
                Text("只影響當下的終端機，不會更動上方的系統預設版本；指定的版本尚未安裝時會提示並使用系統預設版本。").font(.caption).foregroundStyle(.secondary)
            }
            .font(.callout).padding(.vertical, 3)
        }
    }

    @ViewBuilder
    private func formulaSection<Owner: Hashable & Sendable>(_ specs: [FormulaSpec<Owner>], isInstalled: @escaping (FormulaSpec<Owner>) -> Bool, onInstall: @escaping (FormulaSpec<Owner>) async -> Void) -> some View {
        Section("Homebrew 一鍵安裝") {
            if specs.isEmpty {
                Text("目前篩選條件下無符合的 Homebrew 套件。").foregroundStyle(.secondary)
            } else {
                ForEach(specs) { spec in
                    HStack {
                        VStack(alignment: .leading, spacing: 3) {
                            HStack(spacing: 6) {
                                Text(spec.displayTitle(latestStable: store.latestFormulaVersions[spec.formula])).font(.headline.monospacedDigit())
                                if spec.lts { CapsuleBadge(text: "LTS", color: .green, bold: true) }
                                CapsuleBadge(text: spec.formula, monospaced: true, useQuaternary: true)
                            }
                            Text(spec.subtitle).font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        if store.activeHomebrewFormula == spec.formula {
                            HStack(spacing: 6) { ProgressView().controlSize(.small); Text("安裝中…").font(.callout).foregroundStyle(.secondary) }
                        } else if isInstalled(spec) {
                            Label("已安裝", systemImage: "checkmark.circle.fill").font(.callout).foregroundStyle(.green)
                        } else {
                            Button("安裝") { Task { await onInstall(spec) } }
                                .buttonStyle(.borderedProminent).disabled(!store.isHomebrewAvailable || store.activeHomebrewFormula != nil)
                        }
                    }
                    .padding(.vertical, 3)
                }
            }
        }
    }

    private func installedRow<Actions: View>(version: String, subtitle: String, badges: [(String, Color, Bool)], formula: String?, busyText: String?, @ViewBuilder actions: () -> Actions) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(version).font(.headline.monospacedDigit())
                    ForEach(Array(badges.enumerated()), id: \.offset) { _, b in CapsuleBadge(text: b.0, color: b.1, bold: b.2) }
                    if let formula { Text(formula).font(.caption2.monospaced()).foregroundStyle(.secondary) }
                }
                Text(subtitle).font(.caption.monospaced()).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
            }
            Spacer()
            if let busyText { HStack(spacing: 6) { ProgressView().controlSize(.small); Text(busyText).font(.caption).foregroundStyle(.secondary) } }
            else { actions() }
        }
        .padding(.vertical, 3)
    }

    private func installedBinaryRow(_ binary: InstalledBinary) -> some View {
        let refs = store.instanceReferenceCount(for: binary)
        let busy = binary.source == .homebrew && binary.formulaName != nil && store.activeHomebrewFormula == binary.formulaName ? "\(store.activeHomebrewAction ?? "處理")中…" : nil
        let update = store.outdatedInfo(forFormula: binary.formulaName)
        var badges: [(String, Color, Bool)] = [(binary.source.badgeTitle, .blue, false)]
        if let update { badges.append(("可更新 → \(update.displayCurrentVersion)", .orange, true)) }
        return installedRow(version: binary.version, subtitle: binary.serverBinaryPath, badges: badges, formula: binary.formulaName, busyText: busy) {
            if refs > 0 { Text("使用中 (\(refs))").font(.caption).foregroundStyle(.secondary) }
            if update != nil, let decision = store.updateDecision(for: binary) {
                updateButton(decision: decision) {
                    let running = store.runningInstances(using: binary)
                    if running.isEmpty { Task { await store.upgradeHomebrewBinary(binary) } }
                    else { pendingUpgrade = PendingUpgrade(target: .binary(binary), latest: update?.displayCurrentVersion ?? "", running: running.map(\.name)) }
                }
            }
            if binary.source == .managedDownload {
                Button("移除", role: .destructive) { Task { await store.removeManagedBinary(binary) } }.disabled(refs > 0)
            } else if binary.source == .homebrew, binary.formulaName != nil {
                Button("移除", role: .destructive) { Task { await store.uninstallHomebrewBinary(binary) } }
                    .disabled(refs > 0 || store.activeHomebrewFormula != nil || !store.isHomebrewAvailable)
                    .help(refs > 0 ? "仍有實例使用此版本，無法移除" : "透過 Homebrew 移除此套件")
            }
        }
    }

    private func installedRuntimeRow(_ item: InstalledRuntime) -> some View {
        var badges: [(String, Color, Bool)] = [("Homebrew", .blue, false)]
        if item.isDefault { badges.insert(("目前預設", .green, true), at: 0) }
        let update = store.outdatedInfo(forFormula: item.formulaName)
        if let update { badges.append(("可更新 → \(update.displayCurrentVersion)", .orange, true)) }
        let busy = store.activeHomebrewFormula == item.formulaName ? "\(store.activeHomebrewAction ?? "處理")中…" : nil
        return installedRow(version: item.version, subtitle: item.binaryPath, badges: badges, formula: item.formulaName, busyText: busy) {
            HStack(spacing: 8) {
                Button { ExternalAppBridge.copyToClipboard(item.binaryPath); store.bannerMessage = "已複製執行檔路徑：\(item.binaryPath)" } label: { Image(systemName: "doc.on.doc") }
                    .buttonStyle(.borderless).help("複製執行檔路徑")
                if update != nil, let decision = store.updateDecision(for: item) {
                    updateButton(decision: decision) {
                        let latest = update?.displayCurrentVersion ?? ""
                        if UpdatePolicy.runtimeChangesSeries(item.runtime, installed: item.version, latest: latest) {
                            pendingUpgrade = PendingUpgrade(target: .runtime(item), latest: latest, running: [])
                        } else {
                            Task { await store.upgradeRuntime(item) }
                        }
                    }
                }
                if !item.isDefault {
                    Button("設為預設") { Task { await store.setDefaultRuntime(item) } }.buttonStyle(.bordered)
                        .disabled(store.activeHomebrewFormula != nil || !store.isHomebrewAvailable)
                        .help("透過 brew link 將此版本設為系統預設 \(item.runtime.executableName)")
                }
                Button("移除", role: .destructive) { Task { await store.uninstallRuntime(item) } }
                    .disabled(store.activeHomebrewFormula != nil || !store.isHomebrewAvailable).help("透過 Homebrew 移除此套件")
            }
        }
    }

    private func updateButton(decision: UpdateDecision, action: @escaping () -> Void) -> some View {
        Button("更新", action: action)
            .buttonStyle(.borderedProminent).tint(.orange)
            .disabled(!decision.isAllowed || store.activeHomebrewFormula != nil || !store.isHomebrewAvailable)
            .help(decision.explanation ?? "透過 brew upgrade 更新到最新修補版本")
    }

    private func remoteEntryRow(engine: DatabaseEngineType, entry: RemoteBinaryEntry) -> some View {
        let progress = store.downloadProgress["\(engine.rawValue)-\(entry.version)"]
        let isInstalled = store.installedBinaries.contains { $0.engine == engine && $0.version == entry.version && $0.source == .managedDownload }
        return HStack {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(entry.version).font(.headline.monospacedDigit())
                    if entry.lts { CapsuleBadge(text: "LTS", color: .green, bold: true) }
                    if entry.requiresRosetta { CapsuleBadge(text: "Rosetta 2", color: .orange, bold: true) }
                    Text(entry.arch).font(.caption2).foregroundStyle(.secondary)
                }
                Text("大小：\(entry.formattedSize)").font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            if let progress { ProgressView(value: progress).frame(width: 110) }
            else if isInstalled { Label("已下載", systemImage: "checkmark.circle.fill").font(.callout).foregroundStyle(.green) }
            else { Button("下載") { Task { await store.downloadRemoteBinary(engine: engine, entry: entry) } }.buttonStyle(.bordered) }
        }
        .padding(.vertical, 3)
    }
}

private struct PendingUpgrade: Identifiable {
    enum Target { case binary(InstalledBinary), runtime(InstalledRuntime) }
    let target: Target
    let latest: String
    let running: [String]

    var id: String {
        switch target { case .binary(let b): b.id; case .runtime(let r): r.id }
    }

    var title: String {
        switch target {
        case .binary(let b): "更新 \(b.engine.displayName) \(b.version) → \(latest)？"
        case .runtime(let r): "將 \(r.runtime.displayName) 從 \(r.version) 升級到 \(latest)？"
        }
    }

    var confirmTitle: String {
        if case .binary = target { return "停止並更新" }
        return "仍要升級"
    }

    var message: String {
        switch target {
        case .binary:
            return "以下 \(running.count) 個實例正在執行，更新前會先停止，完成後自動重新啟動：\n\(running.joined(separator: "、"))"
        case .runtime(let r):
            return "這是主版本升級，可能與依賴 \(r.version) 的專案不相容。若需要保留舊版，請改從下方「Homebrew 一鍵安裝」安裝指定版本（例如 \(r.runtime.homebrewFormulaPrefix)@\(SemanticVersion(r.version).major)）。"
        }
    }
}

private struct HomebrewProgressBar: View {
    @Environment(InstanceStore.self) private var store
    @Binding var showLogs: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                if let f = store.activeHomebrewFormula {
                    ProgressView().controlSize(.small)
                    Text("Homebrew 正在\(store.activeHomebrewAction ?? "處理") \(f)…").font(.callout.weight(.medium))
                } else {
                    Image(systemName: "terminal").foregroundStyle(.secondary)
                    Text("最近一次 Homebrew 執行紀錄").font(.callout.weight(.medium)).foregroundStyle(.secondary)
                }
                Spacer()
                Button(showLogs ? "隱藏日誌" : "檢視日誌") { showLogs.toggle() }.buttonStyle(.link).font(.caption)
                if store.activeHomebrewFormula == nil {
                    Button { store.clearHomebrewOutput(); showLogs = false } label: { Image(systemName: "xmark").font(.caption) }.buttonStyle(.plain)
                }
            }
            if let latest = store.homebrewOutputLines.last, !showLogs {
                Text(latest).font(.caption.monospaced()).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
            }
            if showLogs {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 2) {
                            ForEach(Array(store.homebrewOutputLines.enumerated()), id: \.offset) { idx, line in
                                Text(line).font(.caption2.monospaced()).foregroundStyle(.secondary).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading).id(idx)
                            }
                        }
                        .padding(8)
                    }
                    .frame(height: 120).background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 6))
                    .onChange(of: store.homebrewOutputLines.count) { _, n in if n > 0 { proxy.scrollTo(n - 1, anchor: .bottom) } }
                }
            }
        }
        .padding(.horizontal, 14).padding(.vertical, 10).background(.bar)
    }
}
