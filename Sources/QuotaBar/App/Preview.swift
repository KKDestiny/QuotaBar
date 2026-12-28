#if DEBUG
import AppKit
import SwiftUI

/// 开发自用：`QuotaBar --preview <dir>` 把各视图离屏渲染成 PNG，便于不截屏检查 UI。
enum PreviewRunner {
    static func run(to directory: String) {
        let application = NSApplication.shared
        application.setActivationPolicy(.prohibited)
        // 预览二进制不在 .app 包里，手动加载图标，保证「关于」页预览真实
        if let icon = NSImage(contentsOfFile: "Resources/AppIcon.icns") {
            application.applicationIconImage = icon
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
            Task { @MainActor in
                render(to: directory)
                exit(0)
            }
        }
        application.run()
    }

    @MainActor
    private static func render(to directory: String) {
        try? FileManager.default.createDirectory(atPath: directory, withIntermediateDirectories: true)

        let now = Date()
        let minimax = ProviderConfig(
            name: "MiniMax", adapter: .minimax,
            apiKey: "demo-minimax-preview-key-0001", baseURL: "https://api.minimaxi.com/anthropic"
        )
        let deepseek = ProviderConfig(
            name: "DeepSeek", adapter: .deepseek,
            apiKey: "demo-deepseek-preview-key-0002", baseURL: "https://api.deepseek.com"
        )
        let opencode = ProviderConfig(
            name: "OpenCode", adapter: .opencode,
            apiKey: "demo-opencode-preview-key-0003", baseURL: "https://opencode.ai/zen/go/v1"
        )
        let zhipu = ProviderConfig(
            name: "智谱", adapter: .zhipu,
            apiKey: "demo-zhipu-preview-key-0004", baseURL: "https://open.bigmodel.cn/api/paas/v4"
        )
        let config = AppConfig(providers: [minimax, deepseek, opencode, zhipu], displayMode: .used,
                               barWindow: .auto, refreshMinutes: 5)

        var snapshots: [UUID: QuotaSnapshot] = [:]
        snapshots[minimax.id] = QuotaSnapshot(
            providerId: minimax.id, ok: true,
            plan: PlanInfo(name: "Token Plan · Starter"),
            windows: [
                QuotaWindow(label: "5 小时", used: 23, quota: 100, unit: "%",
                            resetAt: now.addingTimeInterval(2 * 3600 + 13 * 60), dynamic: true),
                QuotaWindow(label: "本周", used: 41, quota: 100, unit: "%",
                            resetAt: now.addingTimeInterval(3 * 86400 + 4 * 3600))
            ],
            fetchedAt: now.addingTimeInterval(-95)
        )
        snapshots[deepseek.id] = QuotaSnapshot(
            providerId: deepseek.id, ok: true,
            balance: BalanceInfo(amount: 12.5, currency: "CNY", granted: 2.5, toppedUp: 10.0),
            fetchedAt: now.addingTimeInterval(-42)
        )
        let trendCalendar = OpenCodeTrendData.utcCalendar()
        let trendFormatter = OpenCodeTrendData.dayFormatter()
        let trendStart = trendCalendar.startOfDay(for: now.addingTimeInterval(-16 * 86400))
        let trendEnd = trendCalendar.date(byAdding: .day, value: 31, to: trendStart) ?? now.addingTimeInterval(15 * 86400)
        let rawCosts: [Double] = [4, 7, 11, 13, 10, 12, 15, 14, 13, 15, 17, 16, 14, 16, 5, 10, 12]
        var trendDays: [OpenCodeTrendDay] = []
        for (index, cost) in rawCosts.enumerated() {
            guard let date = trendCalendar.date(byAdding: .day, value: index, to: trendStart) else { continue }
            trendDays.append(OpenCodeTrendDay(day: trendFormatter.string(from: date), costUSD: cost, requests: 900 + index * 130))
        }
        var openCodeTrend = OpenCodeTrendData(
            cycleStart: trendStart, cycleEnd: trendEnd,
            limitUSD: 240, usedUSD: 213.26, days: trendDays
        )
        openCodeTrend.reportedMonthPercent = 88
        snapshots[opencode.id] = QuotaSnapshot(
            providerId: opencode.id, ok: true,
            windows: [
                QuotaWindow(label: "5 小时", used: 15.3, quota: 100, unit: "%",
                            resetAt: now.addingTimeInterval(4 * 3600 + 20 * 60), dynamic: true),
                QuotaWindow(label: "本周", used: 14.03, quota: 100, unit: "%",
                            resetAt: now.addingTimeInterval(2 * 86400 + 7 * 3600)),
                QuotaWindow(label: "本月", used: 88, quota: 100, unit: "%",
                            resetAt: now.addingTimeInterval(9 * 86400 + 2 * 3600))
            ],
            balance: BalanceInfo(amount: 3.42, currency: "USD"),
            trend: openCodeTrend,
            fetchedAt: now.addingTimeInterval(-3 * 60)
        )
        snapshots[zhipu.id] = QuotaSnapshot(
            providerId: zhipu.id, ok: true,
            plan: PlanInfo(name: "GLM Coding Plan · Pro"),
            windows: [
                QuotaWindow(label: "5 小时", used: 96, quota: 100, unit: "%",
                            resetAt: now.addingTimeInterval(35 * 60), dynamic: true),
                QuotaWindow(label: "本周", used: 72, quota: 100, unit: "%",
                            resetAt: now.addingTimeInterval(4 * 86400))
            ],
            fetchedAt: now.addingTimeInterval(-20)
        )

        let center = QuotaCenter(previewConfig: config, previewSnapshots: snapshots)

        saveBar(center: center, displayMode: .used, barWindow: .auto, dark: true, to: directory, name: "statusbar-used-dark")
        saveBar(center: center, displayMode: .used, barWindow: .auto, dark: false, to: directory, name: "statusbar-used-light")
        saveBar(center: center, displayMode: .remaining, barWindow: .auto, dark: true, to: directory, name: "statusbar-remaining-dark")
        saveBar(center: center, displayMode: .used, barWindow: .fiveHour, dark: true, to: directory, name: "statusbar-5h-dark")
        saveBar(center: center, displayMode: .used, barWindow: .weekly, dark: true, to: directory, name: "statusbar-weekly-dark")
        saveBar(center: center, displayMode: .used, barWindow: .monthly, dark: true, to: directory, name: "statusbar-monthly-dark")

        let mergedConfig = AppConfig(providers: [minimax, deepseek, opencode, zhipu],
                                     layoutMode: .merged, defaultProviderID: deepseek.id,
                                     displayMode: .used, barWindow: .auto, refreshMinutes: 5)
        let mergedCenter = QuotaCenter(previewConfig: mergedConfig, previewSnapshots: snapshots)
        saveBar(center: mergedCenter, displayMode: .used, barWindow: .auto,
                layoutMode: .merged, defaultProviderID: deepseek.id,
                dark: true, to: directory, name: "statusbar-merged-dark")
        saveBar(center: mergedCenter, displayMode: .used, barWindow: .auto,
                layoutMode: .merged, defaultProviderID: deepseek.id,
                dark: false, to: directory, name: "statusbar-merged-light")

        saveDetail(center: center, provider: minimax, dark: true, to: directory, name: "detail-minimax-dark")
        saveDetail(center: center, provider: minimax, dark: false, to: directory, name: "detail-minimax-light")
        saveDetail(center: center, provider: deepseek, dark: true, to: directory, name: "detail-deepseek-dark")
        saveDetail(center: center, provider: opencode, dark: true, to: directory, name: "detail-opencode-dark")
        saveDetail(center: center, provider: opencode, dark: false, to: directory, name: "detail-opencode-light")
        saveDetail(center: center, provider: zhipu, dark: true, to: directory, name: "detail-zhipu-dark")

        for (hoverX, suffix) in [(CGFloat(120), "actual"), (CGFloat(220), "forecast")] {
            let view = OpenCodeTrendSection(trend: openCodeTrend, previewHoverX: hoverX)
                .padding(12)
                .frame(width: 316, height: 258, alignment: .topLeading)
                .background(Color(nsColor: .windowBackgroundColor))
            saveView(view, size: CGSize(width: 316, height: 258), dark: true,
                     to: directory, name: "trend-hover-\(suffix)-dark")
        }

        saveMergedPanel(center: center, dark: true, to: directory, name: "merged-panel-dark")
        saveMergedPanel(center: center, dark: false, to: directory, name: "merged-panel-light")

        saveView(SettingsView(center: center), size: CGSize(width: 640, height: 760), dark: true, to: directory, name: "settings-dark")
        saveView(SettingsView(center: center), size: CGSize(width: 640, height: 760), dark: false, to: directory, name: "settings-light")
        saveView(SettingsView(center: mergedCenter), size: CGSize(width: 640, height: 760), dark: true, to: directory, name: "settings-merged-dark")
        saveView(AboutView(version: "1.0.3"), size: AboutView.size, dark: true, to: directory, name: "about-dark")
        saveView(AboutView(version: "1.0.3"), size: AboutView.size, dark: false, to: directory, name: "about-light")
    }

    @MainActor
    private static func saveBar(center: QuotaCenter, displayMode: DisplayMode, barWindow: BarWindowSelection,
                                layoutMode: MenuBarLayout = .separate, defaultProviderID: UUID? = nil,
                                dark: Bool, to directory: String, name: String) {
        let height = NSStatusBar.system.thickness
        let view = MenuBarView(frame: NSRect(x: 0, y: 0, width: 600, height: height))
        let width = view.update(
            providers: center.config.providers,
            snapshots: center.snapshots,
            displayMode: displayMode,
            barWindow: barWindow,
            layoutMode: layoutMode,
            defaultProviderID: defaultProviderID,
            refreshingIDs: [],
            activeProviderID: nil
        )
        view.frame = NSRect(x: 0, y: 0, width: width, height: height)

        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: width, height: height),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        window.isOpaque = true
        window.backgroundColor = NSColor(white: dark ? 0.11 : 0.95, alpha: 1)
        window.hasShadow = false
        window.isReleasedWhenClosed = false
        window.contentView = view
        window.setFrameOrigin(NSPoint(x: -30000, y: -30000))
        window.orderFrontRegardless()
        RunLoop.main.run(until: Date().addingTimeInterval(0.15))
        window.displayIfNeeded()

        let target = view.superview ?? view
        if let rep = target.bitmapImageRepForCachingDisplay(in: target.bounds) {
            target.cacheDisplay(in: target.bounds, to: rep)
            write(rep, to: directory, name: name)
        }
        window.orderOut(nil)
        window.close()
    }

    @MainActor
    private static func saveDetail(center: QuotaCenter, provider: ProviderConfig, dark: Bool, to directory: String, name: String) {
        let host = NSHostingView(rootView: ProviderDetailView(center: center, providerID: provider.id))
        host.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        host.frame = NSRect(x: 0, y: 0, width: 340, height: 10)
        host.layoutSubtreeIfNeeded()
        let size = NSSize(width: 340, height: max(80, ceil(host.fittingSize.height)))
        host.frame = NSRect(origin: .zero, size: size)

        let window = NSWindow(contentRect: NSRect(origin: .zero, size: size),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        window.isOpaque = true
        window.backgroundColor = dark ? NSColor(white: 0.16, alpha: 1) : NSColor(white: 0.92, alpha: 1)
        window.hasShadow = false
        window.isReleasedWhenClosed = false
        window.contentView = host
        window.setFrameOrigin(NSPoint(x: -30000, y: -30000))
        window.orderFrontRegardless()
        RunLoop.main.run(until: Date().addingTimeInterval(0.35))
        window.displayIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.1))

        let target = host.superview ?? host
        if let rep = target.bitmapImageRepForCachingDisplay(in: target.bounds) {
            target.cacheDisplay(in: target.bounds, to: rep)
            write(rep, to: directory, name: name)
        }
        window.orderOut(nil)
        window.close()
    }

    @MainActor
    private static func saveMergedPanel(center: QuotaCenter, dark: Bool, to directory: String, name: String) {
        let host = NSHostingView(rootView: MergedProviderPanelView(center: center))
        host.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        host.frame = NSRect(x: 0, y: 0, width: 360, height: 10)
        host.layoutSubtreeIfNeeded()
        let size = NSSize(width: 360, height: max(80, ceil(host.fittingSize.height)))
        host.frame = NSRect(origin: .zero, size: size)

        let window = NSWindow(contentRect: NSRect(origin: .zero, size: size),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        window.isOpaque = true
        window.backgroundColor = dark ? NSColor(white: 0.16, alpha: 1) : NSColor(white: 0.92, alpha: 1)
        window.hasShadow = false
        window.isReleasedWhenClosed = false
        window.contentView = host
        window.setFrameOrigin(NSPoint(x: -30000, y: -30000))
        window.orderFrontRegardless()
        RunLoop.main.run(until: Date().addingTimeInterval(0.35))
        window.displayIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.1))

        let target = host.superview ?? host
        if let rep = target.bitmapImageRepForCachingDisplay(in: target.bounds) {
            target.cacheDisplay(in: target.bounds, to: rep)
            write(rep, to: directory, name: name)
        }
        window.orderOut(nil)
        window.close()
    }

    @MainActor
    private static func saveView<V: View>(_ view: V, size: CGSize, dark: Bool, to directory: String, name: String) {
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: size),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        window.isOpaque = true
        window.backgroundColor = dark ? NSColor(white: 0.12, alpha: 1) : NSColor(white: 0.96, alpha: 1)
        window.hasShadow = false
        window.isReleasedWhenClosed = false
        let host = NSHostingView(rootView: view.environment(\.colorScheme, dark ? .dark : .light))
        host.frame = NSRect(origin: .zero, size: size)
        window.contentView = host
        window.layoutIfNeeded()
        host.layoutSubtreeIfNeeded()
        window.setFrameOrigin(NSPoint(x: -30000, y: -30000))
        window.orderFrontRegardless()
        RunLoop.main.run(until: Date().addingTimeInterval(0.4))
        window.displayIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.1))

        let target = host.superview ?? host
        if let rep = target.bitmapImageRepForCachingDisplay(in: target.bounds) {
            target.cacheDisplay(in: target.bounds, to: rep)
            write(rep, to: directory, name: name)
        }
        window.orderOut(nil)
        window.close()
    }

    private static func write(_ rep: NSBitmapImageRep, to directory: String, name: String) {
        guard let png = rep.representation(using: .png, properties: [:]) else {
            print("render failed: \(name)")
            return
        }
        let url = URL(fileURLWithPath: directory).appendingPathComponent("\(name).png")
        try? png.write(to: url)
        print("wrote \(url.path)")
    }
}
#endif
