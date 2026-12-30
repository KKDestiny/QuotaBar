import AppKit
import Combine
import SwiftUI

final class HoverPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    init() {
        super.init(
            contentRect: NSRect(x: 0, y: 0, width: 340, height: 200),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        level = .popUpMenu
        isFloatingPanel = true
        hidesOnDeactivate = false
        becomesKeyOnlyIfNeeded = true
        isMovableByWindowBackground = false
        isReleasedWhenClosed = false
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        animationBehavior = .none
        acceptsMouseMovedEvents = true
    }
}

@MainActor
final class StatusBarController: NSObject {
    private let center: QuotaCenter
    private let onOpenSettings: () -> Void
    private let statusItem: NSStatusItem
    private let barView = MenuBarView()
    private let panel = HoverPanel()

    private enum PanelTarget: Equatable {
        case provider(UUID)
        case merged
    }

    private var hosting: TrackingHostingView<AnyView>?
    private var panelTarget: PanelTarget?
    private var panelPinned = false
    private var panelMouseInside = false
    private var showTimer: Timer?
    private var hideTimer: Timer?
    private var refitScheduled = false
    private var aboutWindow: NSWindow?
    private var cancellables = Set<AnyCancellable>()
    private var globalClickMonitor: Any?
    private var localClickMonitor: Any?

    init(center: QuotaCenter, onOpenSettings: @escaping () -> Void) {
        self.center = center
        self.onOpenSettings = onOpenSettings
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        super.init()
        configureBar()
        bind()
        refreshBar()
    }

    func remove() {
        hidePanel()
        NSStatusBar.system.removeStatusItem(statusItem)
    }

    private var activeBarProviderID: UUID? {
        switch panelTarget {
        case .provider(let id): return id
        case .merged: return center.resolvedDefaultProviderID
        case .none: return nil
        }
    }

    // MARK: - 菜单栏

    private func configureBar() {
        barView.onHover = { [weak self] id in
            self?.handleHover(id: id)
        }
        barView.onClickProvider = { [weak self] id in
            guard let self else { return }
            if self.center.config.layoutMode == .merged {
                if self.panelTarget == .merged, self.panel.isVisible {
                    self.hidePanel()
                } else {
                    self.showMergedPanel()
                }
                return
            }
            self.center.manualRefresh(id)
            self.showProviderPanel(providerID: id, pinned: true)
        }
        barView.onClickEmpty = { [weak self] in
            guard let self else { return }
            self.hidePanel()
            self.onOpenSettings()
        }
        barView.onRightClick = { [weak self] point, view in
            guard let self else { return }
            self.hidePanel()
            self.showContextMenu(at: point, in: view)
        }
        statusItem.view = barView
        let height = NSStatusBar.system.thickness
        barView.frame = NSRect(x: 0, y: 0, width: 80, height: height)
        statusItem.button?.window?.acceptsMouseMovedEvents = true
    }

    private func bind() {
        center.objectWillChange
            .sink { [weak self] _ in
                Task { @MainActor in self?.centerDidChange() }
            }
            .store(in: &cancellables)
    }

    private func centerDidChange() {
        refreshBar()
        guard let target = panelTarget else { return }
        switch target {
        case .provider(let id):
            guard center.config.layoutMode == .separate,
                  let provider = center.provider(id), provider.showInBar else {
                hidePanel()
                return
            }
            scheduleRefit()
        case .merged:
            guard center.config.layoutMode == .merged, !center.visibleProviders.isEmpty else {
                hidePanel()
                return
            }
            scheduleRefit()
        }
    }

    private func refreshBar() {
        let width = barView.update(
            providers: center.config.providers,
            snapshots: center.snapshots,
            displayMode: center.config.displayMode,
            barWindow: center.config.barWindow,
            layoutMode: center.config.layoutMode,
            defaultProviderID: center.resolvedDefaultProviderID,
            refreshingIDs: center.refreshingIDs,
            activeProviderID: activeBarProviderID
        )
        let height = NSStatusBar.system.thickness
        statusItem.length = width
        barView.frame = NSRect(x: 0, y: 0, width: width, height: height)
        barView.needsDisplay = true
    }

    // MARK: - 悬停控制

    private func handleHover(id: UUID?) {
        hideTimer?.invalidate()
        hideTimer = nil
        showTimer?.invalidate()
        showTimer = nil

        // 点击打开的固定面板不响应悬停切换 / 自动收起
        guard !panelPinned else { return }

        if center.config.layoutMode == .merged {
            // 合并布局：只有点击默认供应商才展开，悬停不自动弹出
            if id == nil { scheduleHide() }
            return
        }
        guard let id else {
            scheduleHide()
            return
        }
        if panelTarget == .provider(id), panel.isVisible { return }

        let delay: TimeInterval = panelTarget == nil ? 0.18 : 0.08
        showTimer = makeTimer(after: delay) { [weak self] in
            guard let self else { return }
            guard self.barView.hoveredID == id, self.center.provider(id) != nil else { return }
            self.showProviderPanel(providerID: id, pinned: false)
        }
    }

    private func scheduleHide(delay: TimeInterval = 0.35) {
        guard !panelPinned else { return }
        hideTimer?.invalidate()
        hideTimer = makeTimer(after: delay) { [weak self] in
            guard let self else { return }
            guard self.panelTarget != nil else { return }
            if let hovered = self.barView.hoveredID, self.center.provider(hovered) != nil { return }
            if self.panelMouseInside { return }
            self.hidePanel()
        }
    }

    private func panelMouseEntered() {
        panelMouseInside = true
        hideTimer?.invalidate()
        hideTimer = nil
    }

    private func panelMouseExited() {
        panelMouseInside = false
        scheduleHide(delay: 0.25)
    }

    private func makeTimer(after delay: TimeInterval, _ action: @escaping @MainActor () -> Void) -> Timer {
        let timer = Timer(timeInterval: delay, repeats: false) { _ in
            Task { @MainActor in action() }
        }
        RunLoop.main.add(timer, forMode: .common)
        return timer
    }

    // MARK: - 详情面板

    private func showProviderPanel(providerID: UUID, pinned: Bool) {
        guard let provider = center.provider(providerID), provider.showInBar else { return }
        setPanelRoot(AnyView(ProviderDetailView(
            center: center,
            providerID: providerID,
            onOpenSettings: openSettingsFromPanel
        )))
        panelTarget = .provider(providerID)
        panelPinned = pinned
        if pinned {
            installOutsideClickMonitor()
        } else {
            removeOutsideClickMonitor()
        }
        panelMouseInside = false
        layoutPanel(anchorProviderID: providerID, initial: true)
        panel.orderFrontRegardless()
        refreshBar()
    }

    private func showMergedPanel() {
        guard center.config.layoutMode == .merged, let anchor = center.resolvedDefaultProviderID else { return }
        setPanelRoot(AnyView(MergedProviderPanelView(
            center: center,
            onOpenSettings: openSettingsFromPanel
        )))
        panelTarget = .merged
        panelPinned = true
        installOutsideClickMonitor()
        panelMouseInside = false
        layoutPanel(anchorProviderID: anchor, initial: true)
        panel.orderFrontRegardless()
        refreshBar()
    }

    // MARK: - 点击面板外部关闭

    private func installOutsideClickMonitor() {
        guard globalClickMonitor == nil, localClickMonitor == nil else { return }
        let mask: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown, .otherMouseDown]
        globalClickMonitor = NSEvent.addGlobalMonitorForEvents(matching: mask) { [weak self] _ in
            Task { @MainActor in self?.handleOutsideClick() }
        }
        localClickMonitor = NSEvent.addLocalMonitorForEvents(matching: mask) { [weak self] event in
            self?.handleLocalClick(event)
            return event
        }
    }

    private func removeOutsideClickMonitor() {
        if let globalClickMonitor {
            NSEvent.removeMonitor(globalClickMonitor)
            self.globalClickMonitor = nil
        }
        if let localClickMonitor {
            NSEvent.removeMonitor(localClickMonitor)
            self.localClickMonitor = nil
        }
    }

    private func handleLocalClick(_ event: NSEvent) {
        guard panelPinned, panel.isVisible else { return }
        // 点击面板自身、菜单栏条目或其宿主窗口时不在这里处理，交给对应控件
        if event.window === panel { return }
        if let barWindow = barView.window, event.window === barWindow { return }
        if let buttonWindow = statusItem.button?.window, event.window === buttonWindow { return }
        if panel.frame.contains(NSEvent.mouseLocation) { return }
        hidePanel()
    }

    private func handleOutsideClick() {
        guard panelPinned, panel.isVisible else { return }
        if panel.frame.contains(NSEvent.mouseLocation) { return }
        hidePanel()
    }

    private func setPanelRoot(_ root: AnyView) {
        if hosting == nil {
            let host = TrackingHostingView(rootView: root)
            host.onMouseEnter = { [weak self] in self?.panelMouseEntered() }
            host.onMouseExit = { [weak self] in self?.panelMouseExited() }
            hosting = host
            panel.contentView = host
        } else {
            hosting?.rootView = root
        }
    }

    private var openSettingsFromPanel: () -> Void {
        { [weak self] in
            guard let self else { return }
            self.hidePanel()
            self.onOpenSettings()
        }
    }

    private func layoutPanel(anchorProviderID: UUID, initial: Bool) {
        guard let hosting, let chipRect = barView.rectForChip(anchorProviderID) else { return }
        let width: CGFloat = panelTarget == .merged ? 360 : 340
        hosting.frame = NSRect(x: 0, y: 0, width: width, height: 10)
        hosting.layoutSubtreeIfNeeded()
        let height = max(96, ceil(hosting.fittingSize.height))
        let size = NSSize(width: width, height: height)
        hosting.frame = NSRect(origin: .zero, size: size)

        guard let window = barView.window else { return }
        let chipInWindow = barView.convert(chipRect, to: nil)
        let chipOnScreen = window.convertToScreen(chipInWindow)
        let screen = window.screen ?? NSScreen.main
        let visible = screen?.visibleFrame ?? chipOnScreen

        var x = chipOnScreen.midX - width / 2
        x = min(max(x, visible.minX + 8), visible.maxX - width - 8)
        let top = chipOnScreen.minY - 6
        var y = top - height
        if y < visible.minY + 8 { y = visible.minY + 8 }

        let origin = NSPoint(x: x.rounded(), y: y.rounded())
        if initial || panel.frame.size != size {
            panel.setFrame(NSRect(origin: origin, size: size), display: true)
        } else {
            panel.setFrameOrigin(origin)
        }
    }

    private func scheduleRefit() {
        guard !refitScheduled else { return }
        refitScheduled = true
        Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 60_000_000)
            guard let self else { return }
            self.refitScheduled = false
            guard let anchor = self.activeBarProviderID, self.panel.isVisible else { return }
            self.layoutPanel(anchorProviderID: anchor, initial: false)
        }
    }

    func hidePanel() {
        showTimer?.invalidate()
        showTimer = nil
        hideTimer?.invalidate()
        hideTimer = nil
        panelMouseInside = false
        panelPinned = false
        removeOutsideClickMonitor()
        guard panel.isVisible || panelTarget != nil else { return }
        panel.orderOut(nil)
        panelTarget = nil
        refreshBar()
    }

    // MARK: - 右键菜单

    private func showContextMenu(at point: NSPoint, in view: NSView) {
        let menu = NSMenu()
        menu.autoenablesItems = false

        let refresh = NSMenuItem(title: "刷新全部", action: #selector(refreshAllAction), keyEquivalent: "r")
        refresh.target = self
        menu.addItem(refresh)
        menu.addItem(.separator())

        let settings = NSMenuItem(title: "设置…", action: #selector(openSettingsAction), keyEquivalent: ",")
        settings.target = self
        menu.addItem(settings)

        let login = NSMenuItem(title: "开机自动启动", action: #selector(toggleLoginAction), keyEquivalent: "")
        login.target = self
        login.state = center.launchAtLogin ? .on : .off
        menu.addItem(login)
        menu.addItem(.separator())

        let about = NSMenuItem(title: "关于 QuotaBar", action: #selector(aboutAction), keyEquivalent: "")
        about.target = self
        menu.addItem(about)
        menu.addItem(.separator())

        let quit = NSMenuItem(title: "退出 QuotaBar", action: #selector(quitAction), keyEquivalent: "q")
        quit.target = self
        menu.addItem(quit)

        menu.popUp(positioning: nil, at: point, in: view)
    }

    /// 打开（或前置）「关于」窗口。
    private func showAboutWindow() {
        if aboutWindow == nil {
            let window = NSWindow(
                contentRect: NSRect(origin: .zero, size: AboutView.size),
                styleMask: [.titled, .closable],
                backing: .buffered,
                defer: false
            )
            window.title = "关于 QuotaBar"
            window.contentViewController = NSHostingController(rootView: AboutView(version: AppInfo.version))
            window.isReleasedWhenClosed = false
            window.center()
            aboutWindow = window
        }
        NSApp.activate(ignoringOtherApps: true)
        aboutWindow?.makeKeyAndOrderFront(nil)
    }

    @objc private func refreshAllAction() {
        center.refreshAll()
    }

    @objc private func openSettingsAction() {
        hidePanel()
        onOpenSettings()
    }

    @objc private func toggleLoginAction() {
        center.setLaunchAtLogin(!center.launchAtLogin)
    }

    @objc private func aboutAction() {
        showAboutWindow()
    }

    @objc private func quitAction() {
        NSApp.terminate(nil)
    }
}
