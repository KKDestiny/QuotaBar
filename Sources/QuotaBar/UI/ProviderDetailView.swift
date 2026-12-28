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

        if let trend = snap.trend {
            OpenCodeTrendSection(trend: trend)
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

/// OpenCode 月度趋势：实际累计用量、预测线与区间、预计触顶时间；悬停图表显示对应日期数据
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
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .top, spacing: 6) {
                Text("月度趋势")
                    .font(.system(size: 12, weight: .semibold))
                Spacer(minLength: 4)
                forecastLabel
            }

            OpenCodeTrendChart(trend: trend, analysis: analysis, initialHoverX: previewHoverX)
                .frame(height: 132)

            HStack(spacing: 8) {
                Text("近 3 天加权日均 \(String(format: "%.1f", analysis.avgDailyPercent))%/天 · 样本 \(analysis.sampleDays) 天")
                    .font(.system(size: 9.5))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                Spacer(minLength: 4)
                legend
            }
        }
    }

    @ViewBuilder
    private var forecastLabel: some View {
        if analysis.currentPercent >= 100 {
            Text("已触顶")
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(.orange)
        } else if let hitDate = analysis.hitDate {
            VStack(alignment: .trailing, spacing: 1) {
                Text("预计 \(Self.monthDay(hitDate)) 触顶")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(.orange)
                if let start = analysis.hitRangeStart, let end = analysis.hitRangeEnd {
                    Text("区间 \(Self.shortDate(start))–\(Self.shortDate(end))")
                        .font(.system(size: 9.5))
                        .foregroundStyle(.secondary)
                }
            }
        } else {
            Text("月末预计 \(Int(analysis.projectedEndPercent.rounded()))%")
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(analysis.projectedEndPercent >= 100 ? Color.orange : Color.secondary)
        }
    }

    private var legend: some View {
        HStack(spacing: 7) {
            legendItem(color: .green, title: "实际")
            legendItem(color: .orange, title: "预测")
            legendItem(color: .orange.opacity(0.35), title: "区间", isBox: true)
            legendItem(color: .orange.opacity(0.8), title: "限额", isDashed: true)
        }
    }

    private func legendItem(color: Color, title: String, isBox: Bool = false, isDashed: Bool = false) -> some View {
        HStack(spacing: 3) {
            if isBox {
                RoundedRectangle(cornerRadius: 1.5).fill(color).frame(width: 8, height: 5)
            } else {
                Rectangle().fill(color).frame(width: 8, height: isDashed ? 1 : 2)
            }
            Text(title).font(.system(size: 9)).foregroundStyle(.secondary)
        }
    }

    private static func utcFormatter(_ format: String) -> DateFormatter {
        let f = DateFormatter()
        f.locale = Locale(identifier: "zh_CN")
        f.timeZone = TimeZone(identifier: "UTC")
        f.dateFormat = format
        return f
    }

    fileprivate static func monthDay(_ date: Date) -> String {
        utcFormatter("M月d日").string(from: date)
    }

    fileprivate static func shortDate(_ date: Date) -> String {
        utcFormatter("M/d").string(from: date)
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
        let bottom: CGFloat = 16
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
                    let tooltipWidth: CGFloat = 138
                    let gap: CGFloat = 8
                    let preferredX = hoverSample.anchorX + gap + tooltipWidth <= size.width - 2
                        ? hoverSample.anchorX + gap
                        : hoverSample.anchorX - gap - tooltipWidth
                    let tooltipX = max(2, min(preferredX, size.width - tooltipWidth - 2))
                    TrendHoverTooltip(sample: hoverSample)
                        .offset(x: tooltipX, y: 4)
                        .allowsHitTesting(false)
                }
            }
            .frame(width: size.width, height: size.height)
        }
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(Color.primary.opacity(0.02))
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
                date: nearest.date,
                percent: nearest.percent,
                lowPercent: nil,
                highPercent: nil,
                deltaPercent: delta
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
            deltaPercent: nil
        )
    }

    private func drawChart(context: inout GraphicsContext, size: CGSize, hover: TrendHoverSample?) {
        let layout = TrendChartLayout(size: size, trend: trend)
        let plot = layout.plot

        func x(_ date: Date) -> CGFloat { layout.x(date) }
        func y(_ percent: Double) -> CGFloat { layout.y(percent, yMax: analysis.yMax) }

        // 背景
        let background = Path(roundedRect: plot.insetBy(dx: -4, dy: -2), cornerRadius: 6)
        context.fill(background, with: .color(Color.primary.opacity(0.035)))

        // 0% / 顶部网格线
        var baseGrid = Path()
        baseGrid.move(to: CGPoint(x: plot.minX, y: y(0)))
        baseGrid.addLine(to: CGPoint(x: plot.maxX, y: y(0)))
        context.stroke(baseGrid, with: .color(Color.primary.opacity(0.10)), style: StrokeStyle(lineWidth: 1))
        if analysis.yMax > 100 {
            var topGrid = Path()
            topGrid.move(to: CGPoint(x: plot.minX, y: y(analysis.yMax)))
            topGrid.addLine(to: CGPoint(x: plot.maxX, y: y(analysis.yMax)))
            context.stroke(topGrid, with: .color(Color.primary.opacity(0.06)), style: StrokeStyle(lineWidth: 1))
        }

        // 100% 限额线
        var limitLine = Path()
        limitLine.move(to: CGPoint(x: plot.minX, y: y(100)))
        limitLine.addLine(to: CGPoint(x: plot.maxX, y: y(100)))
        context.stroke(limitLine, with: .color(Color.orange.opacity(0.75)),
                       style: StrokeStyle(lineWidth: 1, dash: [4, 3]))

        // 预测区间带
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
            context.fill(band, with: .color(Color.orange.opacity(0.16)))
        }

        // 当前点竖虚线
        var nowLine = Path()
        nowLine.move(to: CGPoint(x: x(analysis.baseDate), y: plot.minY))
        nowLine.addLine(to: CGPoint(x: x(analysis.baseDate), y: plot.maxY))
        context.stroke(nowLine, with: .color(Color.primary.opacity(0.18)),
                       style: StrokeStyle(lineWidth: 1, dash: [2, 2]))

        // 实际累计折线 + 圆点
        if analysis.actual.count >= 2 {
            var actualPath = Path()
            for (index, point) in analysis.actual.enumerated() {
                let p = CGPoint(x: x(point.date), y: y(point.percent))
                if index == 0 { actualPath.move(to: p) } else { actualPath.addLine(to: p) }
            }
            context.stroke(actualPath, with: .color(.green),
                           style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
            for point in analysis.actual {
                let center = CGPoint(x: x(point.date), y: y(point.percent))
                let radius: CGFloat = 1.8
                context.fill(Path(ellipseIn: CGRect(x: center.x - radius, y: center.y - radius,
                                                    width: radius * 2, height: radius * 2)),
                             with: .color(.green))
            }
        }

        // 预测平均线
        if analysis.forecastAvg.count >= 2 {
            var forecastPath = Path()
            for (index, point) in analysis.forecastAvg.enumerated() {
                let p = CGPoint(x: x(point.date), y: y(point.percent))
                if index == 0 { forecastPath.move(to: p) } else { forecastPath.addLine(to: p) }
            }
            context.stroke(forecastPath, with: .color(.orange),
                           style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
            if let last = analysis.forecastAvg.last {
                let center = CGPoint(x: x(last.date), y: y(last.percent))
                let radius: CGFloat = 3
                context.fill(Path(ellipseIn: CGRect(x: center.x - radius, y: center.y - radius,
                                                    width: radius * 2, height: radius * 2)),
                             with: .color(.orange))
            }
        }

        // 当前累计点高亮
        if let currentPoint = analysis.actual.last {
            let center = CGPoint(x: x(currentPoint.date), y: y(currentPoint.percent))
            let outer = Path(ellipseIn: CGRect(x: center.x - 3.6, y: center.y - 3.6, width: 7.2, height: 7.2))
            context.fill(outer, with: .color(.orange))
            let inner = Path(ellipseIn: CGRect(x: center.x - 1.5, y: center.y - 1.5, width: 3, height: 3))
            context.fill(inner, with: .color(Color(nsColor: .windowBackgroundColor)))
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
                let outer = Path(ellipseIn: CGRect(x: center.x - 4.6, y: center.y - 4.6,
                                                   width: 9.2, height: 9.2))
                context.fill(outer, with: .color(.green))
                let inner = Path(ellipseIn: CGRect(x: center.x - 2.0, y: center.y - 2.0,
                                                   width: 4, height: 4))
                context.fill(inner, with: .color(Color(nsColor: .windowBackgroundColor)))
            case .forecast:
                if let low = hover.lowPercent, let high = hover.highPercent {
                    var rangeLine = Path()
                    rangeLine.move(to: CGPoint(x: hover.anchorX, y: y(low)))
                    rangeLine.addLine(to: CGPoint(x: hover.anchorX, y: y(high)))
                    context.stroke(rangeLine, with: .color(Color.orange.opacity(0.55)),
                                   style: StrokeStyle(lineWidth: 3, lineCap: .round))
                    for value in [low, high] {
                        let center = CGPoint(x: hover.anchorX, y: y(value))
                        let dot = Path(ellipseIn: CGRect(x: center.x - 2.2, y: center.y - 2.2,
                                                         width: 4.4, height: 4.4))
                        context.fill(dot, with: .color(Color.orange.opacity(0.85)))
                    }
                }
                let center = CGPoint(x: hover.anchorX, y: y(hover.percent))
                let outer = Path(ellipseIn: CGRect(x: center.x - 4.4, y: center.y - 4.4,
                                                   width: 8.8, height: 8.8))
                context.fill(outer, with: .color(.orange))
                let inner = Path(ellipseIn: CGRect(x: center.x - 1.9, y: center.y - 1.9,
                                                   width: 3.8, height: 3.8))
                context.fill(inner, with: .color(Color(nsColor: .windowBackgroundColor)))
            }
        }

        // Y 轴标签
        let yLabels: [Double] = analysis.yMax > 100 ? [0, 100, analysis.yMax] : [0, 100]
        for value in yLabels {
            let text = Text("\(Int(value))%")
                .font(.system(size: 9))
                .foregroundColor(Color.secondary)
            context.draw(text, at: CGPoint(x: plot.minX - 4, y: y(value)), anchor: .trailing)
        }

        // X 轴标签
        let midDate = layout.start.addingTimeInterval(layout.span / 2)
        let formatter = OpenCodeTrendSection.formatMMdd
        let xEntries: [(Date, UnitPoint, CGFloat)] = [
            (layout.start, .leading, plot.minX),
            (midDate, .center, plot.midX),
            (layout.end, .trailing, plot.maxX)
        ]
        for (date, anchor, px) in xEntries {
            let text = Text(formatter.string(from: date))
                .font(.system(size: 9))
                .foregroundColor(Color.secondary)
            context.draw(text, at: CGPoint(x: px, y: plot.maxY + 9), anchor: anchor)
        }
    }
}

private struct TrendHoverTooltip: View {
    let sample: TrendHoverSample

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 4) {
                Circle()
                    .fill(sample.kind == .actual ? Color.green : Color.orange)
                    .frame(width: 5, height: 5)
                Text(OpenCodeTrendSection.monthDay(sample.date))
                    .font(.system(size: 9.5, weight: .medium))
                    .foregroundStyle(.secondary)
            }
            Text(mainText)
                .font(.system(size: 11, weight: .semibold).monospacedDigit())
                .foregroundStyle(.primary)
                .lineLimit(1)
            Text(subText)
                .font(.system(size: 9.5).monospacedDigit())
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        .padding(.horizontal, 7)
        .padding(.vertical, 5)
        .frame(width: 138, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(Color(nsColor: .controlBackgroundColor).opacity(0.96))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.12), lineWidth: 0.8)
        )
        .shadow(color: Color.black.opacity(0.16), radius: 4, x: 0, y: 1)
    }

    private var mainText: String {
        switch sample.kind {
        case .actual:
            return "实际累计 \(String(format: "%.1f", sample.percent))%"
        case .forecast:
            return "预测 \(String(format: "%.1f", sample.percent))%"
        }
    }

    private var subText: String {
        switch sample.kind {
        case .actual:
            if let delta = sample.deltaPercent {
                return "较前一日 +\(String(format: "%.1f", delta))%"
            }
            return "账期起始"
        case .forecast:
            let low = sample.lowPercent ?? sample.percent
            let high = sample.highPercent ?? sample.percent
            return "区间 \(String(format: "%.1f", low))%–\(String(format: "%.1f", high))%"
        }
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

extension OpenCodeTrendSection {
    fileprivate static let formatMMdd: DateFormatter = utcFormatter("MM-dd")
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
