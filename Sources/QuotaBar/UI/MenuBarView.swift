import AppKit

/// 菜单栏自绘视图：横向排列 N 个供应商的「状态点 + 名称 + 百分比（或余额）」。
/// 数据几分钟才刷新一次，直接使用 AppKit 文本绘制即可；悬停时高亮当前供应商并通知控制器弹出详情。
final class MenuBarView: NSView {
    enum Tone {
        case normal, warn, danger, muted
    }

    private struct Chip {
        let id: UUID?          // nil = 未配置供应商时的「AI 用量」入口
        let rect: CGRect
        let nameRect: CGRect
        let valueRect: CGRect
        let name: String
        let value: String
        let tone: Tone
        let dotColor: NSColor
        let emptyState: Bool
        let showsChevron: Bool
    }

    private struct BarState {
        let text: String
        let tone: Tone
        let dotColor: NSColor
    }

    var onHover: ((UUID?) -> Void)?
    var onClickProvider: ((UUID) -> Void)?
    var onClickEmpty: (() -> Void)?
    var onRightClick: ((NSPoint, NSView) -> Void)?

    private(set) var hoveredID: UUID?

    private var chips: [Chip] = []
    private var activeProviderID: UUID?
    private var pressedIndex: Int?
    private var tracking: NSTrackingArea?

    private static let nameFont = NSFont.systemFont(ofSize: 12, weight: .medium)
    private static let valueFont = NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .semibold)
    private static let truncateStyle: NSParagraphStyle = {
        let p = NSMutableParagraphStyle()
        p.lineBreakMode = .byTruncatingTail
        return p
    }()
    private static let emptyText = "AI 用量"

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        setAccessibilityHelp("QuotaBar — 悬停查看详细用量")
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    // MARK: - 布局与状态

    @discardableResult
    func update(
        providers: [ProviderConfig],
        snapshots: [UUID: QuotaSnapshot],
        displayMode: DisplayMode,
        barWindow: BarWindowSelection = .auto,
        layoutMode: MenuBarLayout = .separate,
        defaultProviderID: UUID? = nil,
        refreshingIDs: Set<UUID>,
        activeProviderID: UUID?
    ) -> CGFloat {
        self.activeProviderID = activeProviderID

        let h = NSStatusBar.system.thickness
        let allVisible = providers.filter { $0.showInBar }
        let visible: [ProviderConfig]
        if layoutMode == .merged {
            if let id = defaultProviderID, let provider = allVisible.first(where: { $0.id == id }) {
                visible = [provider]
            } else if let first = allVisible.first {
                visible = [first]
            } else {
                visible = []
            }
        } else {
            visible = allVisible
        }
        let inset: CGFloat = 6
        let paddingH: CGFloat = 7
        let dotSize: CGFloat = 6
        let dotGap: CGFloat = 4
        let nameGap: CGFloat = 4
        let chipGap: CGFloat = 1
        let maxNameWidth: CGFloat = 76

        var built: [Chip] = []
        var x = inset

        if visible.isEmpty {
            let textSize = (Self.emptyText as NSString).size(withAttributes: [.font: Self.nameFont])
            let textW = ceil(textSize.width)
            let iconW: CGFloat = 12
            let iconGap: CGFloat = 4
            let chipW = ceil(paddingH + iconW + iconGap + textW + paddingH)
            let rect = CGRect(x: x, y: 0, width: chipW, height: h)
            let nameRect = CGRect(
                x: rect.minX + paddingH + iconW + iconGap,
                y: (h - ceil(textSize.height)) / 2,
                width: textW,
                height: ceil(textSize.height)
            )
            built.append(Chip(
                id: nil, rect: rect, nameRect: nameRect, valueRect: .zero,
                name: Self.emptyText, value: "", tone: .normal,
                dotColor: .clear, emptyState: true, showsChevron: false
            ))
            x += chipW
        } else {
            for provider in visible {
                let state = Self.barState(
                    provider: provider,
                    snapshot: snapshots[provider.id],
                    displayMode: displayMode,
                    barWindow: barWindow,
                    refreshing: refreshingIDs.contains(provider.id)
                )
                let nameSize = (provider.name as NSString).size(withAttributes: [.font: Self.nameFont])
                let nameW = min(ceil(nameSize.width), maxNameWidth)
                let valueSize = (state.text as NSString).size(withAttributes: [.font: Self.valueFont])
                let valueW = ceil(valueSize.width)
                let hasValue = !state.text.isEmpty
                let showsChevron = layoutMode == .merged
                let chipW = ceil(paddingH + dotSize + dotGap + nameW + (hasValue ? nameGap + valueW : 0)
                    + (showsChevron ? 9 : 0) + paddingH)
                let rect = CGRect(x: x, y: 0, width: chipW, height: h)
                let nameRect = CGRect(
                    x: rect.minX + paddingH + dotSize + dotGap,
                    y: (h - ceil(nameSize.height)) / 2,
                    width: nameW,
                    height: ceil(nameSize.height)
                )
                let valueRect = CGRect(
                    x: nameRect.maxX + nameGap,
                    y: (h - ceil(valueSize.height)) / 2,
                    width: valueW,
                    height: ceil(valueSize.height)
                )
                built.append(Chip(
                    id: provider.id, rect: rect, nameRect: nameRect, valueRect: valueRect,
                    name: provider.name, value: state.text, tone: state.tone,
                    dotColor: state.dotColor, emptyState: false, showsChevron: showsChevron
                ))
                x += chipW + chipGap
            }
            x -= chipGap
        }

        let width = ceil(x + inset)
        chips = built
        if let hoveredID, !visible.contains(where: { $0.id == hoveredID }) {
            self.hoveredID = nil
        }
        setAccessibilityLabel(Self.accessibilitySummary(
            providers: visible, snapshots: snapshots,
            displayMode: displayMode, barWindow: barWindow
        ))
        needsDisplay = true
        return width
    }

    private static func barState(
        provider: ProviderConfig,
        snapshot: QuotaSnapshot?,
        displayMode: DisplayMode,
        barWindow: BarWindowSelection,
        refreshing: Bool
    ) -> BarState {
        guard provider.hasKey else {
            return BarState(text: "—", tone: .muted, dotColor: .tertiaryLabelColor)
        }
        guard let snap = snapshot else {
            return BarState(text: refreshing ? "…" : "—", tone: .muted, dotColor: .tertiaryLabelColor)
        }
        guard snap.ok else {
            return BarState(text: "—", tone: .muted, dotColor: .systemOrange)
        }
        // 套餐类：按设置选择 5 小时 / 周 / 月窗口；不存在所选窗口时回退到「最接近用尽」的窗口
        if let window = snap.barWindow(barWindow) {
            let used = window.usedPercent
            let shown = displayMode == .used ? used : window.remainingPercent
            let tone: Tone = used >= 100 ? .danger : used >= 80 ? .warn : .normal
            var dot: NSColor = used >= 100 ? .systemRed : used >= 80 ? .systemOrange : .systemGreen
            if snap.stale { dot = .systemOrange }
            return BarState(text: "\(Int(shown.rounded()))%", tone: tone, dotColor: dot)
        }
        // 按量计费：直接显示余额，不受 已用/剩余 设置影响
        if let balance = snap.balance {
            return BarState(
                text: QuotaFormat.balanceText(balance),
                tone: snap.stale ? .warn : .normal,
                dotColor: snap.stale ? .systemOrange : .systemGreen
            )
        }
        return BarState(text: "—", tone: .muted, dotColor: .secondaryLabelColor)
    }

    private static func accessibilitySummary(
        providers: [ProviderConfig],
        snapshots: [UUID: QuotaSnapshot],
        displayMode: DisplayMode,
        barWindow: BarWindowSelection
    ) -> String {
        guard !providers.isEmpty else { return "QuotaBar，点击打开设置" }
        let parts = providers.map { provider -> String in
            let state = barState(
                provider: provider,
                snapshot: snapshots[provider.id],
                displayMode: displayMode,
                barWindow: barWindow,
                refreshing: false
            )
            return "\(provider.name) \(state.text)"
        }
        return parts.joined(separator: "，")
    }

    func rectForChip(_ id: UUID) -> CGRect? {
        chips.first { $0.id == id }?.rect
    }

    private func chip(at point: NSPoint) -> Chip? {
        chips.first { $0.rect.contains(point) }
    }

    // MARK: - 绘制

    override func draw(_ dirtyRect: NSRect) {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            drawContent()
        }
    }

    private func drawContent() {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        let highlightID = hoveredID ?? activeProviderID

        for (index, chip) in chips.enumerated() {
            if let id = chip.id, id == highlightID || pressedIndex == index {
                let r = chip.rect.insetBy(dx: 0.5, dy: 3)
                ctx.setFillColor(NSColor.labelColor.withAlphaComponent(0.14).cgColor)
                ctx.addPath(CGPath(roundedRect: r, cornerWidth: 5, cornerHeight: 5, transform: nil))
                ctx.fillPath()
            }

            if chip.emptyState {
                drawEmptyIcon(in: CGRect(x: chip.rect.minX + 7, y: chip.rect.midY - 5.5, width: 12, height: 11), ctx: ctx)
                let attrs: [NSAttributedString.Key: Any] = [
                    .font: Self.nameFont,
                    .foregroundColor: NSColor.labelColor,
                    .paragraphStyle: Self.truncateStyle
                ]
                (chip.name as NSString).draw(in: chip.nameRect, withAttributes: attrs)
                continue
            }

            let dotRect = CGRect(x: chip.rect.minX + 7, y: chip.rect.midY - 3, width: 6, height: 6)
            ctx.setFillColor(chip.dotColor.cgColor)
            ctx.fillEllipse(in: dotRect)

            let nameAttrs: [NSAttributedString.Key: Any] = [
                .font: Self.nameFont,
                .foregroundColor: NSColor.labelColor,
                .paragraphStyle: Self.truncateStyle
            ]
            (chip.name as NSString).draw(in: chip.nameRect, withAttributes: nameAttrs)

            let valueColor: NSColor
            switch chip.tone {
            case .normal: valueColor = .labelColor
            case .warn: valueColor = .systemOrange
            case .danger: valueColor = .systemRed
            case .muted: valueColor = .secondaryLabelColor
            }
            let valueAttrs: [NSAttributedString.Key: Any] = [
                .font: Self.valueFont,
                .foregroundColor: valueColor
            ]
            (chip.value as NSString).draw(in: chip.valueRect, withAttributes: valueAttrs)

            if chip.showsChevron {
                drawChevron(in: chip.rect, ctx: ctx)
            }
        }
    }

    private func drawChevron(in rect: CGRect, ctx: CGContext) {
        let x = rect.maxX - 14
        let midY = rect.midY
        ctx.saveGState()
        ctx.setStrokeColor(NSColor.labelColor.withAlphaComponent(0.65).cgColor)
        ctx.setLineWidth(1.4)
        ctx.setLineCap(.round)
        ctx.setLineJoin(.round)
        ctx.move(to: CGPoint(x: x, y: midY + 2.2))
        ctx.addLine(to: CGPoint(x: x + 3.5, y: midY - 2.2))
        ctx.addLine(to: CGPoint(x: x + 7, y: midY + 2.2))
        ctx.strokePath()
        ctx.restoreGState()
    }

    private func drawEmptyIcon(in rect: CGRect, ctx: CGContext) {
        ctx.setFillColor(NSColor.labelColor.cgColor)
        let barW: CGFloat = 3
        let gap: CGFloat = 1.5
        let heights: [CGFloat] = [5, 8, 11]
        for (i, h) in heights.enumerated() {
            let r = CGRect(x: rect.minX + CGFloat(i) * (barW + gap), y: rect.maxY - h, width: barW, height: h)
            ctx.addPath(CGPath(roundedRect: r, cornerWidth: 1, cornerHeight: 1, transform: nil))
            ctx.fillPath()
        }
    }

    // MARK: - 鼠标交互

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

    private func updateHover(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        let id = chip(at: point)?.id
        if id != hoveredID {
            hoveredID = id
            needsDisplay = true
            onHover?(id)
        }
    }

    override func mouseMoved(with event: NSEvent) {
        updateHover(with: event)
    }

    override func mouseEntered(with event: NSEvent) {
        updateHover(with: event)
    }

    override func mouseExited(with event: NSEvent) {
        guard hoveredID != nil else { return }
        hoveredID = nil
        needsDisplay = true
        onHover?(nil)
    }

    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        pressedIndex = chips.firstIndex { $0.rect.contains(point) }
        needsDisplay = true
    }

    override func mouseUp(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        let upIndex = chips.firstIndex { $0.rect.contains(point) }
        let pressed = pressedIndex
        pressedIndex = nil
        needsDisplay = true
        guard let upIndex, upIndex == pressed else { return }
        let chip = chips[upIndex]
        if let id = chip.id {
            onClickProvider?(id)
        } else {
            onClickEmpty?()
        }
    }

    override func rightMouseDown(with event: NSEvent) {
        onRightClick?(convert(event.locationInWindow, from: nil), self)
    }

    override func accessibilityPerformPress() -> Bool {
        if let first = chips.first(where: { $0.id != nil })?.id {
            onClickProvider?(first)
        } else {
            onClickEmpty?()
        }
        return true
    }

    override func accessibilityPerformShowMenu() -> Bool {
        onRightClick?(NSPoint(x: bounds.midX, y: bounds.midY), self)
        return true
    }
}
