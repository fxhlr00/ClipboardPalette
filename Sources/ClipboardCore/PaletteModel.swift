import Foundation
import Combine
import AppKit

/// 连接数据仓库、剪切板监听与弹窗界面。
public final class PaletteModel: ObservableObject {
    public let store: ClipStore
    public let monitor: ClipboardMonitor
    public static let displayLimitPerKind = 5

    @Published public private(set) var items: [ClipItem] = []
    @Published public var query: String = "" {
        didSet {
            if query != oldValue { selectedIndex = 0 }
        }
    }
    @Published public var filter: ClipFilter = .text {
        didSet {
            if filter != oldValue { selectedIndex = 0 }
        }
    }
    @Published public private(set) var selectedIndex: Int = 0
    @Published public private(set) var focusToken: Int = 0
    @Published public private(set) var presentationToken: Int = 0
    @Published public var isPaused: Bool = false {
        didSet {
            guard isPaused != oldValue else { return }
            monitor.isPaused = isPaused
            onPauseChanged?(isPaused)
        }
    }

    /// 参数为 true 时表示应把焦点还给呼出弹窗之前的应用。
    public var onRequestClose: ((Bool) -> Void)?
    public var onPauseChanged: ((Bool) -> Void)?
    public var onCopySuccess: ((ClipItem) -> Void)?
    /// 复制混排快捷回复时回调片段（供分段粘贴使用）；其它复制回调 nil 以清除标记。
    public var onMixedQuickReplyCopy: (([QuickReplyDraft]?) -> Void)?

    private var cancellables = Set<AnyCancellable>()

    public init(store: ClipStore = ClipStore(), monitor: ClipboardMonitor = ClipboardMonitor()) {
        self.store = store
        self.monitor = monitor
        self.items = store.items

        store.$items
            .dropFirst()
            .sink { [weak self] newItems in
                guard let self else { return }
                let previouslySelectedID = self.selectedItem?.id
                self.items = newItems
                if let id = previouslySelectedID,
                   let newIndex = self.filteredItems.firstIndex(where: { $0.id == id }) {
                    self.selectedIndex = newIndex
                } else {
                    self.clampSelection()
                }
            }
            .store(in: &cancellables)

        monitor.onCapture = { [weak self] payload in
            self?.store.capture(payload: payload)
        }
        monitor.isPaused = isPaused
    }

    deinit {
        monitor.stop()
    }

    // MARK: - 监听控制

    public func startMonitoring() {
        monitor.start()
    }

    public func stopMonitoring() {
        monitor.stop()
    }

    public func togglePause() {
        isPaused.toggle()
        requestSearchFocus()
    }

    // MARK: - 列表与筛选

    /// 文本、链接、代码各展示最近使用的 5 条；图片展示保留期内的全部记录。
    public var filteredItems: [ClipItem] {
        let terms = ClipSearch.terms(from: query)
        let sorted = items.sorted { lhs, rhs in
            if lhs.lastUsedAt != rhs.lastUsedAt { return lhs.lastUsedAt > rhs.lastUsedAt }
            return lhs.createdAt > rhs.createdAt
        }
        let filtered = sorted.filter { item in
            guard filter.matches(item) else { return false }
            guard !terms.isEmpty else { return true }
            let haystack = item.searchableText
            return terms.allSatisfy { haystack.contains($0) }
        }
        var perKindCount: [ClipKind: Int] = [:]
        var limited: [ClipItem] = []
        limited.reserveCapacity(Self.displayLimitPerKind * ClipKind.allCases.count)
        for item in filtered {
            if filter == .quickReply || item.kind == .image {
                limited.append(item)
                continue
            }
            let count = perKindCount[item.kind, default: 0]
            guard count < Self.displayLimitPerKind else { continue }
            limited.append(item)
            perKindCount[item.kind] = count + 1
        }
        return limited
    }

    public var selectedItem: ClipItem? {
        let list = filteredItems
        guard list.indices.contains(selectedIndex) else { return nil }
        return list[selectedIndex]
    }

    public func count(for filter: ClipFilter) -> Int {
        items.reduce(0) { $0 + (filter.matches($1) ? 1 : 0) }
    }

    public func moveSelection(by delta: Int) {
        let list = filteredItems
        guard !list.isEmpty else {
            selectedIndex = 0
            return
        }
        let current = min(max(selectedIndex, 0), list.count - 1)
        selectedIndex = min(max(current + delta, 0), list.count - 1)
    }

    public func select(id: UUID) {
        if let index = filteredItems.firstIndex(where: { $0.id == id }) {
            selectedIndex = index
        }
    }

    public func clearFilters() {
        if !query.isEmpty { query = "" }
        if filter != .text { filter = .text }
        selectedIndex = 0
        requestSearchFocus()
    }

    private func clampSelection() {
        let count = filteredItems.count
        if count == 0 {
            selectedIndex = 0
        } else {
            selectedIndex = min(max(selectedIndex, 0), count - 1)
        }
    }

    // MARK: - 弹窗呈现

    public func prepareForPresentation() {
        if !query.isEmpty { query = "" }
        let newest = items.max { lhs, rhs in
            if lhs.lastUsedAt != rhs.lastUsedAt { return lhs.lastUsedAt < rhs.lastUsedAt }
            return lhs.createdAt < rhs.createdAt
        }
        let targetFilter = newest.map { $0.isQuickReply ? .quickReply : ClipFilter(kind: $0.kind) } ?? .text
        if filter != targetFilter { filter = targetFilter }
        selectedIndex = 0
        clampSelection()
        presentationToken &+= 1
    }

    public func requestSearchFocus() {
        focusToken &+= 1
    }

    // MARK: - 操作

    /// 写回系统剪切板并更新最近使用时间。默认成功后关闭弹窗并还原焦点。
    @discardableResult
    public func copy(_ item: ClipItem, closeAfter: Bool = true) -> Bool {
        guard let current = items.first(where: { $0.id == item.id }) else { return false }

        let success: Bool
        if current.isQuickReply {
            let drafts = quickDrafts(for: current)
            success = !drafts.isEmpty && monitor.writeQuickReply(parts: drafts)
        } else if current.kind == .image {
            guard let url = store.imageURL(for: current),
                  let data = try? Data(contentsOf: url) else { return false }
            success = monitor.write(imageData: data)
        } else if let text = current.text {
            success = monitor.write(text: text)
        } else {
            success = false
        }

        guard success else { return false }
        store.touch(id: current.id)
        if current.isQuickReply, draftsAreMixed(current) {
            onMixedQuickReplyCopy?(quickDrafts(for: current))
        } else {
            onMixedQuickReplyCopy?(nil)
        }
        onCopySuccess?(current)
        if let index = filteredItems.firstIndex(where: { $0.id == current.id }) {
            selectedIndex = index
        }
        if closeAfter { onRequestClose?(true) }
        return true
    }

    private func draftsAreMixed(_ item: ClipItem) -> Bool {
        var hasText = false, hasImage = false
        for part in item.resolvedQuickParts {
            if part.isImage { hasImage = true }
            else if let t = part.text, !t.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { hasText = true }
        }
        return hasText && hasImage
    }

    /// 将一条快捷回复解析为可用于剪贴板或编辑器的草稿片段（从磁盘读取图片数据）。
    public func quickDrafts(for item: ClipItem) -> [QuickReplyDraft] {
        var result: [QuickReplyDraft] = []
        for part in item.resolvedQuickParts {
            if part.isImage {
                if let name = part.imageFileName,
                   let url = store.imageURL(forFileName: name),
                   let data = try? Data(contentsOf: url) {
                    result.append(.image(data))
                }
            } else if let text = part.text, !text.isEmpty {
                result.append(.text(text))
            }
        }
        return result
    }

    @discardableResult
    public func createQuickReply(parts: [QuickReplyDraft], tag: String?) -> Bool {
        guard store.createQuickReply(parts: parts, tag: tag) != nil else { return false }
        query = ""
        filter = .quickReply
        selectedIndex = 0
        clampSelection()
        return true
    }

    @discardableResult
    public func updateQuickReply(id: UUID, parts: [QuickReplyDraft], tag: String?) -> Bool {
        let ok = store.updateQuickReply(id: id, parts: parts, tag: tag)
        clampSelection()
        return ok
    }

    public func copySelected() {
        guard let item = selectedItem else { return }
        copy(item)
    }

    /// 按序号（从 1 开始）复制当前分类列表中的条目。
    @discardableResult
    public func copy(atIndex oneBasedIndex: Int) -> Bool {
        guard oneBasedIndex >= 1 else { return false }
        let list = filteredItems
        let index = oneBasedIndex - 1
        guard list.indices.contains(index) else { return false }
        return copy(list[index])
    }

    /// 用默认浏览器打开链接条目。
    @discardableResult
    public func openLink(_ item: ClipItem) -> Bool {
        guard let current = items.first(where: { $0.id == item.id }),
              current.kind == .link,
              let url = ClipClassifier.webURL(from: current.text ?? "") else { return false }
        return NSWorkspace.shared.open(url)
    }

    public func delete(id: UUID) {
        store.delete(id: id)
        clampSelection()
        requestSearchFocus()
    }

    /// 将条目加入或移出快捷回复（手动删除才移除，永不自动清理）。
    public func toggleQuickReply(_ item: ClipItem) {
        store.setQuickReply(id: item.id, !item.isQuickReply)
        clampSelection()
    }

    /// 把当前系统剪贴板内容直接添加为快捷回复，并切换到快捷回复分类。
    @discardableResult
    public func addClipboardToQuickReplies() -> Bool {
        guard let payload = monitor.readPayload(),
              store.addQuickReply(payload: payload) != nil else { return false }
        query = ""
        filter = .quickReply
        selectedIndex = 0
        clampSelection()
        return true
    }

    public func deleteSelected() {
        guard let item = selectedItem else { return }
        delete(id: item.id)
    }

    public func clearAll() {
        store.clearAll()
        clampSelection()
        requestSearchFocus()
    }
}
