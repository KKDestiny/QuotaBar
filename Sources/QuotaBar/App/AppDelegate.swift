import AppKit
import SwiftUI

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var center: QuotaCenter!
    private var statusController: StatusBarController!
    private var settingsWindow: NSWindow?

    func applicationDidFinishLaunching(_ notification: Notification) {
        center = QuotaCenter()
        statusController = StatusBarController(center: center, onOpenSettings: { [weak self] in
            self?.openSettings()
        })
        center.start()

        // 首次启动（还没有任何供应商）直接打开设置页，方便录入或从 ZCode 导入
        if center.config.providers.isEmpty {
            openSettings()
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        center?.stop()
        statusController?.remove()
    }

    private func openSettings() {
        if settingsWindow == nil {
            let hosting = NSHostingController(rootView: SettingsView(center: center))
            let window = NSWindow(contentViewController: hosting)
            window.title = "QuotaBar 设置"
            window.styleMask = [.titled, .closable, .miniaturizable, .resizable]
            window.setContentSize(NSSize(width: 640, height: 700))
            window.minSize = NSSize(width: 580, height: 480)
            window.isReleasedWhenClosed = false
            window.center()
            settingsWindow = window
        }
        NSApp.activate(ignoringOtherApps: true)
        settingsWindow?.makeKeyAndOrderFront(nil)
    }
}
