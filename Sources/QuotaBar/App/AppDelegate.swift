import AppKit
import SwiftUI

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var center: QuotaCenter!
    private var statusController: StatusBarController!
    private var settingsWindow: NSWindow?

    func applicationDidFinishLaunching(_ notification: Notification) {
        installMainMenu()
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

    /// LSUIElement 状态栏应用默认没有主菜单；没有 Edit 菜单时输入框收不到 Cmd+X/C/V/A/Z。
    /// 这里安装 App / 编辑 / 窗口菜单，使设置页与弹层里的 TextField / SecureField 支持剪切、复制、粘贴、全选与撤销。
    private func installMainMenu() {
        let mainMenu = NSMenu()

        let appMenuItem = NSMenuItem()
        mainMenu.addItem(appMenuItem)
        let appMenu = NSMenu(title: "QuotaBar")
        let settings = NSMenuItem(title: "设置…", action: #selector(openSettingsMenuAction), keyEquivalent: ",")
        settings.target = self
        appMenu.addItem(settings)
        appMenu.addItem(.separator())
        let quit = NSMenuItem(title: "退出 QuotaBar", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appMenu.addItem(quit)
        appMenuItem.submenu = appMenu

        let editItem = NSMenuItem()
        mainMenu.addItem(editItem)
        let editMenu = NSMenu(title: "编辑")
        func addItem(_ title: String, _ action: Selector, _ key: String,
                     modifiers: NSEvent.ModifierFlags = [.command]) {
            let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
            item.keyEquivalentModifierMask = modifiers
            editMenu.addItem(item)
        }
        addItem("撤销", Selector(("undo:")), "z")
        addItem("重做", Selector(("redo:")), "z", modifiers: [.command, .shift])
        editMenu.addItem(.separator())
        addItem("剪切", #selector(NSText.cut(_:)), "x")
        addItem("复制", #selector(NSText.copy(_:)), "c")
        addItem("粘贴", #selector(NSText.paste(_:)), "v")
        addItem("全选", #selector(NSText.selectAll(_:)), "a")
        editItem.submenu = editMenu

        let windowItem = NSMenuItem()
        mainMenu.addItem(windowItem)
        let windowMenu = NSMenu(title: "窗口")
        windowMenu.addItem(NSMenuItem(title: "关闭", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w"))
        windowMenu.addItem(.separator())
        windowMenu.addItem(NSMenuItem(title: "最小化", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m"))
        windowMenu.addItem(NSMenuItem(title: "缩放", action: #selector(NSWindow.performZoom(_:)), keyEquivalent: ""))
        windowItem.submenu = windowMenu
        NSApp.windowsMenu = windowMenu

        NSApp.mainMenu = mainMenu
    }

    @objc private func openSettingsMenuAction() {
        openSettings()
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
