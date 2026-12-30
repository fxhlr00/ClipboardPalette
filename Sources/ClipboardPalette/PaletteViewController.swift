import AppKit
import Combine
import QuartzCore
import UniformTypeIdentifiers
import ClipboardCore

final class PaletteViewController: NSViewController {
    private let model: PaletteModel
    private var cancellables = Set<AnyCancellable>()
    private var refreshScheduled = false

    private let rootView = PanelSurfaceView(frame: .zero)
    private let searchBar = SearchBarView(frame: .zero)
    private let moreButton = IconButton(
        symbolName: "ellipsis",
        pointSize: 13,
        weight: .semibold,
        tint: .secondaryLabelColor,
        hoverFill: NSColor.labelColor.withAlphaComponent(0.10),
        hoverCornerRadius: 14,
        frame: .zero
    )
    private let filterBar = FilterBarView(frame: .zero)
    private let quickReplyAddButton = IconButton(
        symbolName: "plus",
        pointSize: 13,
        weight: .bold,
        tint: .cpAccent,
        hoverFill: NSColor.cpAccent.withAlphaComponent(0.14),
        hoverCornerRadius: 14,
        frame: .zero
    )
    private let hairline = HairlineView(frame: .zero)
    private let scrollView = NSScrollView()
    private let documentView = FlippedView()
    private let emptyHint = EmptyHintView(frame: .zero)

    private var rowViews: [UUID: ClipRowView] = [:]
    private var tileViews: [UUID: ImageTileView] = [:]
    private var expandedItemIDs = Set<UUID>()
    private var orderedRowIDs: [UUID] = []
    private var orderedTileIDs: [UUID] = []
    private var rowSignature = ""

    private var lastQuery = ""
    private var lastFilter: ClipFilter = .text
    private var lastSelectedIndex = -1
    private var lastPresentationToken = -1
    private var inlineEditor: QuickReplyInlineEditorView?
    private var inlineEditingItemID: UUID?

    private let panelWidth: CGFloat = 420
    private let panelHeight: CGFloat = 560
    private let horizontalInset: CGFloat = 16
    private let rowSpacing: CGFloat = 8
    private let rowWidth: CGFloat = 388
    private let topRowY: CGFloat = 16
    private let topRowHeight: CGFloat = 38
    private let moreButtonSize: CGFloat = 28
    private let topGap: CGFloat = 6
    private let filterBarY: CGFloat = 64
    private let filterBarHeight: CGFloat = 46
    private let dividerY: CGFloat = 110
    private let galleryColumns = 2
    private let gallerySpacing: CGFloat = 10
    private let galleryTileHeight: CGFloat = 140

    // MARK: - 生命周期

    init(model: PaletteModel) {
        self.model = model
        super.init(nibName: nil, bundle: nil)
        preferredContentSize = NSSize(width: panelWidth, height: panelHeight)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func loadView() {
        rootView.frame = NSRect(x: 0, y: 0, width: panelWidth, height: panelHeight)
        rootView.autoresizingMask = []
        view = rootView

        buildInterface()
        bindModel()
        refreshAll()
    }

    override func viewDidLayout() {
        super.viewDidLayout()
        layoutInterface()
        syncDocumentHeight()
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
    }

    // MARK: - 界面搭建

    private func buildInterface() {
        searchBar.onQueryChange = { [weak self] query in
            guard let self, self.model.query != query else { return }
            self.model.query = query
        }
        searchBar.onClear = { [weak self] in
            guard let self else { return }
            self.model.query = ""
            self.model.requestSearchFocus()
        }
        filterBar.onSelect = { [weak self] filter in
            guard let self else { return }
            self.removeInlineEditorOnly()
            self.model.filter = filter
            self.view.window?.makeFirstResponder(nil)
        }
        moreButton.setAccessibilityLabel("更多")
        moreButton.toolTip = "更多"
        moreButton.onClick = { [weak self] in
            self?.showMoreMenu()
        }
        quickReplyAddButton.setAccessibilityLabel("新建快捷回复")
        quickReplyAddButton.toolTip = "新建快捷回复（⌘N）"
        quickReplyAddButton.onClick = { [weak self] in
            self?.presentQuickReplyEditorForNewItem()
        }

        scrollView.drawsBackground = false
        scrollView.hasVerticalScroller = false
        scrollView.hasHorizontalScroller = false
        scrollView.autohidesScrollers = true
        scrollView.borderType = .noBorder
        scrollView.contentView.drawsBackground = false
        scrollView.contentView.postsBoundsChangedNotifications = true
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(scrollBoundsDidChange(_:)),
            name: NSView.boundsDidChangeNotification,
            object: scrollView.contentView
        )
        scrollView.documentView = documentView
        documentView.frame = NSRect(x: 0, y: 0, width: panelWidth, height: 100)

        emptyHint.isHidden = true

        rootView.addSubview(searchBar)
        rootView.addSubview(moreButton)
        rootView.addSubview(filterBar)
        rootView.addSubview(quickReplyAddButton)
        rootView.addSubview(hairline)
        rootView.addSubview(scrollView)
        rootView.addSubview(emptyHint)
    }

    private func bindModel() {
        model.objectWillChange
            .sink { [weak self] _ in
                self?.scheduleRefresh()
            }
            .store(in: &cancellables)

        model.$focusToken
            .dropFirst()
            .sink { [weak self] _ in
                DispatchQueue.main.async {
                    self?.focusSearchField()
                }
            }
            .store(in: &cancellables)
    }

    private func scheduleRefresh() {
        guard !refreshScheduled else { return }
        refreshScheduled = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.refreshScheduled = false
            self.refreshAll()
        }
    }

    // MARK: - 布局

    private func layoutInterface() {
        let width = panelWidth
        let height = panelHeight
        let innerWidth = width - horizontalInset * 2
        let searchWidth = innerWidth - moreButtonSize - topGap
        let moreX = horizontalInset + searchWidth + topGap
        let moreY = topRowY + (topRowHeight - moreButtonSize) / 2

        searchBar.frame = NSRect(x: horizontalInset, y: topRowY, width: searchWidth, height: topRowHeight)
        moreButton.frame = NSRect(x: moreX, y: moreY, width: moreButtonSize, height: moreButtonSize)
        filterBar.frame = NSRect(x: horizontalInset, y: filterBarY, width: innerWidth, height: filterBarHeight)
        quickReplyAddButton.frame = NSRect(x: width - horizontalInset - 28, y: filterBarY + 9, width: 28, height: 28)
        hairline.frame = NSRect(x: horizontalInset, y: dividerY, width: innerWidth, height: 1)

        let listTop = dividerY + 1
        let listRect = NSRect(x: 0, y: listTop, width: width, height: max(0, height - listTop))
        scrollView.frame = listRect
        emptyHint.frame = listRect
    }

    private func syncDocumentHeight() {
        let listHeight = scrollView.contentSize.height
        let width = scrollView.contentSize.width > 0 ? scrollView.contentSize.width : panelWidth
        var contentBottom: CGFloat = 0
        if let lastID = orderedRowIDs.last, let lastRow = rowViews[lastID] {
            contentBottom = lastRow.frame.maxY + 11
        }
        if let lastID = orderedTileIDs.last, let lastTile = tileViews[lastID] {
            contentBottom = max(contentBottom, lastTile.frame.maxY + 11)
        }
        if let inlineEditor {
            contentBottom = max(contentBottom, inlineEditor.frame.maxY + 11)
        }
        let height = max(listHeight, contentBottom, 1)
        let newFrame = NSRect(x: 0, y: 0, width: max(1, width), height: height)
        if documentView.frame != newFrame {
            documentView.frame = newFrame
        }
    }

    // MARK: - 刷新

    private func refreshAll() {
        guard isViewLoaded else { return }

        let query = model.query
        let filter = model.filter
        let paused = model.isPaused
        let filtered = model.filteredItems

        searchBar.setQuery(query, showsClear: !query.isEmpty)
        moreButton.update(tint: paused ? .cpWarning : .secondaryLabelColor)

        var counts: [ClipFilter: Int] = [:]
        for itemFilter in ClipFilter.allCases {
            counts[itemFilter] = model.count(for: itemFilter)
        }
        filterBar.configure(counts: counts, selected: filter)
        quickReplyAddButton.setVisible(filter == .quickReply)
        layoutInterface()

        let presentedAgainEarly = model.presentationToken != lastPresentationToken
        if filter != .quickReply || presentedAgainEarly {
            removeInlineEditorOnly()
        }

        if filtered.isEmpty && inlineEditor == nil {
            clearRows()
            scrollView.isHidden = true
            emptyHint.isHidden = false
            configureEmptyHint(query: query, paused: paused)
            syncDocumentHeight()
        } else {
            emptyHint.isHidden = true
            scrollView.isHidden = false
            if filtered.isEmpty {
                // 列表暂无正式快捷回复但有临时卡片：只显示临时卡片。
                for row in rowViews.values { row.removeFromSuperview() }
                rowViews.removeAll()
                orderedRowIDs = []
                layoutInlineEditorInDocument(y: 10)
                rowSignature = "inline-only"
            } else {
                updateRows(with: filtered)
                updateRowSelection()
            }
            syncDocumentHeight()
        }

        let queryOrFilterChanged = query != lastQuery || filter != lastFilter
        let presentedAgain = model.presentationToken != lastPresentationToken
        if presentedAgain {
            clearRowHoverStates()
            scrollToTop()
        } else if queryOrFilterChanged {
            scrollToTop()
        } else if model.selectedIndex != lastSelectedIndex {
            scrollSelectedIntoView()
        }

        lastQuery = query
        lastFilter = filter
        lastSelectedIndex = model.selectedIndex
        lastPresentationToken = model.presentationToken
    }

    @objc private func scrollBoundsDidChange(_ notification: Notification) {
        clearRowHoverStates()
    }

    private func clearRowHoverStates() {
        for row in rowViews.values {
            row.clearHover()
        }
        for tile in tileViews.values {
            tile.clearHover()
        }
    }

    private func configureEmptyHint(query: String, paused: Bool) {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty {
            emptyHint.configure(iconName: "magnifyingglass", title: "没有匹配的记录")
            return
        }
        if model.filter == .quickReply {
            emptyHint.configure(iconName: "bookmark", title: "暂无快捷回复")
            return
        }
        if model.items.isEmpty {
            if paused {
                emptyHint.configure(iconName: "pause.circle", title: "记录已暂停")
            } else {
                emptyHint.configure(iconName: "doc.on.clipboard", title: "剪切板空闲中")
            }
            return
        }
        switch model.filter {
        case .text:
            emptyHint.configure(iconName: "text.alignleft", title: "暂无文本记录")
        case .link:
            emptyHint.configure(iconName: "link", title: "暂无链接记录")
        case .code:
            emptyHint.configure(iconName: "curlybraces", title: "暂无代码记录")
        case .image:
            emptyHint.configure(iconName: "photo", title: "暂无图片记录")
        case .quickReply:
            emptyHint.configure(iconName: "bookmark", title: "暂无快捷回复")
        }
    }

    private func clearRows() {
        for row in rowViews.values {
            row.removeFromSuperview()
        }
        for tile in tileViews.values {
            tile.removeFromSuperview()
        }
        rowViews.removeAll()
        tileViews.removeAll()
        orderedRowIDs.removeAll()
        orderedTileIDs.removeAll()
        rowSignature = ""
    }

    private func updateRows(with items: [ClipItem]) {
        let isGallery = model.filter == .image
        let inlineTag = inlineEditor == nil ? "noedit" : "edit:\(inlineEditingItemID?.uuidString ?? "new")"
        let signature = "\(isGallery ? "gallery" : "list"):\(inlineTag):" + items.map {
            "\($0.id.uuidString)|\($0.lastUsedAt.timeIntervalSinceReferenceDate)|\(expandedItemIDs.contains($0.id) ? 1 : 0)"
        }.joined(separator: ";")
        guard signature != rowSignature else { return }
        rowSignature = signature
        expandedItemIDs.formIntersection(Set(items.map(\.id)))

        for row in rowViews.values { row.removeFromSuperview() }
        for tile in tileViews.values { tile.removeFromSuperview() }
        rowViews.removeAll()
        tileViews.removeAll()
        orderedRowIDs.removeAll()
        orderedTileIDs.removeAll()

        if isGallery {
            updateGalleryTiles(with: items)
        } else {
            updateListRows(with: items)
        }
    }

    private func updateListRows(with items: [ClipItem]) {
        var y: CGFloat = 10
        var placedNewEditorAtTop = false
        if inlineEditor != nil, inlineEditingItemID == nil {
            y = layoutInlineEditorInDocument(y: y)
            placedNewEditorAtTop = true
        }
        for (index, item) in items.enumerated() {
            if inlineEditor != nil, inlineEditingItemID == item.id {
                // 编辑时原地用临时卡片替换该条正式卡片。
                y = layoutInlineEditorInDocument(y: y)
                continue
            }
            let row: ClipRowView
            if let existing = rowViews[item.id] {
                row = existing
            } else {
                row = ClipRowView(frame: .zero)
                rowViews[item.id] = row
                documentView.addSubview(row)
            }

            row.configure(
                item: item,
                isSelected: index == model.selectedIndex,
                isExpanded: expandedItemIDs.contains(item.id),
                displayIndex: index + 1,
                imageURL: model.store.imageURL(for: item),
                rowWidth: rowWidth,
                onCopy: { [weak self] item in self?.model.copy(item) },
                onOpenLink: { [weak self] item in self?.model.openLink(item) },
                onSaveCode: { [weak self] item in self?.presentSaveCodePanel(for: item) },
                onDelete: { [weak self] item in self?.model.delete(id: item.id) },
                onToggleExpand: { [weak self] id in self?.toggleExpand(id: id) }
            )
            row.onToggleQuickReply = { [weak self] item in self?.model.toggleQuickReply(item) }
            row.onEdit = { [weak self] item in self?.startInlineEditor(for: item) }
            let height = row.preferredHeight
            row.frame = NSRect(x: horizontalInset, y: y, width: rowWidth, height: height)
            y += height + rowSpacing
        }
        orderedRowIDs = items.map(\.id)

        let expectedOrder: [UUID] = items.compactMap { item in
            if inlineEditor != nil, inlineEditingItemID == item.id { return nil }
            return item.id
        }
        let currentOrder = documentView.subviews.compactMap { ($0 as? ClipRowView)?.representedID }
        if currentOrder != expectedOrder {
            for id in expectedOrder {
                guard let row = rowViews[id] else { continue }
                row.removeFromSuperview()
                documentView.addSubview(row)
            }
        }
        if inlineEditor != nil {
            if placedNewEditorAtTop {
                documentView.addSubview(inlineEditor!)
            }
            inlineEditor?.layoutSubtreeIfNeeded()
        }
    }

    private func layoutInlineEditorInDocument(y: CGFloat) -> CGFloat {
        guard let editor = inlineEditor else { return y }
        editor.frame = NSRect(x: horizontalInset, y: y, width: rowWidth, height: QuickReplyInlineEditorView.cardHeight)
        documentView.addSubview(editor)
        return editor.frame.maxY + rowSpacing
    }

    private func toggleExpand(id: UUID) {
        if expandedItemIDs.contains(id) {
            expandedItemIDs.remove(id)
        } else {
            expandedItemIDs.insert(id)
        }
        // 让本条目标保持不变，原地展开或收起，并触发高度刷新。
        rowSignature = ""
        refreshAll()
    }

    private func updateGalleryTiles(with items: [ClipItem]) {
        let innerWidth = panelWidth - horizontalInset * 2
        let tileWidth = floor((innerWidth - gallerySpacing * CGFloat(galleryColumns - 1)) / CGFloat(galleryColumns))

        for (index, item) in items.enumerated() {
            let tile = ImageTileView(frame: .zero)
            tileViews[item.id] = tile
            documentView.addSubview(tile)
            tile.configure(
                item: item,
                imageURL: model.store.imageURL(for: item),
                isSelected: index == model.selectedIndex,
                displayIndex: index + 1,
                onCopy: { [weak self] item in self?.model.copy(item) },
                onDelete: { [weak self] item in self?.model.delete(id: item.id) }
            )
            tile.onToggleQuickReply = { [weak self] item in self?.model.toggleQuickReply(item) }
            let column = index % galleryColumns
            let row = index / galleryColumns
            let x = horizontalInset + CGFloat(column) * (tileWidth + gallerySpacing)
            let y = 10 + CGFloat(row) * (galleryTileHeight + gallerySpacing)
            tile.frame = NSRect(x: x, y: y, width: tileWidth, height: galleryTileHeight)
        }
        orderedTileIDs = items.map(\.id)
    }

    private func updateRowSelection() {
        let items = model.filteredItems
        for (index, item) in items.enumerated() {
            rowViews[item.id]?.setSelected(index == model.selectedIndex)
            tileViews[item.id]?.setSelected(index == model.selectedIndex)
        }
    }

    private func scrollToTop() {
        guard !orderedRowIDs.isEmpty else { return }
        let clipView = scrollView.contentView
        let proposed = NSRect(origin: .zero, size: clipView.bounds.size)
        let origin = clipView.constrainBoundsRect(proposed).origin
        clipView.scroll(to: origin)
        scrollView.reflectScrolledClipView(clipView)
    }

    private func scrollSelectedIntoView() {
        guard !orderedRowIDs.isEmpty else { return }
        let items = model.filteredItems
        guard items.indices.contains(model.selectedIndex),
              let targetView = (rowViews[items[model.selectedIndex].id] as NSView?) ?? tileViews[items[model.selectedIndex].id] else {
            return
        }
        targetView.scrollToVisible(targetView.bounds)
        scrollView.reflectScrolledClipView(scrollView.contentView)
    }

    // MARK: - 更多菜单

    private func makeMenuItem(title: String, symbolName: String, action: Selector) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
        if let image = NSImage(systemSymbolName: symbolName, accessibilityDescription: nil) {
            image.isTemplate = true
            item.image = image
        }
        item.target = self
        return item
    }

    private func showMoreMenu() {
        let menu = NSMenu()
        menu.addItem(makeMenuItem(
            title: "新建快捷回复",
            symbolName: "plus.circle",
            action: #selector(menuNewQuickReply)
        ))
        menu.addItem(makeMenuItem(
            title: "添加当前剪贴板到快捷回复",
            symbolName: "bookmark.badge.plus",
            action: #selector(menuAddClipboardToQuickReply)
        ))
        menu.addItem(.separator())
        menu.addItem(makeMenuItem(
            title: model.isPaused ? "恢复记录" : "暂停记录",
            symbolName: model.isPaused ? "play.fill" : "pause.fill",
            action: #selector(menuTogglePause)
        ))
        menu.addItem(.separator())
        menu.addItem(makeMenuItem(
            title: "打开数据文件夹",
            symbolName: "folder",
            action: #selector(menuOpenDataFolder)
        ))
        menu.addItem(makeMenuItem(
            title: "清空历史记录…",
            symbolName: "trash",
            action: #selector(menuClearHistory)
        ))
        menu.addItem(.separator())
        menu.addItem(makeMenuItem(
            title: "退出",
            symbolName: "power",
            action: #selector(menuQuit)
        ))

        menu.popUp(
            positioning: nil,
            at: NSPoint(x: moreButton.frame.minX, y: moreButton.frame.maxY + 4),
            in: rootView
        )
    }

    @objc private func menuTogglePause() {
        model.togglePause()
    }

    @objc private func menuAddClipboardToQuickReply() {
        _ = model.addClipboardToQuickReplies()
    }

    @objc private func menuNewQuickReply() {
        presentQuickReplyEditorForNewItem()
    }

    // MARK: - 快捷回复临时卡片编辑

    func presentQuickReplyEditorForNewItem() {
        if model.filter != .quickReply { model.filter = .quickReply }
        startInlineEditor(for: nil)
    }

    func presentQuickReplyEditorForSelectedItem() {
        guard model.filter == .quickReply, let item = model.selectedItem, item.isQuickReply else { return }
        startInlineEditor(for: item)
    }

    var isInlineEditorActive: Bool {
        inlineEditor != nil
    }

    func handleInlineEditorKeyDown(_ event: NSEvent) -> NSEvent? {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        if event.keyCode == 53 { // Esc 取消临时卡片，不收起面板
            cancelInlineEditor()
            return nil
        }
        if (event.keyCode == 36 || event.keyCode == 76), flags.contains(.command) { // ⌘↩ 保存临时卡片
            inlineEditor?.performSave()
            return nil
        }
        if flags.contains(.command) {
            let chars = event.charactersIgnoringModifiers ?? ""
            // 无系统 Edit 菜单时 ⌘V 不会自动触发 paste:，在这里显式插入剪贴板文字/图片。
            if chars.lowercased() == "v" {
                if let editor = inlineEditor, editor.pasteFromClipboard() {
                    return nil
                }
            }
            // 按分类热键时收起临时卡片并直接切换分类。
            var targetFilter: ClipFilter?
            switch chars {
            case "1": targetFilter = .text
            case "2": targetFilter = .image
            case "3": targetFilter = .link
            case "4": targetFilter = .code
            case "`", "·": targetFilter = .quickReply
            default: break
            }
            if let targetFilter {
                cancelInlineEditorInternal()
                model.filter = targetFilter
                view.window?.makeFirstResponder(nil)
                return nil
            }
        }
        return event
    }

    private func startInlineEditor(for item: ClipItem?) {
        // 已有临时卡片时只把焦点交还给它，不重复叠加。
        if inlineEditor != nil {
            inlineEditor?.focusTagField()
            return
        }
        model.query = ""
        inlineEditingItemID = item?.id
        let initialParts = item.map { model.quickDrafts(for: $0) } ?? []
        let editor = QuickReplyInlineEditorView(isEditing: item != nil, tag: item?.customTagOrNil, initialParts: initialParts)
        editor.onSave = { [weak self] parts, tag in
            guard let self else { return }
            if let editingID = self.inlineEditingItemID {
                _ = self.model.updateQuickReply(id: editingID, parts: parts, tag: tag)
            } else {
                _ = self.model.createQuickReply(parts: parts, tag: tag)
            }
            self.removeInlineEditorOnly()
            self.model.filter = .quickReply
            self.view.window?.makeFirstResponder(nil)
            self.refreshAll()
        }
        editor.onCancel = { [weak self] in
            self?.cancelInlineEditor()
        }
        inlineEditor = editor
        rowSignature = ""
        refreshAll()
        view.window?.makeFirstResponder(nil)
        editor.focusTagField()
        scrollView.contentView.scroll(to: NSPoint(x: 0, y: max(0, editor.frame.minY - 6)))
        scrollView.reflectScrolledClipView(scrollView.contentView)
    }

    private func cancelInlineEditor() {
        cancelInlineEditorInternal()
        view.window?.makeFirstResponder(nil)
        refreshAll()
    }

    private func cancelInlineEditorInternal() {
        removeInlineEditorOnly()
        rowSignature = ""
    }

    private func removeInlineEditorOnly() {
        inlineEditor?.removeFromSuperview()
        inlineEditor = nil
        inlineEditingItemID = nil
        rowSignature = ""
    }

    @objc private func menuOpenDataFolder() {
        NSWorkspace.shared.open(model.store.directoryURL)
    }

    @objc private func menuClearHistory() {
        presentClearConfirmation()
    }

    @objc private func menuQuit() {
        NSApp.terminate(nil)
    }

    private func presentClearConfirmation() {
        guard let window = view.window, window.attachedSheet == nil else { return }
        let alert = NSAlert()
        alert.messageText = "清空历史记录？"
        alert.informativeText = "所有剪切板历史都会被永久删除，图片文件也会一并清理，此操作无法撤销。"
        alert.alertStyle = .warning
        alert.addButton(withTitle: "取消")
        alert.addButton(withTitle: "清空")
        alert.beginSheetModal(for: window) { [weak self] response in
            DispatchQueue.main.async {
                guard let self else { return }
                if response == .alertSecondButtonReturn {
                    self.model.clearAll()
                } else {
                    self.model.requestSearchFocus()
                }
            }
        }
    }

    // MARK: - 保存代码

    private static func contentType(for format: CodeFileFormat) -> UTType {
        UTType(filenameExtension: format.ext) ?? .plainText
    }

    /// 键盘快捷键入口：当选中条目为代码时打开保存面板。
    func presentSaveCodePanelForSelectedItem() {
        guard let item = model.selectedItem, item.kind == .code else { return }
        presentSaveCodePanel(for: item)
    }

    private func presentSaveCodePanel(for item: ClipItem) {
        guard let window = view.window, window.attachedSheet == nil, let code = item.text else { return }
        let initialFormat = CodeFileFormat.detect(from: code)
        let savePanel = NSSavePanel()
        savePanel.title = "保存代码"
        savePanel.prompt = "保存"
        savePanel.canCreateDirectories = true
        savePanel.isExtensionHidden = false
        savePanel.allowedContentTypes = [Self.contentType(for: initialFormat)]
        savePanel.nameFieldStringValue = initialFormat.defaultFileName

        let accessory = CodeFormatAccessoryView(selected: initialFormat)
        let knownExtensions = Set(CodeFileFormat.allCases.map(\.ext))
        accessory.onFormatChange = { [weak savePanel] newFormat in
            guard let savePanel else { return }
            savePanel.allowedContentTypes = [Self.contentType(for: newFormat)]
            let currentName = savePanel.nameFieldStringValue
            let nsName = currentName as NSString
            let currentExt = nsName.pathExtension.lowercased()
            let base: String
            if currentName.isEmpty {
                base = "snippet"
            } else if knownExtensions.contains(currentExt) {
                base = nsName.deletingPathExtension
            } else {
                base = currentName
            }
            savePanel.nameFieldStringValue = "\(base.isEmpty ? "snippet" : base).\(newFormat.ext)"
        }
        savePanel.accessoryView = accessory

        savePanel.beginSheetModal(for: window) { [weak self] response in
            guard response == .OK, let url = savePanel.url else { return }
            let chosenFormat = accessory.selectedFormat
            var targetURL = url
            if targetURL.pathExtension.isEmpty {
                targetURL = targetURL.appendingPathExtension(chosenFormat.ext)
            }
            do {
                try code.write(to: targetURL, atomically: true, encoding: .utf8)
            } catch {
                DispatchQueue.main.async {
                    guard let window = self?.view.window else { return }
                    let alert = NSAlert()
                    alert.messageText = "无法保存文件"
                    alert.informativeText = error.localizedDescription
                    alert.alertStyle = .warning
                    alert.addButton(withTitle: "好")
                    alert.beginSheetModal(for: window) { _ in }
                }
            }
        }
    }

    // MARK: - 焦点

    func focusSearchField() {
        guard isViewLoaded, let window = view.window else { return }
        if window.attachedSheet != nil { return }
        window.makeFirstResponder(searchBar.textField)
        if let editor = searchBar.textField.currentEditor() {
            editor.selectedRange = NSRange(location: searchBar.textField.stringValue.utf16.count, length: 0)
        }
        searchBar.syncFocusState()
    }

    var searchFieldStringValue: String {
        isViewLoaded ? searchBar.textField.stringValue : model.query
    }
}

// MARK: - 代码保存格式选择

final class CodeFormatAccessoryView: NSView {
    private let formats = CodeFileFormat.allCases
    private let popup = NSPopUpButton(frame: .zero, pullsDown: false)
    var onFormatChange: ((CodeFileFormat) -> Void)?

    init(selected: CodeFileFormat) {
        super.init(frame: NSRect(x: 0, y: 0, width: 324, height: 44))
        let label = NSTextField(labelWithString: "保存格式：")
        label.font = .systemFont(ofSize: 13)
        label.frame = NSRect(x: 4, y: 13, width: 72, height: 18)
        addSubview(label)

        popup.frame = NSRect(x: 78, y: 8, width: 236, height: 26)
        popup.addItems(withTitles: formats.map(\.menuTitle))
        if let index = formats.firstIndex(of: selected) {
            popup.selectItem(at: index)
        }
        popup.target = self
        popup.action = #selector(popupChanged)
        popup.setAccessibilityLabel("保存格式")
        addSubview(popup)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    var selectedFormat: CodeFileFormat {
        let index = popup.indexOfSelectedItem
        guard formats.indices.contains(index) else { return .plainText }
        return formats[index]
    }

    @objc private func popupChanged() {
        onFormatChange?(selectedFormat)
    }
}
