import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct SettingsView: View {
    @ObservedObject var center: QuotaCenter
    @State private var editorTarget: ProviderEditorTarget?
    @State private var pendingDelete: ProviderConfig?
    @State private var importNotice: String?
    @State private var importNoticeIsError = false
    @State private var draggingProviderID: UUID?
    @State private var dropTargetID: UUID?
    @State private var dropAfter = false
    @State private var justMovedProviderID: UUID?
    @State private var dragWatcher = DragWatcher()
    @State private var importSelection: ImportSelectionRequest?

    var body: some View {
        Form {
            Section {
                Picker(
                    "菜单栏布局",
                    selection: Binding(
                        get: { center.config.layoutMode },
                        set: { center.setLayoutMode($0) }
                    )
                ) {
                    ForEach(MenuBarLayout.allCases) { layout in
                        Text(layout.title).tag(layout)
                    }
                }
                .pickerStyle(.segmented)

                if center.config.layoutMode == .merged {
                    if center.visibleProviders.isEmpty {
                        Text("请先在下方勾选至少一个供应商，合并布局会在菜单栏显示默认供应商。")
                            .font(.caption)
                            .foregroundStyle(.orange)
                            .fixedSize(horizontal: false, vertical: true)
                    } else {
                        Picker(
                            "默认供应商",
                            selection: Binding(
                                get: { center.resolvedDefaultProviderID ?? center.visibleProviders[0].id },
                                set: { center.setDefaultProvider($0) }
                            )
                        ) {
                            ForEach(center.visibleProviders) { provider in
                                Text(provider.name).tag(provider.id)
                            }
                        }
                        .pickerStyle(.menu)
                    }
                }

                Picker(
                    "菜单栏显示",
                    selection: Binding(
                        get: { center.config.displayMode },
                        set: { center.setDisplayMode($0) }
                    )
                ) {
                    ForEach(DisplayMode.allCases) { mode in
                        Text(mode.title).tag(mode)
                    }
                }
                .pickerStyle(.segmented)

                Picker(
                    "百分比窗口",
                    selection: Binding(
                        get: { center.config.barWindow },
                        set: { center.setBarWindow($0) }
                    )
                ) {
                    ForEach(BarWindowSelection.allCases) { selection in
                        Text(selection.title).tag(selection)
                    }
                }
                .pickerStyle(.menu)

                Text("分开：菜单栏并排显示所有已勾选的供应商，悬停查看单个详情。合并：菜单栏只显示默认供应商，点击展开查看所有已勾选供应商的完整用量。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                Text("「菜单栏显示」决定显示已用还是剩余；「百分比窗口」决定按 5 小时 / 周 / 月哪个额度计算（默认按最接近用尽的窗口）。按量计费供应商（如 DeepSeek）始终直接显示余额，不受这些设置影响；没有所选窗口的供应商会回退到最接近用尽的窗口。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            } header: {
                Text("显示方式")
            }

            Section {
                Picker(
                    "自动刷新",
                    selection: Binding(
                        get: { center.config.refreshMinutes },
                        set: { center.setRefreshMinutes($0) }
                    )
                ) {
                    ForEach(AppConfig.refreshOptions, id: \.self) { minutes in
                        Text(minutes >= 60 ? "\(minutes / 60) 小时" : "\(minutes) 分钟").tag(minutes)
                    }
                }
                .pickerStyle(.menu)

                Text("仅在菜单栏中显示的供应商会定时刷新；请求失败后保留上次成功数据并自动退避（10 分钟起）。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            } header: {
                Text("数据刷新")
            }

            Section {
                if center.config.providers.isEmpty {
                    VStack(alignment: .leading, spacing: 5) {
                        Text("还没有配置供应商")
                            .font(.system(size: 13, weight: .medium))
                        Text("支持 DeepSeek（余额）、MiniMax、智谱 GLM Coding Plan、OpenCode Go。")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .padding(.vertical, 4)
                } else {
                    ForEach(center.config.providers) { provider in
                        let isDragging = draggingProviderID == provider.id
                        let dropEdge: ProviderRow.DropEdge? = (dropTargetID == provider.id && !isDragging)
                            ? (dropAfter ? .bottom : .top) : nil
                        ProviderRow(
                            provider: provider,
                            isDragging: isDragging,
                            isHighlighted: justMovedProviderID == provider.id,
                            dropEdge: dropEdge,
                            onToggle: { center.setShowInBar(provider.id, $0) },
                            onEdit: { editorTarget = ProviderEditorTarget(existing: provider) },
                            onDelete: { pendingDelete = provider }
                        )
                        .frame(height: 44)
                        .contentShape(Rectangle())
                        .onDrag {
                            beginDrag(provider.id)
                            return NSItemProvider(object: provider.id.uuidString as NSString)
                        } preview: {
                            ProviderDragPreview(provider: provider)
                        }
                        .onDrop(of: [UTType.text], delegate: ProviderDropDelegate(
                            targetID: provider.id,
                            draggingID: $draggingProviderID,
                            dropTargetID: $dropTargetID,
                            dropAfter: $dropAfter,
                            rowHeight: 44,
                            onDrop: { dragged, target, after in
                                withAnimation(.spring(response: 0.32, dampingFraction: 0.86)) {
                                    center.moveProvider(dragged, to: target, after: after)
                                }
                                justMovedProviderID = dragged
                                DispatchQueue.main.asyncAfter(deadline: .now() + 0.65) {
                                    if justMovedProviderID == dragged {
                                        justMovedProviderID = nil
                                    }
                                }
                                endDrag()
                            }
                        ))
                        .animation(.spring(response: 0.32, dampingFraction: 0.86), value: center.config.providers.map(\.id))
                    }
                }

                HStack(spacing: 10) {
                    Menu {
                        ForEach(AdapterKind.allCases) { adapter in
                            Button(adapter.displayName) {
                                editorTarget = ProviderEditorTarget(adapter: adapter)
                            }
                        }
                    } label: {
                        Label("添加供应商", systemImage: "plus")
                    }
                    .menuStyle(.borderlessButton)
                    .fixedSize()

                    if !availableImportSources.isEmpty {
                        Menu {
                            ForEach(availableImportSources) { source in
                                Button("从 \(source.name) 导入") {
                                    requestImport(from: source)
                                }
                            }
                        } label: {
                            Label("从客户端导入", systemImage: "square.and.arrow.down")
                        }
                        .menuStyle(.borderlessButton)
                        .fixedSize()
                        .help("从本机 ZCode / WorkBuddy / Claude Code / MiniMax Agent 的配置读取供应商与 API Key")
                    }

                    Spacer()
                }
                .padding(.top, 2)

                if let importNotice {
                    Text(importNotice)
                        .font(.caption)
                        .foregroundStyle(importNoticeIsError ? Color.red : Color.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Text("勾选的供应商：分开布局下逐个显示在菜单栏；合并布局下会出现在展开面板中（默认供应商也需勾选）。按住拖动供应商行可调整顺序（拖动时显示浮起预览与蓝色落点线）。名称、API Key 与 API URL 全部只保存在本机。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            } header: {
                Text("供应商")
            }

            Section {
                Toggle(
                    "开机自动启动",
                    isOn: Binding(
                        get: { center.launchAtLogin },
                        set: { center.setLaunchAtLogin($0) }
                    )
                )
                if let error = center.launchAtLoginError {
                    Text("设置失败：\(error)")
                        .font(.caption)
                        .foregroundStyle(.red)
                        .fixedSize(horizontal: false, vertical: true)
                }

                HStack {
                    Text("版本")
                    Spacer()
                    Text(AppInfo.version)
                        .foregroundStyle(.secondary)
                }
            } header: {
                Text("通用")
            }

            Section {
                StorageLocationRow(
                    title: "数据目录",
                    path: displayPath(AppPaths.supportDir),
                    hint: "权限 0700；配置与用量缓存的存放目录"
                ) {
                    AppPaths.ensureDirectory()
                    NSWorkspace.shared.open(AppPaths.supportDir)
                }
                StorageLocationRow(
                    title: "配置文件 config.json",
                    path: displayPath(AppPaths.configURL),
                    hint: "供应商、API Key（明文，文件权限 0600）、布局、显示方式、百分比窗口、刷新间隔"
                ) {
                    openStorageFile(AppPaths.configURL)
                }
                StorageLocationRow(
                    title: "用量缓存 cache.json",
                    path: displayPath(AppPaths.cacheURL),
                    hint: "最近一次用量快照（不含 API Key，文件权限 0600），用于启动时立即显示与失败兜底"
                ) {
                    openStorageFile(AppPaths.cacheURL)
                }

                Text("所有数据只保存在本机上述文件中，不上传，也不写入其它位置。点击任意一行即可打开。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            } header: {
                Text("数据存储")
            }
        }
        .formStyle(.grouped)
        .frame(minWidth: 580, minHeight: 520)
        .onDisappear { endDrag() }
        .sheet(item: $editorTarget) { target in
            ProviderEditorView(center: center, target: target)
        }
        .sheet(item: $importSelection) { request in
            ImportSelectionView(center: center, source: request.source, candidates: request.candidates) { added in
                if added > 0 {
                    importNoticeIsError = false
                    importNotice = "已从 \(request.source.name) 导入 \(added) 个供应商（同类型默认勾选一个，可在上方调整）。"
                } else {
                    importNoticeIsError = true
                    importNotice = "所选供应商都已存在，无需重复导入。"
                }
            }
        }
        .alert(
            "删除供应商？",
            isPresented: Binding(
                get: { pendingDelete != nil },
                set: { if !$0 { pendingDelete = nil } }
            ),
            presenting: pendingDelete
        ) { provider in
            Button("删除", role: .destructive) {
                center.deleteProvider(provider.id)
                pendingDelete = nil
            }
            Button("取消", role: .cancel) {
                pendingDelete = nil
            }
        } message: { provider in
            Text("将删除「\(provider.name)」及其本机保存的 API Key 与用量快照。")
        }
    }

    private func displayPath(_ url: URL) -> String {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let path = url.path
        if path == home { return "~" }
        if path.hasPrefix(home + "/") { return "~" + path.dropFirst(home.count) }
        return path
    }

    private func openStorageFile(_ url: URL) {
        if FileManager.default.fileExists(atPath: url.path) {
            NSWorkspace.shared.open(url)
        } else {
            AppPaths.ensureDirectory()
            NSWorkspace.shared.open(AppPaths.supportDir)
        }
    }

    private var availableImportSources: [ImportSource] {
        ClientImporter.availableSources()
    }

    private func beginDrag(_ id: UUID) {
        draggingProviderID = id
        dropTargetID = nil
        dropAfter = false
        // 兜底：拖到列表外松手时 onDrop 不会被调用，鼠标松开后自动清理拖拽状态
        dragWatcher.start { [draggingProviderID] in
            // 仅当仍是同一次拖拽时清理
            if self.draggingProviderID == draggingProviderID {
                self.endDrag()
            }
        }
    }

    private func endDrag() {
        dragWatcher.stop()
        draggingProviderID = nil
        dropTargetID = nil
        dropAfter = false
    }

    private func requestImport(from source: ImportSource) {
        let candidates = ClientImporter.providers(for: source)
        guard !candidates.isEmpty else {
            importNoticeIsError = true
            importNotice = "\(source.name) 中没有找到可导入的受支持供应商（DeepSeek / MiniMax / 智谱 / OpenCode）。"
            return
        }
        importSelection = ImportSelectionRequest(source: source, candidates: candidates)
    }
}

private struct StorageLocationRow: View {
    let title: String
    let path: String
    let hint: String
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(alignment: .center, spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(.primary)
                    Text(path)
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Text(hint)
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 8)
                HStack(spacing: 4) {
                    Image(systemName: "folder")
                        .font(.system(size: 11, weight: .medium))
                    Text("打开")
                        .font(.system(size: 12, weight: .medium))
                }
                .foregroundStyle(Color.accentColor)
            }
            .padding(.vertical, 5)
            .padding(.horizontal, 6)
            .background(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(Color.primary.opacity(hovering ? 0.06 : 0))
            )
            .contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help("点击打开 \(path)")
    }
}

private struct ProviderRow: View {
    enum DropEdge: Equatable {
        case top
        case bottom
    }

    let provider: ProviderConfig
    var isDragging = false
    var isHighlighted = false
    var dropEdge: DropEdge?
    let onToggle: (Bool) -> Void
    let onEdit: () -> Void
    let onDelete: () -> Void

    @State private var hoveringHandle = false
    @State private var hoveringEdit = false
    @State private var hoveringDelete = false

    var body: some View {
        HStack(spacing: 10) {
            Toggle("", isOn: Binding(get: { provider.showInBar }, set: onToggle))
                .labelsHidden()
                .toggleStyle(.checkbox)
                .help(provider.showInBar ? "在菜单栏显示（点击隐藏）" : "在菜单栏隐藏（点击显示）")

            Circle()
                .fill(provider.showInBar ? Color.accentColor : Color.secondary.opacity(0.4))
                .frame(width: 8, height: 8)

            VStack(alignment: .leading, spacing: 2) {
                Text(provider.name)
                    .font(.system(size: 13, weight: .medium))
                    .lineLimit(1)
                HStack(spacing: 6) {
                    Text(provider.adapter.displayName)
                    if provider.hasKey {
                        Text(provider.maskedKey)
                    } else {
                        Text("未配置 Key").foregroundStyle(.orange)
                    }
                }
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .lineLimit(1)
            }

            Spacer(minLength: 8)

            HStack(spacing: 6) {
                // 拖拽抓手
                Image(systemName: "line.3.horizontal")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(handleForeground)
                    .frame(width: 32, height: 32)
                    .background(actionBackground(hovering: hoveringHandle))
                    .contentShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                    .onHover { inside in
                        guard hoveringHandle != inside else { return }
                        hoveringHandle = inside
                        if inside {
                            NSCursor.openHand.push()
                        } else {
                            NSCursor.pop()
                        }
                    }
                    .animation(.easeOut(duration: 0.12), value: hoveringHandle)
                    .help("按住拖动调整顺序")

                // 编辑按钮
                Button(action: onEdit) {
                    Text("编辑")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(hoveringEdit ? Color.primary : Color.secondary)
                        .frame(height: 32)
                        .padding(.horizontal, 10)
                        .background(actionBackground(hovering: hoveringEdit))
                        .contentShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                        .animation(.easeOut(duration: 0.12), value: hoveringEdit)
                }
                .buttonStyle(.plain)
                .onHover { hoveringEdit = $0 }
                .help("编辑供应商")

                // 删除按钮
                Button(action: onDelete) {
                    Image(systemName: "trash")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(hoveringDelete ? Color.primary : Color.secondary)
                        .frame(width: 32, height: 32)
                        .background(actionBackground(hovering: hoveringDelete))
                        .contentShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                        .animation(.easeOut(duration: 0.12), value: hoveringDelete)
                }
                .buttonStyle(.plain)
                .onHover { hoveringDelete = $0 }
                .help("删除")
            }
        }
        .padding(.horizontal, 4)
        .frame(height: 44)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(rowBackground)
                .animation(.easeOut(duration: 0.25), value: isHighlighted)
        )
        .overlay {
            if isDragging {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(Color.accentColor.opacity(0.5), style: StrokeStyle(lineWidth: 1.2, dash: [5, 4]))
            }
        }
        .opacity(isDragging ? 0.42 : 1)
        .animation(.easeInOut(duration: 0.14), value: isDragging)
        .animation(.easeInOut(duration: 0.12), value: dropEdge)
        .overlay(alignment: .top) {
            if dropEdge == .top {
                dropLine.offset(y: -1.5)
            }
        }
        .overlay(alignment: .bottom) {
            if dropEdge == .bottom {
                dropLine.offset(y: 1.5)
            }
        }
    }

    private func actionBackground(hovering: Bool) -> some View {
        RoundedRectangle(cornerRadius: 7, style: .continuous)
            .fill(hovering ? Color.accentColor.opacity(0.2) : Color.primary.opacity(0.05))
            .animation(.easeOut(duration: 0.12), value: hovering)
    }

    private var handleForeground: Color {
        if isDragging { return Color.accentColor }
        return hoveringHandle ? Color.primary : Color.secondary
    }

    private var rowBackground: Color {
        if isDragging { return Color.accentColor.opacity(0.09) }
        if isHighlighted { return Color.accentColor.opacity(0.17) }
        return Color.clear
    }

    private var dropLine: some View {
        HStack(spacing: 0) {
            Circle()
                .fill(Color.accentColor)
                .frame(width: 6, height: 6)
            Capsule()
                .fill(Color.accentColor)
                .frame(maxWidth: .infinity)
                .frame(height: 3)
        }
        .padding(.horizontal, 4)
        .shadow(color: Color.accentColor.opacity(0.4), radius: 2, x: 0, y: 0)
        .transition(.opacity)
    }
}

/// 拖拽时跟随鼠标的浮起预览
private struct ProviderDragPreview: View {
    let provider: ProviderConfig

    var body: some View {
        HStack(spacing: 8) {
            Circle()
                .fill(Color.accentColor)
                .frame(width: 8, height: 8)
            VStack(alignment: .leading, spacing: 1) {
                Text(provider.name)
                    .font(.system(size: 13, weight: .semibold))
                    .lineLimit(1)
                Text(provider.adapter.displayName)
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 14)
            Image(systemName: "line.3.horizontal")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 12)
        .frame(width: 250, height: 42, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(Color(nsColor: .controlBackgroundColor))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .strokeBorder(Color.accentColor.opacity(0.7), lineWidth: 1.2)
        )
        .shadow(color: Color.black.opacity(0.28), radius: 12, x: 0, y: 6)
    }
}

private struct ProviderDropDelegate: DropDelegate {
    let targetID: UUID
    @Binding var draggingID: UUID?
    @Binding var dropTargetID: UUID?
    @Binding var dropAfter: Bool
    let rowHeight: CGFloat
    let onDrop: (UUID, UUID, Bool) -> Void

    func validateDrop(info: DropInfo) -> Bool {
        guard let draggingID else { return false }
        return draggingID != targetID
    }

    func dropEntered(info: DropInfo) {
        updateDropPosition(info)
    }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        guard let draggingID, draggingID != targetID else {
            return DropProposal(operation: .forbidden)
        }
        updateDropPosition(info)
        return DropProposal(operation: .move)
    }

    func dropExited(info: DropInfo) {
        if dropTargetID == targetID {
            dropTargetID = nil
        }
    }

    func performDrop(info: DropInfo) -> Bool {
        guard let draggingID, draggingID != targetID else { return false }
        let after = info.location.y > rowHeight / 2
        onDrop(draggingID, targetID, after)
        return true
    }

    private func updateDropPosition(_ info: DropInfo) {
        guard let draggingID, draggingID != targetID else { return }
        dropTargetID = targetID
        dropAfter = info.location.y > rowHeight / 2
    }
}

/// 轮询鼠标按键状态：用于拖拽取消 / 拖出列表松手时清理视觉状态（onDrop 不会被调用）
final class DragWatcher {
    private var timer: Timer?

    func start(onRelease: @escaping () -> Void) {
        stop()
        var releasedAt: Date?
        let timer = Timer(timeInterval: 0.08, repeats: true) { t in
            DispatchQueue.main.async {
                if NSEvent.pressedMouseButtons == 0 {
                    if releasedAt == nil {
                        releasedAt = Date()
                    } else if let releasedAt, Date().timeIntervalSince(releasedAt) > 0.35 {
                        t.invalidate()
                        onRelease()
                    }
                } else {
                    releasedAt = nil
                }
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    func stop() {
        timer?.invalidate()
        timer = nil
    }

    deinit {
        timer?.invalidate()
    }
}

struct ImportSelectionRequest: Identifiable {
    let id = UUID()
    let source: ImportSource
    let candidates: [ProviderConfig]
}

/// 导入供应商时的选择列表：只导入用户勾选的条目，已存在的置灰不可选
struct ImportSelectionView: View {
    @ObservedObject var center: QuotaCenter
    let source: ImportSource
    let candidates: [ProviderConfig]
    let onImported: (Int) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var selectedIDs: Set<UUID> = []

    private var existingSignatures: Set<String> {
        Set(center.config.providers.map { "\($0.adapter.rawValue)|\($0.apiKey)" })
    }

    private func isExisting(_ provider: ProviderConfig) -> Bool {
        existingSignatures.contains("\(provider.adapter.rawValue)|\(provider.apiKey)")
    }

    private var selectableIDs: [UUID] {
        candidates.filter { !isExisting($0) }.map(\.id)
    }

    private var allSelected: Bool {
        !selectableIDs.isEmpty && selectableIDs.allSatisfy { selectedIDs.contains($0) }
    }

    private func toggleSelection(_ provider: ProviderConfig) {
        if selectedIDs.contains(provider.id) {
            selectedIDs.remove(provider.id)
        } else {
            selectedIDs.insert(provider.id)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 4) {
                Text("从 \(source.name) 导入")
                    .font(.system(size: 15, weight: .semibold))
                Text("勾选要导入的供应商（已存在的会自动跳过，仅导入所选条目）")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 20)
            .padding(.top, 18)
            .padding(.bottom, 12)

            Divider()

            ScrollView {
                VStack(spacing: 4) {
                    ForEach(candidates) { provider in
                        ImportCandidateRow(
                            provider: provider,
                            existing: isExisting(provider),
                            isSelected: selectedIDs.contains(provider.id)
                        ) {
                            toggleSelection(provider)
                        }
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
            }
            .frame(height: min(max(CGFloat(candidates.count) * 46 + 16, 90), 300))

            Divider()

            HStack(spacing: 10) {
                Button(allSelected ? "取消全选" : "全选可导入项") {
                    if allSelected {
                        selectedIDs.removeAll()
                    } else {
                        selectedIDs = Set(selectableIDs)
                    }
                }
                .controlSize(.small)
                .disabled(selectableIDs.isEmpty)

                Spacer()

                Button("取消") {
                    dismiss()
                }
                .keyboardShortcut(.cancelAction)

                Button("导入所选\(selectedIDs.isEmpty ? "" : "（\(selectedIDs.count)）")") {
                    let selected = candidates.filter { selectedIDs.contains($0.id) }
                    let outcome = center.importProviders(selected)
                    onImported(outcome.added)
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
                .buttonStyle(.borderedProminent)
                .disabled(selectedIDs.isEmpty)
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 12)
        }
        .frame(width: 520)
    }
}

private struct ImportCandidateRow: View {
    let provider: ProviderConfig
    let existing: Bool
    let isSelected: Bool
    let onToggle: () -> Void

    @State private var hovering = false

    var body: some View {
        Button(action: onToggle) {
            HStack(alignment: .center, spacing: 10) {
                Toggle("", isOn: .constant(isSelected))
                    .labelsHidden()
                    .toggleStyle(.checkbox)
                    .allowsHitTesting(false)

                Circle()
                    .fill(existing ? Color.secondary.opacity(0.35) : (isSelected ? Color.accentColor : Color.secondary.opacity(0.6)))
                    .frame(width: 8, height: 8)

                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(provider.name)
                            .font(.system(size: 13, weight: .medium))
                            .lineLimit(1)
                        if existing {
                            Text("已存在")
                                .font(.system(size: 10, weight: .medium))
                                .foregroundStyle(.secondary)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 1)
                                .background(Capsule().fill(Color.primary.opacity(0.08)))
                        }
                    }
                    HStack(spacing: 6) {
                        Text(provider.adapter.displayName)
                        Text(provider.maskedKey)
                        Text(provider.resolvedBaseURL)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                }
                Spacer(minLength: 8)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(rowBackground)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(existing)
        .opacity(existing ? 0.55 : 1)
        .onHover { hovering = $0 }
        .animation(.easeOut(duration: 0.12), value: isSelected)
        .animation(.easeOut(duration: 0.1), value: hovering)
        .help(existing ? "该供应商已在列表中" : (isSelected ? "点击取消选择" : "点击选择"))
    }

    private var rowBackground: Color {
        if isSelected { return Color.accentColor.opacity(0.13) }
        if hovering && !existing { return Color.primary.opacity(0.06) }
        return Color.clear
    }
}

struct ProviderEditorTarget: Identifiable {
    let id = UUID()
    let existing: ProviderConfig?
    let adapter: AdapterKind

    init(adapter: AdapterKind) {
        self.existing = nil
        self.adapter = adapter
    }

    init(existing: ProviderConfig) {
        self.existing = existing
        self.adapter = existing.adapter
    }
}

struct ProviderEditorView: View {
    @ObservedObject var center: QuotaCenter
    let target: ProviderEditorTarget
    @Environment(\.dismiss) private var dismiss

    @State private var adapter: AdapterKind
    @State private var lastAdapter: AdapterKind
    @State private var name: String
    @State private var apiKey: String
    @State private var baseURL: String
    @State private var showInBar: Bool
    @State private var revealKey = false
    @State private var validationError: String?

    init(center: QuotaCenter, target: ProviderEditorTarget) {
        self.center = center
        self.target = target
        if let existing = target.existing {
            _adapter = State(initialValue: existing.adapter)
            _lastAdapter = State(initialValue: existing.adapter)
            _name = State(initialValue: existing.name)
            _apiKey = State(initialValue: existing.apiKey)
            _baseURL = State(initialValue: existing.baseURL)
            _showInBar = State(initialValue: existing.showInBar)
        } else {
            _adapter = State(initialValue: target.adapter)
            _lastAdapter = State(initialValue: target.adapter)
            _name = State(initialValue: target.adapter.defaultName)
            _apiKey = State(initialValue: "")
            _baseURL = State(initialValue: target.adapter.defaultBaseURL)
            _showInBar = State(initialValue: true)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(target.existing == nil ? "添加供应商" : "编辑供应商")
                .font(.system(size: 15, weight: .semibold))

            field("类型") {
                Picker("", selection: $adapter) {
                    ForEach(AdapterKind.allCases) { kind in
                        Text(kind.displayName).tag(kind)
                    }
                }
                .labelsHidden()
                .pickerStyle(.menu)
                .frame(maxWidth: 220, alignment: .leading)
            }

            field("显示名称") {
                TextField("例如 MiniMax", text: $name)
                    .textFieldStyle(.roundedBorder)
                Text("显示在菜单栏与信息框中，建议保持简短。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            field("API Key") {
                HStack(spacing: 6) {
                    if revealKey {
                        TextField("sk-...", text: $apiKey)
                            .textFieldStyle(.roundedBorder)
                    } else {
                        SecureField("sk-...", text: $apiKey)
                            .textFieldStyle(.roundedBorder)
                    }
                    Button {
                        revealKey.toggle()
                    } label: {
                        Image(systemName: revealKey ? "eye.slash" : "eye")
                    }
                    .buttonStyle(.borderless)
                    .help(revealKey ? "隐藏 API Key" : "显示完整 API Key")
                }
                Text(adapter.keyHint)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            field("API URL") {
                TextField(adapter.defaultBaseURL, text: $baseURL)
                    .textFieldStyle(.roundedBorder)
                Text(adapter.baseURLHint)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Toggle("在菜单栏显示", isOn: $showInBar)

            Text(adapter.endpointHint)
                .font(.caption)
                .foregroundStyle(.tertiary)

            if let validationError {
                Text(validationError)
                    .font(.caption)
                    .foregroundStyle(.red)
            }

            HStack {
                Spacer()
                Button("取消") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("保存") { save() }
                    .keyboardShortcut(.defaultAction)
                    .buttonStyle(.borderedProminent)
            }
            .padding(.top, 2)
        }
        .padding(22)
        .frame(width: 480)
        .onChange(of: adapter) { newValue in
            let old = lastAdapter
            let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmedName.isEmpty || trimmedName == old.defaultName {
                name = newValue.defaultName
            }
            let trimmedBase = baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmedBase.isEmpty || trimmedBase == old.defaultBaseURL {
                baseURL = newValue.defaultBaseURL
            }
            lastAdapter = newValue
            validationError = nil
        }
    }

    @ViewBuilder
    private func field<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title)
                .font(.system(size: 12, weight: .medium))
            content()
        }
    }

    private func save() {
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedKey = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedBase = baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedName.isEmpty else {
            validationError = "请填写显示名称"
            return
        }
        let provider = ProviderConfig(
            id: target.existing?.id ?? UUID(),
            name: trimmedName,
            adapter: adapter,
            apiKey: trimmedKey,
            baseURL: trimmedBase.isEmpty ? adapter.defaultBaseURL : trimmedBase,
            showInBar: showInBar
        )
        if target.existing == nil {
            center.addProvider(provider)
        } else {
            center.updateProvider(provider)
        }
        dismiss()
    }
}
