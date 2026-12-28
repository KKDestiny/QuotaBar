import AppKit
import SwiftUI

/// 统一的面板分隔线：比系统分割线更轻，并按内容边距缩进
private struct PanelDivider: View {
    var inset: CGFloat = 16

    var body: some View {
        Rectangle()
            .fill(Color(nsColor: .separatorColor).opacity(0.32))
            .frame(height: 1)
            .padding(.horizontal, inset)
    }
}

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
                content(provider: provider)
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

    // MARK: - 头部

    private func header(provider: ProviderConfig) -> some View {
        let snap = center.snapshots[provider.id]
        let refreshing = center.refreshingIDs.contains(provider.id)
        return HStack(alignment: .center, spacing: 8) {
            VStack(alignment: .leading, spacing: 1.5) {
                Text(provider.name)
                    .font(.system(size: 14, weight: .semibold))
                    .lineLimit(1)
                Text(subtitle(provider: provider, snapshot: snap))
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 4)
            VStack(alignment: .trailing, spacing: 2) {
                HStack(spacing: 4) {
                    Circle()
                        .fill(statusColor(provider: provider, snapshot: snap))
                        .frame(width: 7, height: 7)
                        .padding(.trailing, 2)
                        .help(statusDescription(provider: provider, snapshot: snap))
                    if refreshing {
                        // 刷新中：显示转圈动画（最少 0.7s，由 QuotaCenter 保证）
                        ProgressView()
                            .controlSize(.small)
                            .scaleEffect(0.72)
                            .frame(width: 24, height: 24)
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
                if let snap {
                    TimelineView(.periodic(from: Date(), by: 30)) { context in
                        HStack(spacing: 3) {
                            if snap.stale {
                                Image(systemName: "exclamationmark.triangle.fill")
                                    .font(.system(size: 8))
                            }
                            Text("\(QuotaFormat.ago(snap.fetchedAt, now: context.date))刷新")
                        }
                        .font(.system(size: 9))
                        .foregroundStyle(snap.stale ? Color.orange : Color.secondary.opacity(0.85))
                        .lineLimit(1)
                        .help("上次刷新：\(QuotaFormat.dateTime(snap.fetchedAt))")
                    }
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 11)
        .padding(.bottom, 5)
    }

    private func subtitle(provider: ProviderConfig, snapshot: QuotaSnapshot?) -> String {
        if let name = snapshot?.plan?.name, !name.isEmpty { return name }
        if provider.adapter.isPayAsYouGo {
            return "\(provider.adapter.displayName) · 按量计费"
        }
        return provider.adapter.displayName
    }

    private func statusDescription(provider: ProviderConfig, snapshot: QuotaSnapshot?) -> String {
        guard provider.hasKey, let snap = snapshot else { return "等待数据" }
        if !snap.ok || snap.stale { return "数据未更新" }
        if let worst = snap.worstWindow {
            if worst.usedPercent >= 100 { return "额度已用尽" }
            if worst.usedPercent >= 80 { return "用量偏高" }
        }
        return "状态正常"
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
        .padding(.horizontal, 16)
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
        VStack(alignment: .leading, spacing: 10) {
            if let plan = snap.plan {
                let parts = planLines(plan)
                if !parts.isEmpty {
                    Text(parts.joined(separator: " · "))
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            if let trend = snap.trend {
                OpenCodeTrendSection(trend: trend)
                PanelDivider(inset: 0)
            }

            if !snap.windows.isEmpty {
                VStack(alignment: .leading, spacing: 14) {
                    ForEach(snap.windows) { window in
                        WindowRow(window: window, displayMode: center.config.displayMode)
                    }
                }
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
                    Text("上次刷新失败：\(snap.error ?? "未知错误")")
                        .font(.system(size: 10))
                        .fixedSize(horizontal: false, vertical: true)
                }
                .foregroundStyle(.orange)
            }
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
        return HStack(alignment: .center, spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text("余额")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.secondary)
                if topped > 0 || granted > 0 {
                    HStack(spacing: 8) {
                        if topped > 0 {
                            Text("充值 \(QuotaFormat.money(topped, currency: balance.currency))")
                        }
                        if granted > 0 {
                            Text("赠金 \(QuotaFormat.money(granted, currency: balance.currency))")
                        }
                    }
                    .font(.system(size: 10))
                    .foregroundStyle(.tertiary)
                }
            }
            Spacer(minLength: 8)
            Text(QuotaFormat.balanceText(balance))
                .font(.system(size: 15, weight: .semibold).monospacedDigit())
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(Color.primary.opacity(0.045))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.06), lineWidth: 0.7)
        )
    }

    private func infoRow(label: String, value: String) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(label)
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(.secondary)
            Spacer(minLength: 8)
            Text(value)
                .font(.system(size: 11.5, weight: .medium).monospacedDigit())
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
        .padding(.horizontal, 16)
        .padding(.top, 4)
        .padding(.bottom, 12)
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
                    .font(.system(size: 12.5, weight: .semibold))
                Text("\(visible.count) 个")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(
                        Capsule().fill(Color.primary.opacity(0.07))
                    )
                Spacer(minLength: 4)
                if anyRefreshing {
                    ProgressView()
                        .controlSize(.small)
                        .scaleEffect(0.72)
                        .frame(width: 24, height: 24)
                        .help("正在刷新…")
                } else {
                    PanelIconButton(systemName: "arrow.clockwise", help: "刷新全部") {
                        center.refreshAll()
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)

            PanelDivider(inset: 16)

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
                                PanelDivider(inset: 16)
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

private enum TrendPalette {
    static let actual = Color.green
    static let forecast = Color(nsColor: NSColor(name: nil) { appearance in
        let isDark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        return isDark
            ? NSColor(calibratedRed: 0.95, green: 0.68, blue: 0.16, alpha: 1)
            : NSColor(calibratedRed: 0.78, green: 0.48, blue: 0.02, alpha: 1)
    })
    static let limit = Color.primary.opacity(0.55)
    static let grid = Color.primary.opacity(0.07)
}

/// OpenCode 月度趋势：额度使用标题、实际累计、预测线/区间、预计触顶时间与悬停明细
struct OpenCodeTrendSection: View {
    let trend: OpenCodeTrendData
    private let analysis: OpenCodeTrendAnalysis
    private let previewHoverX: CGFloat?

    init(trend: OpenCodeTrendData, previewHoverX: CGFloat? = nil) {
        self.trend = trend
        self.analysis = trend.analysis()
        self.previewHoverX = previewHoverX
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            headline
            Text("Go 用量 · \(Self.fullDate(trend.cycleEnd))续费")
                .font(.system(size: 9.5))
                .foregroundStyle(.secondary)
                .padding(.top, 3)
            forecastSentence
                .padding(.top, 5)
            OpenCodeTrendChart(trend: trend, analysis: analysis, initialHoverX: previewHoverX)
                .frame(height: 152)
                .padding(.top, 8)
            HStack(spacing: 5) {
                Text("日均 \(String(format: "%.1f", analysis.avgDailyPercent))%")
                    .font(.system(size: 9.5, weight: .medium).monospacedDigit())
                    .foregroundStyle(.secondary)
                Text("· 样本 \(analysis.sampleDays) 天")
                    .font(.system(size: 9))
                    .foregroundStyle(.tertiary)
                Spacer(minLength: 4)
                legend
            }
            .lineLimit(1)
            .minimumScaleFactor(0.8)
            .padding(.top, 6)
        }
    }

    private var headline: some View {
        Text("月度额度已用 \(Int((trend.reportedMonthPercent ?? analysis.currentPercent).rounded(.down)))%")
            .font(.system(size: 13, weight: .semibold))
            .foregroundStyle(.primary)
    }

    @ViewBuilder
    private var forecastSentence: some View {
        if analysis.currentPercent >= 100 {
            Text("本月额度已触顶")
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(TrendPalette.forecast)
        } else if let hitDate = analysis.hitDate {
            (Text("按当前速度，将于 ")
                + Text(Self.fullDate(hitDate)).foregroundColor(TrendPalette.forecast).fontWeight(.semibold)
                + Text("达到上限"))
                .font(.system(size: 10.5, weight: .medium))
                .foregroundStyle(.primary)
                .fixedSize(horizontal: false, vertical: true)
        } else {
            (Text("按当前速度，月末预计 ")
                + Text("\(Int(analysis.projectedEndPercent.rounded()))%")
                    .foregroundColor(TrendPalette.forecast)
                    .fontWeight(.semibold))
                .font(.system(size: 10.5, weight: .medium))
                .foregroundStyle(.primary)
        }
    }

    private var legend: some View {
        HStack(spacing: 7) {
            legendItem(color: TrendPalette.actual, title: "用量")
            legendItem(color: TrendPalette.forecast, title: "预测")
            legendItem(color: TrendPalette.limit, title: "月度上限", isDashed: true)
        }
    }

    private func legendItem(color: Color, title: String, isDashed: Bool = false) -> some View {
        HStack(spacing: 3) {
            Canvas { context, size in
                var path = Path()
                path.move(to: CGPoint(x: 0, y: size.height / 2))
                path.addLine(to: CGPoint(x: size.width, y: size.height / 2))
                context.stroke(
                    path,
                    with: .color(color),
                    style: StrokeStyle(lineWidth: 1.5, dash: isDashed ? [3, 2] : [])
                )
            }
            .frame(width: 9, height: 4)
            Text(title)
                .font(.system(size: 9))
                .foregroundStyle(.secondary)
        }
    }

    private static func utcFormatter(_ format: String) -> DateFormatter {
        let f = DateFormatter()
        f.locale = Locale(identifier: "zh_CN")
        f.timeZone = TimeZone(identifier: "UTC")
        f.dateFormat = format
        return f
    }

    fileprivate static let monthDayFormatter = utcFormatter("M月d日")
    fileprivate static let fullDateFormatter = utcFormatter("yyyy年M月d日")
    fileprivate static let weekdayFormatter = utcFormatter("M月d日EEE")
    fileprivate static let xAxisFormatter = utcFormatter("M月d日")

    fileprivate static func monthDay(_ date: Date) -> String {
        monthDayFormatter.string(from: date)
    }

    fileprivate static func fullDate(_ date: Date) -> String {
        fullDateFormatter.string(from: date)
    }

    fileprivate static func weekdayDate(_ date: Date) -> String {
        weekdayFormatter.string(from: date)
    }
}

private struct TrendChartLayout {
    let plot: CGRect
    let start: Date
    let end: Date
    let span: TimeInterval

    init(size: CGSize, trend: OpenCodeTrendData) {
        let left: CGFloat = 30
        let right: CGFloat = 6
        let top: CGFloat = 8
        let bottom: CGFloat = 22
        plot = CGRect(x: left, y: top, width: max(10, size.width - left - right),
                      height: max(10, size.height - top - bottom))
        start = trend.cycleStart
        end = max(trend.cycleEnd, start.addingTimeInterval(1))
        span = end.timeIntervalSince(start)
    }

    func x(_ date: Date) -> CGFloat {
        let t = date.timeIntervalSince(start) / span
        return plot.minX + CGFloat(max(0, min(1, t))) * plot.width
    }

    func y(_ percent: Double, yMax: Double) -> CGFloat {
        let clamped = max(0, min(yMax, percent))
        return plot.maxY - CGFloat(clamped / yMax) * plot.height
    }
}

private struct TrendHoverSample: Equatable {
    enum Kind: Equatable {
        case actual, forecast
    }
    let kind: Kind
    let anchorX: CGFloat
    let date: Date
    let percent: Double
    let lowPercent: Double?
    let highPercent: Double?
    let deltaPercent: Double?
    let requests: Int?
}

private struct OpenCodeTrendChart: View {
    let trend: OpenCodeTrendData
    let analysis: OpenCodeTrendAnalysis
    @State private var hoverPoint: CGPoint?

    init(trend: OpenCodeTrendData, analysis: OpenCodeTrendAnalysis, initialHoverX: CGFloat? = nil) {
        self.trend = trend
        self.analysis = analysis
        _hoverPoint = State(initialValue: initialHoverX.map { CGPoint(x: $0, y: 0) })
    }

    var body: some View {
        GeometryReader { geometry in
            let size = geometry.size
            let hoverSample = hoverPoint.flatMap { point in
                Self.sample(at: point, size: size, trend: trend, analysis: analysis)
            }
            ZStack(alignment: .topLeading) {
                Canvas { context, canvasSize in
                    drawChart(context: &context, size: canvasSize, hover: hoverSample)
                }

                TrendHoverTracker { x in
                    if let x {
                        hoverPoint = CGPoint(x: x, y: 0)
                    } else {
                        hoverPoint = nil
                    }
                }
                .frame(width: size.width, height: size.height)

                if let hoverSample {
                    let tooltipWidth = TrendHoverTooltip.width
                    let gap: CGFloat = 8
                    let preferredX = hoverSample.anchorX + gap + tooltipWidth <= size.width - 2
                        ? hoverSample.anchorX + gap
                        : hoverSample.anchorX - gap - tooltipWidth
                    let tooltipX = max(2, min(preferredX, size.width - tooltipWidth - 2))
                    TrendHoverTooltip(sample: hoverSample)
                        .offset(x: tooltipX, y: 3)
                        .allowsHitTesting(false)
                }
            }
            .frame(width: size.width, height: size.height)
        }
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(Color.primary.opacity(0.02))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.05), lineWidth: 0.7)
        )
    }

    private static func sample(
        at point: CGPoint,
        size: CGSize,
        trend: OpenCodeTrendData,
        analysis: OpenCodeTrendAnalysis
    ) -> TrendHoverSample? {
        guard size.width > 40, size.height > 20 else { return nil }
        let layout = TrendChartLayout(size: size, trend: trend)
        let plot = layout.plot
        guard point.x >= plot.minX - 6, point.x <= plot.maxX + 6 else { return nil }
        let normalized = Double(max(0, min(1, (point.x - plot.minX) / plot.width)))
        let target = layout.start.addingTimeInterval(layout.span * normalized)

        if target <= analysis.baseDate,
           let nearestIndex = analysis.actual.indices.min(by: {
               abs(analysis.actual[$0].date.timeIntervalSince(target)) < abs(analysis.actual[$1].date.timeIntervalSince(target))
           }) {
            let nearest = analysis.actual[nearestIndex]
            let delta: Double? = nearestIndex > 0
                ? max(0, nearest.percent - analysis.actual[nearestIndex - 1].percent)
                : nil
            return TrendHoverSample(
                kind: .actual,
                anchorX: layout.x(nearest.date),
                date: nearest.dayDate ?? nearest.date,
                percent: nearest.percent,
                lowPercent: nil,
                highPercent: nil,
                deltaPercent: delta,
                requests: nearest.requests
            )
        }

        let base = min(max(analysis.baseDate, layout.start), layout.end)
        let forecastSpan = max(1, layout.end.timeIntervalSince(base))
        let t = max(0, min(1, target.timeIntervalSince(base) / forecastSpan))
        let startPercent = analysis.currentPercent
        let endAvg = analysis.forecastAvg.last?.percent ?? analysis.projectedEndPercent
        let endLow = analysis.forecastLow.last?.percent ?? endAvg
        let endHigh = analysis.forecastHigh.last?.percent ?? endAvg
        let avg = startPercent + (endAvg - startPercent) * t
        let low = startPercent + (endLow - startPercent) * t
        let high = startPercent + (endHigh - startPercent) * t
        return TrendHoverSample(
            kind: .forecast,
            anchorX: layout.x(target),
            date: target,
            percent: avg,
            lowPercent: min(low, avg),
            highPercent: max(high, avg),
            deltaPercent: nil,
            requests: nil
        )
    }

    private func drawChart(context: inout GraphicsContext, size: CGSize, hover: TrendHoverSample?) {
        let layout = TrendChartLayout(size: size, trend: trend)
        let plot = layout.plot
        let actualColor = TrendPalette.actual
        let forecastColor = TrendPalette.forecast

        func x(_ date: Date) -> CGFloat { layout.x(date) }
        func y(_ percent: Double) -> CGFloat { layout.y(percent, yMax: analysis.yMax) }

        // 背景
        let background = Path(roundedRect: plot.insetBy(dx: -4, dy: -2), cornerRadius: 6)
        context.fill(background, with: .color(Color.primary.opacity(0.035)))

        // 水平网格（50% 一档）
        let yValues = stride(from: 0.0, through: analysis.yMax, by: 50.0).map { $0 }
        for value in yValues where value != 100 {
            var line = Path()
            line.move(to: CGPoint(x: plot.minX, y: y(value)))
            line.addLine(to: CGPoint(x: plot.maxX, y: y(value)))
            context.stroke(
                line,
                with: .color(value == 0 ? Color.primary.opacity(0.12) : TrendPalette.grid),
                style: StrokeStyle(lineWidth: 1)
            )
        }

        // 100% 月度上限线
        var limitLine = Path()
        limitLine.move(to: CGPoint(x: plot.minX, y: y(100)))
        limitLine.addLine(to: CGPoint(x: plot.maxX, y: y(100)))
        context.stroke(limitLine, with: .color(TrendPalette.limit),
                       style: StrokeStyle(lineWidth: 1, dash: [4, 3]))

        // 当前日期虚线
        var nowLine = Path()
        nowLine.move(to: CGPoint(x: x(analysis.baseDate), y: plot.minY))
        nowLine.addLine(to: CGPoint(x: x(analysis.baseDate), y: plot.maxY))
        context.stroke(nowLine, with: .color(Color.primary.opacity(0.20)),
                       style: StrokeStyle(lineWidth: 1, dash: [2, 2]))

        // 预测触顶日期参考线
        if analysis.currentPercent < 100, let hitDate = analysis.hitDate,
           hitDate >= layout.start, hitDate <= layout.end {
            var hitLine = Path()
            hitLine.move(to: CGPoint(x: x(hitDate), y: plot.minY))
            hitLine.addLine(to: CGPoint(x: x(hitDate), y: plot.maxY))
            context.stroke(hitLine, with: .color(forecastColor.opacity(0.28)),
                           style: StrokeStyle(lineWidth: 1, dash: [2, 2]))
        }

        // 实际曲线下方渐变填充
        if analysis.actual.count >= 2, let first = analysis.actual.first, let last = analysis.actual.last {
            var area = Path()
            area.move(to: CGPoint(x: x(first.date), y: plot.maxY))
            for point in analysis.actual {
                area.addLine(to: CGPoint(x: x(point.date), y: y(point.percent)))
            }
            area.addLine(to: CGPoint(x: x(last.date), y: plot.maxY))
            area.closeSubpath()
            context.fill(
                area,
                with: .linearGradient(
                    Gradient(colors: [actualColor.opacity(0.22), actualColor.opacity(0.01)]),
                    startPoint: CGPoint(x: plot.midX, y: plot.minY),
                    endPoint: CGPoint(x: plot.midX, y: plot.maxY)
                )
            )
        }

        // 预测区间带（高 / 低）
        if analysis.forecastHigh.count == analysis.forecastLow.count, analysis.forecastHigh.count >= 2 {
            var band = Path()
            let highs = analysis.forecastHigh
            let lows = analysis.forecastLow
            band.move(to: CGPoint(x: x(highs[0].date), y: y(highs[0].percent)))
            for point in highs.dropFirst() {
                band.addLine(to: CGPoint(x: x(point.date), y: y(point.percent)))
            }
            for point in lows.reversed() {
                band.addLine(to: CGPoint(x: x(point.date), y: y(point.percent)))
            }
            band.closeSubpath()
            context.fill(band, with: .color(forecastColor.opacity(0.10)))
        }

        // 预测线下方浅色底 + 斜线纹理
        if analysis.forecastAvg.count >= 2, let first = analysis.forecastAvg.first, let last = analysis.forecastAvg.last {
            var area = Path()
            area.move(to: CGPoint(x: x(first.date), y: plot.maxY))
            area.addLine(to: CGPoint(x: x(first.date), y: y(first.percent)))
            area.addLine(to: CGPoint(x: x(last.date), y: y(last.percent)))
            area.addLine(to: CGPoint(x: x(last.date), y: plot.maxY))
            area.closeSubpath()
            context.fill(area, with: .color(forecastColor.opacity(0.045)))
            context.drawLayer { layer in
                layer.clip(to: area)
                var hatch = Path()
                let spacing: CGFloat = 5.5
                var offset = -plot.height
                while offset < plot.width {
                    hatch.move(to: CGPoint(x: plot.minX + offset, y: plot.maxY))
                    hatch.addLine(to: CGPoint(x: plot.minX + offset + plot.height, y: plot.minY))
                    offset += spacing
                }
                layer.stroke(hatch, with: .color(forecastColor.opacity(0.18)),
                             style: StrokeStyle(lineWidth: 0.7))
            }
        }

        // 实际累计折线（带轻微光晕）
        if analysis.actual.count >= 2 {
            var actualPath = Path()
            for (index, point) in analysis.actual.enumerated() {
                let p = CGPoint(x: x(point.date), y: y(point.percent))
                if index == 0 { actualPath.move(to: p) } else { actualPath.addLine(to: p) }
            }
            context.stroke(actualPath, with: .color(actualColor.opacity(0.18)),
                           style: StrokeStyle(lineWidth: 5.5, lineCap: .round, lineJoin: .round))
            context.stroke(actualPath, with: .color(actualColor),
                           style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
        }

        // 预测平均线
        if analysis.forecastAvg.count >= 2 {
            var forecastPath = Path()
            for (index, point) in analysis.forecastAvg.enumerated() {
                let p = CGPoint(x: x(point.date), y: y(point.percent))
                if index == 0 { forecastPath.move(to: p) } else { forecastPath.addLine(to: p) }
            }
            context.stroke(forecastPath, with: .color(forecastColor.opacity(0.16)),
                           style: StrokeStyle(lineWidth: 5, lineCap: .round, lineJoin: .round))
            context.stroke(forecastPath, with: .color(forecastColor),
                           style: StrokeStyle(lineWidth: 2.2, lineCap: .round, lineJoin: .round))
        }

        // 预测终点圆环 + 百分比标签
        if let last = analysis.forecastAvg.last {
            let center = CGPoint(x: x(last.date), y: y(last.percent))
            let halo = Path(ellipseIn: CGRect(x: center.x - 5.6, y: center.y - 5.6, width: 11.2, height: 11.2))
            context.fill(halo, with: .color(forecastColor.opacity(0.20)))
            let ring = Path(ellipseIn: CGRect(x: center.x - 3.2, y: center.y - 3.2, width: 6.4, height: 6.4))
            context.fill(ring, with: .color(Color(nsColor: .windowBackgroundColor)))
            context.stroke(ring, with: .color(forecastColor), style: StrokeStyle(lineWidth: 1.6))

            let label = Text("\(Int(analysis.projectedEndPercent.rounded()))%")
                .font(.system(size: 9, weight: .semibold))
                .foregroundColor(forecastColor)
            let labelX = min(plot.maxX - 2, x(last.date))
            let labelY = max(plot.minY + 8, y(last.percent) - 6)
            context.draw(label, at: CGPoint(x: labelX, y: labelY), anchor: .bottomTrailing)
        }

        // 预测触顶圆环（100% 位置）
        if analysis.currentPercent < 100, let hitDate = analysis.hitDate,
           hitDate >= layout.start, hitDate <= layout.end {
            let center = CGPoint(x: x(hitDate), y: y(100))
            let halo = Path(ellipseIn: CGRect(x: center.x - 5.8, y: center.y - 5.8, width: 11.6, height: 11.6))
            context.fill(halo, with: .color(forecastColor.opacity(0.22)))
            let ring = Path(ellipseIn: CGRect(x: center.x - 3.4, y: center.y - 3.4, width: 6.8, height: 6.8))
            context.fill(ring, with: .color(Color(nsColor: .windowBackgroundColor)))
            context.stroke(ring, with: .color(forecastColor), style: StrokeStyle(lineWidth: 1.7))
        }

        // 当前累计点高亮与数值标签
        if let currentPoint = analysis.actual.last {
            let center = CGPoint(x: x(currentPoint.date), y: y(currentPoint.percent))
            let halo = Path(ellipseIn: CGRect(x: center.x - 5.8, y: center.y - 5.8, width: 11.6, height: 11.6))
            context.fill(halo, with: .color(actualColor.opacity(0.22)))
            let outer = Path(ellipseIn: CGRect(x: center.x - 3.7, y: center.y - 3.7, width: 7.4, height: 7.4))
            context.fill(outer, with: .color(actualColor))
            let inner = Path(ellipseIn: CGRect(x: center.x - 1.7, y: center.y - 1.7, width: 3.4, height: 3.4))
            context.fill(inner, with: .color(Color(nsColor: .windowBackgroundColor)))

            let currentLabel = Text("\(Int(currentPoint.percent.rounded()))%")
                .font(.system(size: 9, weight: .semibold))
                .foregroundColor(actualColor)
            let labelX = max(plot.minX + 20, center.x - 5)
            let labelY = max(plot.minY + 10, center.y - 7)
            context.draw(currentLabel, at: CGPoint(x: labelX, y: labelY), anchor: .bottomTrailing)
        }

        // 悬停竖线 + 对应点
        if let hover {
            var guide = Path()
            guide.move(to: CGPoint(x: hover.anchorX, y: plot.minY - 2))
            guide.addLine(to: CGPoint(x: hover.anchorX, y: plot.maxY))
            context.stroke(guide, with: .color(Color.primary.opacity(0.35)),
                           style: StrokeStyle(lineWidth: 1))

            switch hover.kind {
            case .actual:
                let center = CGPoint(x: hover.anchorX, y: y(hover.percent))
                let outer = Path(ellipseIn: CGRect(x: center.x - 4.8, y: center.y - 4.8,
                                                   width: 9.6, height: 9.6))
                context.fill(outer, with: .color(actualColor))
                let inner = Path(ellipseIn: CGRect(x: center.x - 2.1, y: center.y - 2.1,
                                                   width: 4.2, height: 4.2))
                context.fill(inner, with: .color(Color(nsColor: .windowBackgroundColor)))
            case .forecast:
                if let low = hover.lowPercent, let high = hover.highPercent {
                    var rangeLine = Path()
                    rangeLine.move(to: CGPoint(x: hover.anchorX, y: y(low)))
                    rangeLine.addLine(to: CGPoint(x: hover.anchorX, y: y(high)))
                    context.stroke(rangeLine, with: .color(forecastColor.opacity(0.45)),
                                   style: StrokeStyle(lineWidth: 3, lineCap: .round))
                    for value in [low, high] {
                        let center = CGPoint(x: hover.anchorX, y: y(value))
                        let dot = Path(ellipseIn: CGRect(x: center.x - 2.2, y: center.y - 2.2,
                                                         width: 4.4, height: 4.4))
                        context.fill(dot, with: .color(forecastColor.opacity(0.8)))
                    }
                }
                let center = CGPoint(x: hover.anchorX, y: y(hover.percent))
                let outer = Path(ellipseIn: CGRect(x: center.x - 4.6, y: center.y - 4.6,
                                                   width: 9.2, height: 9.2))
                context.fill(outer, with: .color(forecastColor))
                let inner = Path(ellipseIn: CGRect(x: center.x - 2.0, y: center.y - 2.0,
                                                   width: 4, height: 4))
                context.fill(inner, with: .color(Color(nsColor: .windowBackgroundColor)))
            }
        }

        // Y 轴标签
        for value in yValues {
            let text = Text("\(Int(value))%")
                .font(.system(size: 9))
                .foregroundColor(Color.secondary)
            context.draw(text, at: CGPoint(x: plot.minX - 4, y: y(value)), anchor: .trailing)
        }

        // X 轴日期条
        let barRect = CGRect(x: plot.minX - 2, y: plot.maxY + 4, width: plot.width + 4, height: 15)
        context.fill(Path(roundedRect: barRect, cornerRadius: 4),
                     with: .color(Color.primary.opacity(0.055)))

        var candidates: [(date: Date, priority: Int, anchorX: CGFloat?)] = [
            (layout.start, 1, nil),
            (layout.end, 1, nil)
        ]
        if analysis.currentPercent < 100, let hitDate = analysis.hitDate,
           hitDate > layout.start, hitDate < layout.end {
            candidates.append((hitDate, 2, nil))
        }
        if let hover {
            // 悬停实际点时按曲线上的锚点定位标签，但展示数据对应的自然日
            candidates.append((hover.date, 3, hover.anchorX))
        } else {
            candidates.append((layout.start.addingTimeInterval(layout.span / 2), 0, nil))
        }

        func candidateX(_ candidate: (date: Date, priority: Int, anchorX: CGFloat?)) -> CGFloat {
            candidate.anchorX ?? x(candidate.date)
        }

        var selected: [(date: Date, priority: Int, anchorX: CGFloat?)] = []
        for candidate in candidates.sorted(by: { $0.priority > $1.priority }) {
            let px = candidateX(candidate)
            if selected.contains(where: { abs(candidateX($0) - px) < 58 }) { continue }
            selected.append(candidate)
        }
        let startX = x(layout.start)
        let endX = x(layout.end)
        selected.sort { candidateX($0) < candidateX($1) }

        for tick in selected {
            let tickX = candidateX(tick)
            let isStart = abs(tickX - startX) < 1
            let isEnd = abs(tickX - endX) < 1
            let isHover = hover.map { abs($0.date.timeIntervalSince(tick.date)) < 43200 } ?? false
            let isHit: Bool = {
                guard analysis.currentPercent < 100, let hitDate = analysis.hitDate else { return false }
                return abs(hitDate.timeIntervalSince(tick.date)) < 43200
            }()
            let anchor: UnitPoint = isStart ? .leading : (isEnd ? .trailing : .center)
            let drawX: CGFloat
            if isStart {
                drawX = barRect.minX + 4
            } else if isEnd {
                drawX = barRect.maxX - 4
            } else {
                drawX = tickX
            }
            let color: Color = isHover ? .primary : (isHit ? forecastColor : .secondary)
            let weight: Font.Weight = isHover ? .semibold : .regular
            let text = Text(OpenCodeTrendSection.xAxisFormatter.string(from: tick.date))
                .font(.system(size: 8.5, weight: weight))
                .foregroundColor(color)
            context.draw(text, at: CGPoint(x: drawX, y: barRect.midY), anchor: anchor)
        }
    }
}

private struct TrendHoverTooltip: View {
    static let width: CGFloat = 150
    let sample: TrendHoverSample

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(OpenCodeTrendSection.weekdayDate(sample.date))
                .font(.system(size: 9.5, weight: .medium))
                .foregroundStyle(.secondary)
                .lineLimit(1)

            switch sample.kind {
            case .actual:
                tooltipRow(color: TrendPalette.actual, label: "已用",
                           value: String(format: "%.1f%%", sample.percent))
                tooltipRow(color: nil, label: "当天",
                           value: sample.deltaPercent.map { String(format: "+%.1f%%", $0) } ?? "—")
                tooltipRow(color: nil, label: "请求",
                           value: sample.requests.map { Self.number($0) } ?? "—")
            case .forecast:
                tooltipRow(color: TrendPalette.forecast, label: "预测",
                           value: String(format: "%.1f%%", sample.percent))
                let low = sample.lowPercent ?? sample.percent
                let high = sample.highPercent ?? sample.percent
                tooltipRow(color: nil, label: "区间",
                           value: String(format: "%.1f%%–%.1f%%", low, high))
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .frame(width: Self.width, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(Color(nsColor: .controlBackgroundColor).opacity(0.97))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.14), lineWidth: 0.8)
        )
        .shadow(color: Color.black.opacity(0.18), radius: 4, x: 0, y: 1)
    }

    private func tooltipRow(color: Color?, label: String, value: String) -> some View {
        HStack(spacing: 4) {
            if let color {
                RoundedRectangle(cornerRadius: 1)
                    .fill(color)
                    .frame(width: 2.5, height: 9)
            }
            Text(label)
                .font(.system(size: 10))
                .foregroundStyle(.secondary)
            Spacer(minLength: 6)
            Text(value)
                .font(.system(size: 10.5, weight: .semibold).monospacedDigit())
                .foregroundStyle(.primary)
                .lineLimit(1)
        }
    }

    private static func number(_ value: Int) -> String {
        let formatter = NumberFormatter()
        formatter.numberStyle = .decimal
        formatter.locale = Locale(identifier: "en_US_POSIX")
        return formatter.string(from: NSNumber(value: value)) ?? String(value)
    }
}

/// 使用 AppKit NSTrackingArea，确保非激活的悬浮面板中也能持续收到 mouseMoved
private final class TrendHoverNSView: NSView {
    var onHover: ((CGFloat?) -> Void)?
    private var tracking: NSTrackingArea?

    override var isOpaque: Bool { false }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        window?.acceptsMouseMovedEvents = true
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let area = NSTrackingArea(
            rect: .zero,
            options: [.mouseMoved, .mouseEnteredAndExited, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        tracking = area
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func mouseEntered(with event: NSEvent) {
        report(event)
    }

    override func mouseMoved(with event: NSEvent) {
        report(event)
    }

    override func mouseExited(with event: NSEvent) {
        onHover?(nil)
    }

    private func report(_ event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        onHover?(point.x)
    }
}

private struct TrendHoverTracker: NSViewRepresentable {
    let onHover: (CGFloat?) -> Void

    func makeNSView(context: Context) -> TrendHoverNSView {
        let view = TrendHoverNSView()
        view.onHover = onHover
        return view
    }

    func updateNSView(_ nsView: TrendHoverNSView, context: Context) {
        nsView.onHover = onHover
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

        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(window.label)
                    .font(.system(size: 11.5, weight: .medium))
                Spacer(minLength: 4)
                Text(detailText(used: used, remaining: remaining))
                    .font(.system(size: 10.5, weight: .medium).monospacedDigit())
                    .foregroundStyle(used >= 80 ? color : Color.secondary)
            }

            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.primary.opacity(0.08))
                    Capsule()
                        .fill(color)
                        .frame(width: max(3, geo.size.width * min(1, max(0, fraction))))
                }
            }
            .frame(height: 4)

            if let resetAt = window.resetAt {
                TimelineView(.periodic(from: Date(), by: 1)) { context in
                    let left = resetAt.timeIntervalSince(context.date)
                    HStack(spacing: 4) {
                        Image(systemName: "arrow.clockwise")
                            .font(.system(size: 8.5, weight: .medium))
                        if left > 0, let duration = QuotaFormat.duration(left) {
                            Text("\(duration) 后重置")
                        } else {
                            Text("即将重置")
                        }
                        Spacer(minLength: 4)
                        Text(QuotaFormat.dateTime(resetAt))
                            .monospacedDigit()
                    }
                    .font(.system(size: 10))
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
                .font(.system(size: 11.5, weight: .medium))
                .frame(width: 24, height: 24)
                .background(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(Color.primary.opacity(hovering ? 0.10 : 0))
                )
                .contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
        }
        .buttonStyle(.plain)
        .foregroundStyle(hovering ? Color.primary : Color.secondary)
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
            .padding(.vertical, 7)
            .padding(.horizontal, 8)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(Color.primary.opacity(hovering && !disabled ? 0.11 : 0.055))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.055), lineWidth: 0.7)
            )
            .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
        .buttonStyle(.plain)
        .disabled(disabled)
        .opacity(disabled ? 0.45 : 1)
        .foregroundStyle(hovering && !disabled ? Color.primary : Color.primary.opacity(0.9))
        .onHover { hovering = $0 }
    }
}
