import AppKit
import QuartzCore
import ClipboardCore

final class PalettePanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var model: PaletteModel!
    private var multiPasteCoordinator: MultiStagePasteCoordinator?
    private let toastController = CopyToastController()
    private var anchorService: WindowAnchorService!
    private var chordDetector: DoubleTapCommandDetector!
    private var hotKeyManager: HotKeyManager!
    private var statusItem: NSStatusItem!
    private var panel: PalettePanel!
    private var contentController: PaletteViewController!
    private var keyMonitor: Any?
    private var previousApp: NSRunningApplication?
    private var pendingOpenFilter: ClipFilter?
    private var resignObserver: NSObjectProtocol?
    private var imageCleanupTimer: Timer?

    private let panelSize = NSSize(width: 420, height: 560)
    private let anchorInset: CGFloat = 12
    private let screenMargin: CGFloat = 8

    // MARK: - 启动与退出

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)

        anchorService = WindowAnchorService()
        model = PaletteModel()
        model.onRequestClose = { [weak self] restoreFocus in
            self?.hidePanel(restoreFocus: restoreFocus)
        }
        model.onCopySuccess = { [weak self] item in
            guard let self else { return }
            let reference = self.panel.isVisible ? self.panel.frame : nil
            let displayIndex = (self.model.filteredItems.firstIndex(where: { $0.id == item.id }) ?? 0) + 1
            let imageURL = self.model.store.imageURL(for: item)
            // 先把焦点还给之前的应用，再在原位置短暂显示这张卡片作为复制反馈。
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) { [weak self] in
                self?.toastController.showCard(
                    item: item,
                    displayIndex: displayIndex,
                    imageURL: imageURL,
                    near: reference
                )
            }
        }
        model.onPauseChanged = { [weak self] _ in
            self?.updateStatusIcon()
        }
        let coordinator = MultiStagePasteCoordinator(monitor: model.monitor)
        multiPasteCoordinator = coordinator
        model.onMixedQuickReplyCopy = { [weak coordinator] parts in
            guard let parts else {
                coordinator?.disarm()
                return
            }
            coordinator?.arm(parts: parts)
        }
        coordinator.start()
        // 引导一次系统辅助功能授权弹窗（仅未授权时弹一次）
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { [weak coordinator] in
            coordinator?.requestAccessibilityPromptIfNeeded()
        }

        contentController = PaletteViewController(model: model)
        configurePanel()
        configureStatusItem()

        resignObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didResignActiveNotification,
            object: NSApp,
            queue: .main
        ) { [weak self] _ in
            self?.handleAppResignedActive()
        }

        model.startMonitoring()
        startImageCleanupTimer()

        chordDetector = DoubleTapCommandDetector()
        chordDetector.onDoubleTap = { [weak self] in
            self?.handleChord()
        }
        chordDetector.start()

        hotKeyManager = HotKeyManager()
        _ = hotKeyManager.register { [weak self] number in
            if number == 0 {
                self?.openOrSwitchToFilter(.quickReply)
                return
            }
            guard let filter = ClipFilter.allCases.first(where: { $0.shortcutKey == "\(number)" }) else { return }
            self?.openOrSwitchToFilter(filter)
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        hotKeyManager?.unregister()
        removeKeyMonitor()
        chordDetector?.stop()
        imageCleanupTimer?.invalidate()
        imageCleanupTimer = nil
        multiPasteCoordinator?.stop()
        model?.stopMonitoring()
        if let resignObserver {
            NotificationCenter.default.removeObserver(resignObserver)
        }
    }

    private func startImageCleanupTimer() {
        model.store.cleanupExpiredImages()
        let timer = Timer(timeInterval: 60, repeats: true) { [weak self] _ in
            self?.model.store.cleanupExpiredImages()
        }
        RunLoop.main.add(timer, forMode: .common)
        imageCleanupTimer = timer
    }

    // MARK: - 浮动弹窗

    private func configurePanel() {
        panel = PalettePanel(
            contentRect: NSRect(origin: .zero, size: panelSize),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        panel.hidesOnDeactivate = false
        panel.isMovable = false
        panel.isMovableByWindowBackground = false
        panel.isReleasedWhenClosed = false
        panel.isRestorable = false
        panel.animationBehavior = .none
        panel.contentViewController = contentController
        panel.setContentSize(panelSize)
        panel.minSize = panelSize
        panel.maxSize = panelSize
    }

    private func handleChord() {
        if panel.isVisible {
            hidePanel(restoreFocus: true)
        } else {
            showPanel()
        }
    }

    /// 全局或面板内按 ⌘1～⌘4：未打开则打开并进入对应分类，已打开则切换分类。
    private func openOrSwitchToFilter(_ filter: ClipFilter) {
        if panel.isVisible {
            model.filter = filter
        } else {
            pendingOpenFilter = filter
            showPanel()
            pendingOpenFilter = nil
        }
    }

    private func togglePanel() {
        if panel.isVisible {
            hidePanel(restoreFocus: true)
        } else {
            showPanel()
        }
    }

    private func showPanel() {
        guard !panel.isVisible else { return }

        let target = anchorService.resolveTarget()
        let targetApp = target.app
        let anchor = target.frame
        let screen = bestScreen(for: anchor)
        let frame = PanelPlacement.frame(
            anchorWindow: anchor,
            screenVisibleFrame: screen.visibleFrame,
            panelSize: panelSize,
            inset: anchorInset,
            screenMargin: screenMargin
        )
        previousApp = targetApp
        model.prepareForPresentation()
        if let openFilter = pendingOpenFilter {
            model.filter = openFilter
        }
        panel.setFrame(frame, display: true)

        NSApp.activate(ignoringOtherApps: true)
        let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        panel.alphaValue = reduceMotion ? 1 : 0
        panel.makeKeyAndOrderFront(nil)
        // 打开弹窗时不自动聚焦搜索框，让窗口自身持有焦点，便于直接用方向键操作列表。
        panel.makeFirstResponder(nil)
        installKeyMonitor()

        if !reduceMotion {
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.12
                context.timingFunction = CAMediaTimingFunction(name: .easeOut)
                self.panel.animator().alphaValue = 1
            }
        }

        DispatchQueue.main.async { [weak self] in
            guard let self, self.panel.isVisible else { return }
            if !(self.panel.firstResponder is NSTextView) {
                self.panel.makeFirstResponder(nil)
            }
        }
    }

    private func hidePanel(restoreFocus: Bool) {
        guard panel.isVisible else { return }
        // 确认框等 sheet 还挂着时，不收起弹窗，避免留下无主对话框。
        if panel.attachedSheet != nil { return }
        removeKeyMonitor()
        panel.orderOut(nil)
        panel.alphaValue = 1

        let appToRestore = previousApp
        previousApp = nil
        if restoreFocus {
            NSApp.deactivate()
            if let appToRestore, !appToRestore.isTerminated {
                _ = appToRestore.activate(options: [])
            }
        }
    }

    private func handleAppResignedActive() {
        guard panel.isVisible, panel.attachedSheet == nil else { return }
        hidePanel(restoreFocus: false)
    }

    private func bestScreen(for anchor: CGRect?) -> NSScreen {
        let screens = NSScreen.screens
        let frames = screens.map(\.frame)
        if let index = PanelPlacement.bestScreenIndex(
            anchorWindow: anchor,
            screenFrames: frames,
            mouseLocation: NSEvent.mouseLocation
        ), screens.indices.contains(index) {
            return screens[index]
        }
        if let main = NSScreen.main { return main }
        return screens.first!
    }

    // MARK: - 菜单栏入口

    private func configureStatusItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        guard let button = statusItem.button else { return }
        button.target = self
        button.action = #selector(statusItemClicked(_:))
        button.sendAction(on: [.leftMouseUp, .rightMouseUp])
        updateStatusIcon()
    }

    private func updateStatusIcon() {
        guard let button = statusItem?.button, let model else { return }
        let paused = model.isPaused
        let description = paused ? "剪切板 · 记录已暂停" : "剪切板"
        let configuration = NSImage.SymbolConfiguration(pointSize: 15, weight: .medium)
        let image = NSImage(systemSymbolName: "list.clipboard.fill", accessibilityDescription: description)?
            .withSymbolConfiguration(configuration)
        image?.isTemplate = true
        button.image = image
        button.setAccessibilityLabel(description)
        button.toolTip = paused ? "剪切板 · 记录已暂停" : "剪切板"
    }

    @objc private func statusItemClicked(_ sender: Any?) {
        if NSApp.currentEvent?.type == .rightMouseUp {
            showStatusMenu()
            return
        }
        togglePanel()
    }

    private func showStatusMenu() {
        if panel.isVisible {
            hidePanel(restoreFocus: false)
        }
        let menu = NSMenu()

        let openItem = NSMenuItem(title: "打开剪切板", action: #selector(openFromMenu), keyEquivalent: "")
        openItem.target = self
        menu.addItem(openItem)
        menu.addItem(.separator())

        let pauseItem = NSMenuItem(
            title: model.isPaused ? "恢复记录" : "暂停记录",
            action: #selector(togglePauseFromMenu),
            keyEquivalent: ""
        )
        pauseItem.target = self
        menu.addItem(pauseItem)

        let folderItem = NSMenuItem(title: "打开数据文件夹", action: #selector(openFolderFromMenu), keyEquivalent: "")
        folderItem.target = self
        menu.addItem(folderItem)

        let clearItem = NSMenuItem(title: "清空历史记录…", action: #selector(clearHistoryFromMenu), keyEquivalent: "")
        clearItem.target = self
        menu.addItem(clearItem)
        menu.addItem(.separator())

        let quitItem = NSMenuItem(title: "退出", action: #selector(quitFromMenu), keyEquivalent: "q")
        quitItem.target = self
        menu.addItem(quitItem)

        guard let button = statusItem.button else { return }
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: 0), in: button)
    }

    @objc private func openFromMenu() {
        showPanel()
    }

    @objc private func togglePauseFromMenu() {
        model.togglePause()
        updateStatusIcon()
    }

    @objc private func openFolderFromMenu() {
        openDataFolder()
    }

    private func openDataFolder() {
        let directory = model.store.directoryURL
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        NSWorkspace.shared.open(directory)
    }

    @objc private func clearHistoryFromMenu() {
        let alert = NSAlert()
        alert.messageText = "清空历史记录？"
        alert.informativeText = "所有剪切板历史都会被永久删除，图片文件也会一并清理，此操作无法撤销。"
        alert.alertStyle = .warning
        alert.addButton(withTitle: "取消")
        alert.addButton(withTitle: "清空")
        if alert.runModal() == .alertSecondButtonReturn {
            model.clearAll()
        }
    }

    @objc private func quitFromMenu() {
        NSApp.terminate(nil)
    }

    // MARK: - 弹窗内键盘操作

    private func installKeyMonitor() {
        removeKeyMonitor()
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self else { return event }
            return self.handleKeyDown(event)
        }
    }

    private func removeKeyMonitor() {
        if let keyMonitor {
            NSEvent.removeMonitor(keyMonitor)
            self.keyMonitor = nil
        }
    }

    private func handleKeyDown(_ event: NSEvent) -> NSEvent? {
        guard panel.isVisible, event.window === panel else { return event }

        if NSApp.modalWindow != nil || panel.attachedSheet != nil {
            return event
        }
        if contentController.isInlineEditorActive {
            return contentController.handleInlineEditorKeyDown(event)
        }

        if let editor = panel.firstResponder as? NSTextView, editor.hasMarkedText() {
            return event
        }

        var flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        flags.subtract([.capsLock, .function, .numericPad])
        let characters = event.charactersIgnoringModifiers?.lowercased() ?? ""

        if flags == [.command] {
            if event.keyCode == 50 || characters == "`" || characters == "·" {
                model.filter = .quickReply
                panel.makeFirstResponder(nil)
                return nil
            }
            if model.filter == .quickReply, characters == "n" {
                contentController.presentQuickReplyEditorForNewItem()
                return nil
            }
            if model.filter == .quickReply, characters == "e" {
                contentController.presentQuickReplyEditorForSelectedItem()
                return nil
            }
            if let filter = ClipFilter(shortcutKey: characters) {
                model.filter = filter
                panel.makeFirstResponder(nil)
                return nil
            }
            if event.keyCode == 1 || characters == "s" {
                contentController.presentSaveCodePanelForSelectedItem()
                return nil
            }
            if event.keyCode == 51 || event.keyCode == 117 {
                model.deleteSelected()
                return nil
            }
        }

        if flags.isEmpty {
            if event.keyCode == 49 { // 空格
                let text = contentController.searchFieldStringValue
                if text.isEmpty {
                    // 文本框无内容时：空格切换搜索框聚焦 / 失焦。
                    if panel.firstResponder is NSTextView {
                        panel.makeFirstResponder(nil)
                    } else {
                        contentController.focusSearchField()
                    }
                    return nil
                }
                // 文本框有内容：交还给输入框正常输入空格。
                return event
            }
            // 搜索框未聚焦（也未在输入法组词）时，直接按数字键 1～9 复制对应序号的条目。
            if !(panel.firstResponder is NSTextView), let oneBased = digitForKeyDown(event) {
                if model.copy(atIndex: oneBased) {
                    return nil
                }
            }
            switch event.keyCode {
            case 125:
                model.moveSelection(by: 1)
                return nil
            case 126:
                model.moveSelection(by: -1)
                return nil
            case 36, 76:
                model.copySelected()
                return nil
            case 53:
                if !model.query.isEmpty {
                    model.query = ""
                } else {
                    hidePanel(restoreFocus: true)
                }
                return nil
            default:
                break
            }
        }

        return event
    }

    private func digitForKeyDown(_ event: NSEvent) -> Int? {
        switch event.keyCode {
        case 18: return 1
        case 19: return 2
        case 20: return 3
        case 21: return 4
        case 23: return 5
        case 22: return 6
        case 26: return 7
        case 28: return 8
        case 25: return 9
        default:
            if let text = event.charactersIgnoringModifiers, let n = Int(text), (1...9).contains(n) {
                return n
            }
            return nil
        }
    }
}
