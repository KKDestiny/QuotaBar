import AppKit
import SwiftUI

struct VisualEffectBackground: NSViewRepresentable {
    var material: NSVisualEffectView.Material = .popover

    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = material
        view.blendingMode = .behindWindow
        view.state = .active
        return view
    }

    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {
        nsView.material = material
    }
}

/// 面板的 HostingView：负责追踪鼠标进入/离开（用于 hover 面板的延迟关闭）并让非激活窗口的首击可用。
final class TrackingHostingView<Content: View>: NSHostingView<Content> {
    var onMouseEnter: (() -> Void)?
    var onMouseExit: (() -> Void)?
    private var hoverTracking: NSTrackingArea?

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let hoverTracking { removeTrackingArea(hoverTracking) }
        let area = NSTrackingArea(
            rect: .zero,
            options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        hoverTracking = area
    }

    override func mouseEntered(with event: NSEvent) {
        super.mouseEntered(with: event)
        onMouseEnter?()
    }

    override func mouseExited(with event: NSEvent) {
        super.mouseExited(with: event)
        onMouseExit?()
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

struct ProviderDetailView: View {
    @ObservedObject var center: QuotaCenter
    let providerID: UUID
    var onOpenSettings: () -> Void = {}

    var body: some View {
        ProviderDetailContent(center: center, providerID: providerID, onOpenSettings: onOpenSettings)
            .frame(width: 340, alignment: .leading)
            .background(VisualEffectBackground(material: .popover))
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(Color(nsColor: .separatorColor).opacity(0.55), lineWidth: 1)
            )
    }
}

/// 单个供应商的详细内容（头部 / 用量 / 底部复制按钮），不含外框与背景，便于嵌套进合并面板
struct ProviderDetailContent: View {
    @ObservedObject var center: QuotaCenter
    let providerID: UUID
    var onOpenSettings: () -> Void = {}

    @State private var copyFeedback: String?
    @State private var feedbackGeneration = 0

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let provider = center.provider(providerID) {
                header(provider: provider)
                divider
                content(provider: provider)
                divider
                footer(provider: provider)
            } else {
                Text("供应商已被删除")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .padding(18)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .onChange(of: providerID) { _ in
            copyFeedback = nil
            feedbackGeneration += 1
        }
    }

    private var divider: some View {
        Rectangle()
            .fill(Color(nsColor: .separatorColor).opacity(0.45))
            .frame(height: 1)
    }

    // MARK: - 头部

    private func header(provider: ProviderConfig) -> some View {
        let snap = center.snapshots[provider.id]
        let refreshing = center.refreshingIDs.contains(provider.id)
        return HStack(alignment: .center, spacing: 8) {
            Circle()
                .fill(statusColor(provider: provider, snapshot: snap))
                .frame(width: 8, height: 8)
            VStack(alignment: .leading, spacing: 2) {
                Text(provider.name)
                    .font(.system(size: 14, weight: .semibold))
                    .lineLimit(1)
                Text(subtitle(provider: provider, snapshot: snap))
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 4)
            if refreshing {
                // 刷新中：显示转圈动画（最少 0.7s，由 QuotaCenter 保证）
                ProgressView()
                    .controlSize(.small)
                    .scaleEffect(0.72)
                    .frame(width: 22, height: 22)
                    .help("正在刷新…")
            } else {
                PanelIconButton(systemName: "arrow.clockwise", help: "刷新该供应商") {
                    center.manualRefresh(provider.id)
                }
            }
            PanelIconButton(systemName: "gearshape", help: "设置") {
                onOpenSettings()
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }

    private func subtitle(provider: ProviderConfig, snapshot: QuotaSnapshot?) -> String {
        if let name = snapshot?.plan?.name, !name.isEmpty { return name }
        if provider.adapter.isPayAsYouGo {
            return "\(provider.adapter.displayName) · 按量计费"
        }
        return provider.adapter.displayName
    }

    private func statusColor(provider: ProviderConfig, snapshot: QuotaSnapshot?) -> Color {
        guard provider.hasKey, let snap = snapshot else { return Color(nsColor: .tertiaryLabelColor) }
        if !snap.ok || snap.stale { return .orange }
        if let worst = snap.worstWindow {
            if worst.usedPercent >= 100 { return .red }
            if worst.usedPercent >= 80 { return .orange }
            return .green
        }
        return .green
    }

    // MARK: - 内容

    @ViewBuilder
    private func content(provider: ProviderConfig) -> some View {
        let snap = center.snapshots[provider.id]
        let refreshing = center.refreshingIDs.contains(provider.id)
        VStack(alignment: .leading, spacing: 10) {
            if !provider.hasKey {
                emptyKeyView
            } else if let snap {
                if snap.ok {
                    snapshotView(provider: provider, snapshot: snap)
                } else {
                    errorView(snapshot: snap, refreshing: refreshing)
                }
            } else if refreshing {
                HStack(spacing: 6) {
                    ProgressView().controlSize(.small).scaleEffect(0.7)
                    Text("正在获取用量…")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                }
            } else {
                VStack(alignment: .leading, spacing: 4) {
                    Text("暂无用量数据")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                    Text("点击右上角刷新，或检查 API Key 与 API URL。")
                        .font(.system(size: 11))
                        .foregroundStyle(.tertiary)
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var emptyKeyView: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("未配置 API Key")
                .font(.system(size: 12, weight: .medium))
            Text("在设置中填写该供应商的 API Key 后即可查询额度。")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Button("打开设置…") { onOpenSettings() }
                .controlSize(.small)
        }
    }

    private func errorView(snapshot: QuotaSnapshot, refreshing: Bool) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 5) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.system(size: 11))
                    .foregroundStyle(.orange)
                Text(snapshot.error ?? "刷新失败")
                    .font(.system(size: 12))
                    .foregroundStyle(.primary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Text(refreshing ? "正在重试…" : "请检查 API Key 与 API URL（国内 / 国际区域）。")
                .font(.system(size: 10.5))
                .foregroundStyle(.secondary)
        }
    }

    @ViewBuilder
    private func snapshotView(provider: ProviderConfig, snapshot snap: QuotaSnapshot) -> some View {
        if let plan = snap.plan {
            let parts = planLines(plan)
            if !parts.isEmpty {
                Text(parts.joined(separator: " · "))
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }

        ForEach(snap.windows) { window in
            WindowRow(window: window, displayMode: center.config.displayMode)
        }

        if let balance = snap.balance {
            balanceView(balance)
        }

        if let cost = snap.cost {
            infoRow(label: "费用", value: QuotaFormat.money(cost.amount, currency: cost.currency))
        }

        if let usage = snap.usage {
            let unit = usage.unit.map { " \($0)" } ?? ""
            infoRow(label: "近 \(usage.days) 天用量", value: "\(QuotaFormat.number(usage.total))\(unit)")
        }

        if !snap.hasAnyData {
            Text("暂无额度数据（未订阅套餐，或接口暂未开放）")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
        }

        if snap.stale {
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.system(size: 9))
                Text("数据 \(QuotaFormat.ago(snap.fetchedAt)) 刷新（刷新失败：\(snap.error ?? "未知错误")）")
                    .font(.system(size: 10.5))
                    .fixedSize(horizontal: false, vertical: true)
            }
            .foregroundStyle(.orange)
        } else {
            Text("\(QuotaFormat.ago(snap.fetchedAt))刷新")
                .font(.system(size: 10.5))
                .foregroundStyle(.tertiary)
        }
    }

    private func planLines(_ plan: PlanInfo) -> [String] {
        var parts: [String] = []
        if let status = plan.status, !status.isEmpty {
            parts.append("状态: \(status == "Running" ? "运行中" : status)")
        }
        if let autoRenew = plan.autoRenew {
            parts.append("自动续费: \(autoRenew ? "开" : "关")")
        }
        if let renewAt = plan.renewAt {
            parts.append("到期: \(QuotaFormat.day(renewAt))")
        }
        if let price = plan.priceLabel, !price.isEmpty {
            parts.append(price)
        }
        return parts
    }

    private func balanceView(_ balance: BalanceInfo) -> some View {
        let topped = balance.toppedUp ?? 0
        let granted = balance.granted ?? 0
        return VStack(alignment: .leading, spacing: 3) {
            HStack(alignment: .firstTextBaseline) {
                Text("余额")
                    .font(.system(size: 12, weight: .medium))
                Spacer(minLength: 8)
                Text(QuotaFormat.balanceText(balance))
                    .font(.system(size: 13, weight: .semibold).monospacedDigit())
            }
            if topped > 0 || granted > 0 {
                HStack(spacing: 10) {
                    if topped > 0 {
                        Text("充值 \(QuotaFormat.money(topped, currency: balance.currency))")
                    }
                    if granted > 0 {
                        Text("赠金 \(QuotaFormat.money(granted, currency: balance.currency))")
                    }
                }
                .font(.system(size: 10.5))
                .foregroundStyle(.secondary)
            }
        }
    }

    private func infoRow(label: String, value: String) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(label)
                .font(.system(size: 12, weight: .medium))
            Spacer(minLength: 8)
            Text(value)
                .font(.system(size: 12, weight: .medium).monospacedDigit())
        }
    }

    // MARK: - 底部复制按钮

    private func footer(provider: ProviderConfig) -> some View {
        HStack(spacing: 8) {
            PanelTextButton(
                title: copyFeedback == "key" ? "已复制 API Key" : "复制 API Key",
                systemName: copyFeedback == "key" ? "checkmark" : "doc.on.doc",
                disabled: !provider.hasKey
            ) {
                if center.copyAPIKey(provider.id) { flash("key") }
            }
            PanelTextButton(
                title: copyFeedback == "url" ? "已复制 URL" : "复制 URL",
                systemName: copyFeedback == "url" ? "checkmark" : "link",
                disabled: false
            ) {
                if center.copyBaseURL(provider.id) { flash("url") }
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }

    private func flash(_ which: String) {
        copyFeedback = which
        feedbackGeneration += 1
        let generation = feedbackGeneration
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
            if feedbackGeneration == generation {
                copyFeedback = nil
            }
        }
    }
}

/// 合并布局面板：点击菜单栏的默认供应商后展开，纵向展示所有已勾选供应商的完整用量信息
struct MergedProviderPanelView: View {
    @ObservedObject var center: QuotaCenter
    var onOpenSettings: () -> Void = {}

    var body: some View {
        let visible = center.config.providers.filter { $0.showInBar }
        let anyRefreshing = visible.contains { center.refreshingIDs.contains($0.id) }
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Text("全部供应商")
                    .font(.system(size: 12, weight: .semibold))
                Text("\(visible.count) 个")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.tertiary)
                Spacer(minLength: 4)
                if anyRefreshing {
                    ProgressView()
                        .controlSize(.small)
                        .scaleEffect(0.72)
                        .frame(width: 22, height: 22)
                        .help("正在刷新…")
                } else {
                    PanelIconButton(systemName: "arrow.clockwise", help: "刷新全部") {
                        center.refreshAll()
                    }
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 9)

            Rectangle()
                .fill(Color(nsColor: .separatorColor).opacity(0.45))
                .frame(height: 1)

            if visible.isEmpty {
                Text("没有在设置中勾选供应商")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .padding(18)
            } else {
                ScrollView {
                    VStack(spacing: 0) {
                        ForEach(Array(visible.enumerated()), id: \.element.id) { index, provider in
                            if index > 0 {
                                Rectangle()
                                    .fill(Color(nsColor: .separatorColor).opacity(0.45))
                                    .frame(height: 1)
                                    .padding(.horizontal, 14)
                            }
                            ProviderDetailContent(
                                center: center,
                                providerID: provider.id,
                                onOpenSettings: onOpenSettings
                            )
                        }
                    }
                }
                .frame(height: contentHeight(count: visible.count))
            }
        }
        .frame(width: 360, alignment: .leading)
        .background(VisualEffectBackground(material: .popover))
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(Color(nsColor: .separatorColor).opacity(0.55), lineWidth: 1)
        )
    }

    /// 按供应商数量估算高度并封顶；内容超出时在面板内滚动
    private func contentHeight(count: Int) -> CGFloat {
        min(max(CGFloat(count) * 236, 150), 580)
    }
}

private struct WindowRow: View {
    let window: QuotaWindow
    let displayMode: DisplayMode

    var body: some View {
        let used = window.usedPercent
        let remaining = window.remainingPercent
        let fraction = displayMode == .used ? used / 100 : remaining / 100
        let color: Color = used >= 100 ? .red : used >= 80 ? .orange : .green

        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(window.label)
                    .font(.system(size: 12, weight: .medium))
                Spacer(minLength: 4)
                Text(detailText(used: used, remaining: remaining))
                    .font(.system(size: 11, weight: .medium).monospacedDigit())
                    .foregroundStyle(used >= 80 ? color : Color.secondary)
            }

            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.primary.opacity(0.10))
                    Capsule()
                        .fill(color)
                        .frame(width: max(3, geo.size.width * min(1, max(0, fraction))))
                }
            }
            .frame(height: 5)

            if let resetAt = window.resetAt {
                TimelineView(.periodic(from: Date(), by: 1)) { context in
                    let left = resetAt.timeIntervalSince(context.date)
                    HStack(spacing: 4) {
                        Image(systemName: "arrow.clockwise")
                            .font(.system(size: 9, weight: .medium))
                        if left > 0, let duration = QuotaFormat.duration(left) {
                            Text("\(duration) 后重置")
                        } else {
                            Text("即将重置")
                        }
                        Spacer(minLength: 4)
                        Text(QuotaFormat.dateTime(resetAt))
                    }
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                }
            }
        }
    }

    private func detailText(used: Double, remaining: Double) -> String {
        if window.unit == "%" || window.unit == nil {
            return "已用 \(Int(used.rounded()))% · 剩余 \(Int(remaining.rounded()))%"
        }
        let unit = window.unit.map { " \($0)" } ?? ""
        return "已用 \(QuotaFormat.number(window.used)) / \(QuotaFormat.number(window.quota))\(unit)"
    }
}

private struct PanelIconButton: View {
    let systemName: String
    let help: String
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: 11, weight: .medium))
                .frame(width: 22, height: 22)
                .background(
                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                        .fill(Color.primary.opacity(hovering ? 0.12 : 0))
                )
                .contentShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
        }
        .buttonStyle(.plain)
        .foregroundStyle(.secondary)
        .onHover { hovering = $0 }
        .help(help)
    }
}

private struct PanelTextButton: View {
    let title: String
    let systemName: String
    let disabled: Bool
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Image(systemName: systemName)
                    .font(.system(size: 11, weight: .medium))
                Text(title)
                    .font(.system(size: 12, weight: .medium))
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 6)
            .padding(.horizontal, 6)
            .background(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(Color.primary.opacity(hovering && !disabled ? 0.13 : 0.07))
            )
            .contentShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
        }
        .buttonStyle(.plain)
        .disabled(disabled)
        .opacity(disabled ? 0.45 : 1)
        .onHover { hovering = $0 }
    }
}
