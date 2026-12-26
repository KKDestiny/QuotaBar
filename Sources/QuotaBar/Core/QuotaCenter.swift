import AppKit
import Combine
import Foundation
import ServiceManagement

enum AppInfo {
    static var version: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "dev"
    }
}

@MainActor
final class QuotaCenter: ObservableObject {
    @Published private(set) var config: AppConfig
    @Published private(set) var snapshots: [UUID: QuotaSnapshot]
    @Published private(set) var refreshingIDs: Set<UUID> = []
    @Published private(set) var launchAtLogin: Bool
    @Published var launchAtLoginError: String?

    private let configStore = ConfigStore()
    private let cacheStore = CacheStore()
    private var backoff: [UUID: (fails: Int, until: Date)] = [:]
    private var lastManualRefresh: [UUID: Date] = [:]
    private var lastManualAll = Date.distantPast
    private var timer: Timer?
    private var wakeObserver: NSObjectProtocol?
    private var started = false

    init() {
        let loadedConfig = configStore.load()
        config = loadedConfig
        let ids = Set(loadedConfig.providers.map(\.id))
        snapshots = cacheStore.load().filter { ids.contains($0.key) }
        launchAtLogin = Self.isLaunchAtLoginEnabled()
    }

    #if DEBUG
    /// 仅预览模式使用：注入假数据，不读写真实配置
    init(previewConfig: AppConfig, previewSnapshots: [UUID: QuotaSnapshot]) {
        config = previewConfig
        snapshots = previewSnapshots
        launchAtLogin = false
    }
    #endif

    // MARK: - 生命周期

    func start() {
        guard !started else { return }
        started = true

        let t = Timer(timeInterval: 60, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.refreshDue() }
        }
        RunLoop.main.add(t, forMode: .common)
        timer = t

        wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.refreshDue() }
        }

        refreshDue()
    }

    func stop() {
        timer?.invalidate()
        timer = nil
        if let wakeObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(wakeObserver)
            self.wakeObserver = nil
        }
    }

    var visibleProviders: [ProviderConfig] {
        config.providers.filter { $0.showInBar }
    }

    /// 合并布局下菜单栏显示的默认供应商：优先配置项，其次第一个已勾选供应商
    var resolvedDefaultProviderID: UUID? {
        let visible = visibleProviders
        if let id = config.defaultProviderID, visible.contains(where: { $0.id == id }) {
            return id
        }
        return visible.first?.id
    }

    func provider(_ id: UUID) -> ProviderConfig? {
        config.providers.first { $0.id == id }
    }

    // MARK: - 刷新调度

    private func refreshDue() {
        let now = Date()
        let interval = TimeInterval(max(1, config.refreshMinutes) * 60)
        for provider in visibleProviders where provider.hasKey {
            if let snap = snapshots[provider.id], now.timeIntervalSince(snap.fetchedAt) < interval {
                continue
            }
            Task { await refresh(provider.id, force: false) }
        }
    }

    /// 拉取一家并写入快照；force=false 时尊重失败退避与选中状态
    func refresh(_ id: UUID, force: Bool) async {
        guard let provider = provider(id) else { return }
        guard provider.showInBar || force else { return }
        guard provider.hasKey else { return }
        guard !refreshingIDs.contains(id) else { return }
        if !force, let b = backoff[id], b.until > Date() { return }

        refreshingIDs.insert(id)
        defer { refreshingIDs.remove(id) }

        let startedAt = Date()
        let result = await QuotaService.fetch(provider: provider)
        // 手动刷新的请求可能很快返回；至少保留 0.7s 的加载动画，让用户能看到刷新反馈
        if force {
            let elapsed = Date().timeIntervalSince(startedAt)
            if elapsed < 0.7 {
                try? await Task.sleep(nanoseconds: UInt64((0.7 - elapsed) * 1_000_000_000))
            }
        }

        // 网络请求期间供应商可能被删除
        guard self.provider(id) != nil else { return }
        apply(result, providerID: id)
    }

    private func apply(_ result: AdapterResult, providerID: UUID) {
        let now = Date()
        if result.ok {
            backoff.removeValue(forKey: providerID)
            snapshots[providerID] = QuotaSnapshot(
                providerId: providerID,
                ok: true,
                plan: result.plan,
                windows: result.windows,
                balance: result.balance,
                cost: result.cost,
                usage: result.usage,
                fetchedAt: now,
                stale: false,
                error: nil
            )
        } else {
            let fails = (backoff[providerID]?.fails ?? 0) + 1
            let steps: [TimeInterval] = [0, 600, 1800, 3600]
            let step = steps[min(fails, steps.count - 1)]
            backoff[providerID] = (fails, now.addingTimeInterval(step))

            if let prev = snapshots[providerID], prev.ok {
                // 失败保留上次成功快照并标 stale；绝不清空旧值
                var snap = prev
                snap.stale = true
                snap.error = result.error ?? "刷新失败"
                snapshots[providerID] = snap
            } else {
                snapshots[providerID] = QuotaSnapshot(
                    providerId: providerID,
                    ok: false,
                    fetchedAt: now,
                    error: result.error ?? "刷新失败"
                )
            }
        }
        cacheStore.save(snapshots)
    }

    /// 手动刷新单个供应商（10 秒防抖，绕过失败退避）
    func manualRefresh(_ id: UUID) {
        let now = Date()
        if now.timeIntervalSince(lastManualRefresh[id] ?? .distantPast) < 10 { return }
        lastManualRefresh[id] = now
        Task { await refresh(id, force: true) }
    }

    /// 手动刷新全部已显示供应商（10 秒防抖）
    func refreshAll() {
        let now = Date()
        guard now.timeIntervalSince(lastManualAll) >= 10 else { return }
        lastManualAll = now
        for provider in visibleProviders where provider.hasKey {
            Task { await refresh(provider.id, force: true) }
        }
    }

    // MARK: - 配置变更

    private func persistConfig() {
        configStore.save(config)
    }

    func addProvider(_ provider: ProviderConfig) {
        config.providers.append(provider)
        persistConfig()
        if provider.showInBar {
            Task { await refresh(provider.id, force: true) }
        }
    }

    func updateProvider(_ provider: ProviderConfig) {
        guard let idx = config.providers.firstIndex(where: { $0.id == provider.id }) else { return }
        config.providers[idx] = provider
        persistConfig()
        if provider.showInBar {
            Task { await refresh(provider.id, force: true) }
        }
    }

    func deleteProvider(_ id: UUID) {
        config.providers.removeAll { $0.id == id }
        if config.defaultProviderID == id {
            config.defaultProviderID = config.providers.first(where: { $0.showInBar })?.id
        }
        snapshots.removeValue(forKey: id)
        backoff.removeValue(forKey: id)
        lastManualRefresh.removeValue(forKey: id)
        persistConfig()
        cacheStore.save(snapshots)
    }

    func setShowInBar(_ id: UUID, _ on: Bool) {
        guard let idx = config.providers.firstIndex(where: { $0.id == id }) else { return }
        guard config.providers[idx].showInBar != on else { return }
        config.providers[idx].showInBar = on
        if !on, config.defaultProviderID == id {
            config.defaultProviderID = config.providers.first(where: { $0.showInBar })?.id
        } else if on, config.defaultProviderID == nil {
            config.defaultProviderID = id
        }
        persistConfig()
        if on {
            Task { await refresh(id, force: true) }
        }
    }

    /// 拖拽排序：把 id 移到 targetID 的前面 / 后面（菜单栏、合并面板与设置页列表同步生效）
    func moveProvider(_ id: UUID, to targetID: UUID, after: Bool) {
        guard id != targetID,
              let from = config.providers.firstIndex(where: { $0.id == id }),
              let targetIndex = config.providers.firstIndex(where: { $0.id == targetID }) else { return }
        var providers = config.providers
        let item = providers.remove(at: from)
        var insertIndex = from < targetIndex ? targetIndex - 1 : targetIndex
        if after { insertIndex += 1 }
        insertIndex = max(0, min(providers.count, insertIndex))
        guard insertIndex != from else { return }
        providers.insert(item, at: insertIndex)
        guard providers.map(\.id) != config.providers.map(\.id) else { return }
        config.providers = providers
        persistConfig()
    }

    func setLayoutMode(_ mode: MenuBarLayout) {
        guard config.layoutMode != mode else { return }
        config.layoutMode = mode
        if mode == .merged {
            config.defaultProviderID = resolvedDefaultProviderID
        }
        persistConfig()
    }

    func setDefaultProvider(_ id: UUID?) {
        guard let id, visibleProviders.contains(where: { $0.id == id }) else { return }
        guard config.defaultProviderID != id else { return }
        config.defaultProviderID = id
        persistConfig()
    }

    func setDisplayMode(_ mode: DisplayMode) {
        guard config.displayMode != mode else { return }
        config.displayMode = mode
        persistConfig()
    }

    func setBarWindow(_ selection: BarWindowSelection) {
        guard config.barWindow != selection else { return }
        config.barWindow = selection
        persistConfig()
    }

    func setRefreshMinutes(_ minutes: Int) {
        guard AppConfig.refreshOptions.contains(minutes), config.refreshMinutes != minutes else { return }
        config.refreshMinutes = minutes
        persistConfig()
        refreshDue()
    }

    /// 复制完整 API Key 到剪贴板；只在用户点击按钮时调用
    @discardableResult
    func copyAPIKey(_ id: UUID) -> Bool {
        guard let provider = provider(id) else { return false }
        let key = provider.apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else { return false }
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(key, forType: .string)
        return true
    }

    /// 复制 API URL（接入地址）到剪贴板
    @discardableResult
    func copyBaseURL(_ id: UUID) -> Bool {
        guard let provider = provider(id) else { return false }
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(provider.resolvedBaseURL, forType: .string)
        return true
    }

    // MARK: - 从其它客户端导入

    /// 从指定客户端配置导入供应商；同一供应商（adapter + API Key）不会重复添加。
    @discardableResult
    func importProviders(from source: ImportSource) -> ImportOutcome {
        let candidates = ClientImporter.providers(for: source)
        var existing = Set(config.providers.map { "\($0.adapter.rawValue)|\($0.apiKey)" })
        var added = 0
        for var provider in candidates {
            let signature = "\(provider.adapter.rawValue)|\(provider.apiKey)"
            if existing.contains(signature) { continue }
            existing.insert(signature)
            // 同类型默认只勾选第一个，避免一次导入多个账号后菜单栏过宽
            provider.showInBar = !config.providers.contains { $0.showInBar && $0.adapter == provider.adapter }
            config.providers.append(provider)
            added += 1
            if provider.showInBar {
                Task { await refresh(provider.id, force: true) }
            }
        }
        if added > 0 { persistConfig() }
        return ImportOutcome(added: added, candidates: candidates.count)
    }

    // MARK: - 开机自启

    func setLaunchAtLogin(_ enabled: Bool) {
        guard launchAtLogin != enabled else { return }
        launchAtLoginError = nil
        do {
            if enabled {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
            launchAtLogin = enabled
        } catch {
            launchAtLoginError = error.localizedDescription
            launchAtLogin = Self.isLaunchAtLoginEnabled()
            objectWillChange.send()
        }
    }

    private static func isLaunchAtLoginEnabled() -> Bool {
        guard Bundle.main.bundleURL.pathExtension == "app" else { return false }
        return SMAppService.mainApp.status == .enabled
    }
}
