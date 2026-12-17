import AppKit
import SwiftUI

@MainActor
final class AppTerminationDelegate: NSObject, NSApplicationDelegate {
    weak var store: InstanceStore?
    private var isStoppingForQuit = false

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard let store, store.settings.quitBehavior == .stopAll, store.runningCount > 0, !isStoppingForQuit else {
            return .terminateNow
        }
        isStoppingForQuit = true
        Task { @MainActor in
            await store.stopAll()
            sender.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }
}

@main
struct DBDockApp: App {
    @NSApplicationDelegateAdaptor(AppTerminationDelegate.self) private var appDelegate
    @State private var store = InstanceStore()

    var body: some Scene {
        Window("DBDock", id: "main") {
            MainWindowView()
                .environment(store)
                .frame(minWidth: 860, minHeight: 540)
                .onAppear { appDelegate.store = store }
        }
        .defaultSize(width: 980, height: 640)

        Window("版本管理中心", id: "versions") {
            VersionManagerView()
                .environment(store)
                .frame(minWidth: 740, minHeight: 500)
                .onAppear { appDelegate.store = store }
        }
        .defaultSize(width: 820, height: 560)

        MenuBarExtra {
            MenuBarView().environment(store).onAppear { appDelegate.store = store }
        } label: {
            HStack(spacing: 4) {
                Image(systemName: store.runningCount > 0 ? "cylinder.split.1x2.fill" : "cylinder.split.1x2")
                if store.runningCount > 0 { Text("\(store.runningCount)") }
            }
        }
        .menuBarExtraStyle(.window)

        Settings {
            SettingsView().environment(store)
        }
    }
}
