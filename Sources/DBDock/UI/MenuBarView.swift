import AppKit
import SwiftUI

struct MenuBarView: View {
    @Environment(InstanceStore.self) private var store
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Label("DBDock", systemImage: "cylinder.split.1x2.fill")
                    .font(.headline)
                Spacer()
                Text("\(store.runningCount) / \(store.instances.count) 運行中")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)

            Divider()

            HStack(spacing: 8) {
                Button {
                    Task { await store.startAll() }
                } label: {
                    Label("全部啟動", systemImage: "play.fill")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                .disabled(store.instances.isEmpty)

                Button {
                    Task { await store.stopAll() }
                } label: {
                    Label("全部停止", systemImage: "stop.fill")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                .disabled(store.runningCount == 0)
            }
            .padding(10)

            Divider()

            if store.instances.isEmpty {
                Text("尚未建立任何資料庫實例")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 24)
            } else {
                ScrollView {
                    VStack(spacing: 4) {
                        ForEach(store.instances) { instance in
                            menuRow(for: instance)
                        }
                    }
                    .padding(8)
                }
                .frame(maxHeight: 280)
            }

            Divider()

            VStack(spacing: 2) {
                Button {
                    NSApp.activate(ignoringOtherApps: true)
                    openWindow(id: "main")
                } label: {
                    HStack {
                        Label("開啟主視窗", systemImage: "macwindow")
                        Spacer()
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .padding(.horizontal, 12)
                .padding(.vertical, 6)

                Button {
                    NSApp.activate(ignoringOtherApps: true)
                    openWindow(id: "versions")
                } label: {
                    HStack {
                        Label("引擎版本管理", systemImage: "arrow.down.circle")
                        Spacer()
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .padding(.horizontal, 12)
                .padding(.vertical, 6)

                Divider()
                    .padding(.vertical, 4)

                Button {
                    Task {
                        if store.settings.quitBehavior == .stopAll {
                            await store.stopAll()
                        }
                        NSApp.terminate(nil)
                    }
                } label: {
                    HStack {
                        Label("結束 DBDock", systemImage: "power")
                        Spacer()
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
            }
            .padding(.vertical, 6)
        }
        .frame(width: 310)
    }

    private func menuRow(for instance: DatabaseInstance) -> some View {
        let state = store.runtimeState(for: instance.id)
        return HStack(spacing: 8) {
            Circle()
                .fill(state.status == .running ? Color.green : (state.status == .error ? Color.red : Color.gray.opacity(0.4)))
                .frame(width: 8, height: 8)

            VStack(alignment: .leading, spacing: 1) {
                Text(instance.name)
                    .font(.callout.weight(.medium))
                    .lineLimit(1)
                Text("\(instance.engine.displayName) \(instance.version) · :\(String(instance.port))")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }

            Spacer()

            Button {
                ExternalAppBridge.copyToClipboard(store.connectionURL(for: instance))
            } label: {
                Image(systemName: "doc.on.doc")
                    .font(.caption)
            }
            .buttonStyle(.borderless)
            .help("複製連線 URL")

            Toggle("", isOn: Binding(
                get: { state.isActive },
                set: { shouldRun in
                    Task {
                        if shouldRun {
                            await store.startInstance(instance)
                        } else {
                            await store.stopInstance(instance)
                        }
                    }
                }
            ))
            .toggleStyle(.switch)
            .labelsHidden()
            .controlSize(.small)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .background(.quaternary.opacity(0.35), in: RoundedRectangle(cornerRadius: 8))
    }
}
