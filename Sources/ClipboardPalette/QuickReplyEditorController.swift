import AppKit
import ClipboardCore

// MARK: - 临时卡片内的自定义控件（不使用系统 bevel/光晕/按钮样式）

/// 与主面板搜索框风格一致的圆角输入容器：浅灰底 + 细描边，聚焦时主题蓝细描边。
private final class EditorInputBox: FlippedView {
    private(set) var isFocused = false

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func setFocused(_ focused: Bool) {
        guard isFocused != focused else { return }
        isFocused = focused
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        let path = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.7, dy: 0.7), xRadius: 9, yRadius: 9)
        NSColor.cpChipFill.setFill()
        path.fill()

        let borderColor = isFocused
            ? NSColor.cpAccent.withAlphaComponent(0.65)
            : NSColor.labelColor.withAlphaComponent(0.10)
        borderColor.setStroke()
        path.lineWidth = isFocused ? 1.3 : 0.9
        path.stroke()
    }
}

/// 垂直居中的无边框输入框 cell（y 偏移经真实截图墨迹中心校准）。
private final class EditorTextFieldCell: NSTextFieldCell {
    // 纯平移矩形保持宽高不变，绘制文字与光标的偏移量严格等于平移量。
    private let verticalShift: CGFloat = 3.35

    private func shiftedRect(_ bounds: NSRect) -> NSRect {
        var r = bounds
        r.origin.y += verticalShift
        return r
    }

    override func drawInterior(withFrame cellFrame: NSRect, in controlView: NSView) {
        super.drawInterior(withFrame: shiftedRect(cellFrame), in: controlView)
    }

    override func edit(withFrame rect: NSRect, in controlView: NSView, editor textObj: NSText, delegate: Any?, event: NSEvent?) {
        super.edit(withFrame: shiftedRect(rect), in: controlView, editor: textObj, delegate: delegate, event: event)
    }

    override func select(withFrame rect: NSRect, in controlView: NSView, editor textObj: NSText, delegate: Any?, start selStart: Int, length selLength: Int) {
        super.select(withFrame: shiftedRect(rect), in: controlView, editor: textObj, delegate: delegate, start: selStart, length: selLength)
    }
}

/// 自绘胶囊按钮：主按钮主题蓝渐变、次按钮浅灰填充。
private final class EditorPillButton: FlippedView {
    private let title: String
    private let isPrimary: Bool
    private let iconOnly: Bool
    private var isHovered = false
    private var isPressed = false
    private var trackingArea: NSTrackingArea?

    var onClick: (() -> Void)?

    init(title: String, isPrimary: Bool = false, iconOnly: Bool = false) {
        self.title = title
        self.isPrimary = isPrimary
        self.iconOnly = iconOnly
        super.init(frame: .zero)
        wantsLayer = true
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        setAccessibilityLabel(title.isEmpty ? "取消" : title)
        if !title.isEmpty { setAccessibilityTitle(title) }
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var acceptsFirstResponder: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let trackingArea { removeTrackingArea(trackingArea) }
        let area = NSTrackingArea(
            rect: .zero,
            options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingArea = area
    }

    override func mouseEntered(with event: NSEvent) { isHovered = true; needsDisplay = true }
    override func mouseExited(with event: NSEvent) { isHovered = false; isPressed = false; needsDisplay = true }
    override func mouseDown(with event: NSEvent) { isPressed = true; needsDisplay = true }
    override func mouseUp(with event: NSEvent) {
        let inside = bounds.contains(convert(event.locationInWindow, from: nil))
        isPressed = false
        needsDisplay = true
        if inside { onClick?() }
    }

    override func draw(_ dirtyRect: NSRect) {
        if iconOnly {
            if isHovered || isPressed {
                let c = NSBezierPath(ovalIn: bounds.insetBy(dx: 1, dy: 1))
                NSColor.labelColor.withAlphaComponent(isPressed ? 0.12 : 0.07).setFill()
                c.fill()
            }
            if let icon = cpSymbol(named: "xmark", pointSize: 10, weight: .semibold, color: .secondaryLabelColor) {
                let s: CGFloat = 12
                icon.draw(in: NSRect(x: bounds.midX - s / 2, y: bounds.midY - s / 2, width: s, height: s))
            }
            return
        }

        let path = NSBezierPath(roundedRect: bounds, xRadius: bounds.height / 2, yRadius: bounds.height / 2)
        let textColor: NSColor
        if isPrimary {
            NSGradient(colors: [NSColor.cpAccent, NSColor.cpAccentBright])?.draw(in: path, angle: 0)
            if isHovered || isPressed {
                NSColor.white.withAlphaComponent(isPressed ? 0.12 : 0.18).setFill()
                path.fill()
            }
            textColor = .white
        } else {
            NSColor.cpChipFill.setFill()
            path.fill()
            if isHovered || isPressed {
                NSColor.labelColor.withAlphaComponent(isPressed ? 0.09 : 0.05).setFill()
                path.fill()
            }
            textColor = NSColor.labelColor.withAlphaComponent(0.85)
        }

        let font = isPrimary ? CPFont.semibold(12) : CPFont.medium(12)
        let attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: textColor]
        let text = title as NSString
        let size = text.size(withAttributes: attrs)
        text.draw(at: NSPoint(x: floor((bounds.width - size.width) / 2), y: floor((bounds.height - size.height) / 2)), withAttributes: attrs)
    }

    override func accessibilityPerformPress() -> Bool {
        onClick?()
        return true
    }
}

// MARK: - 列表内的临时编辑卡片

/// 直接出现在主面板列表中的临时快捷回复卡片（新建插在顶部，编辑原地替换对应卡片）。
/// 卡片内支持自定义标签、直接 ⌘V 粘贴文字/链接/图片混排，以及「取消」「保存」。
final class QuickReplyInlineEditorView: FlippedView, NSTextFieldDelegate {
    static let cardHeight: CGFloat = 234

    var onSave: (([QuickReplyDraft], String?) -> Void)?
    var onCancel: (() -> Void)?

    private let tagBox = EditorInputBox(frame: .zero)
    private let tagField = NSTextField(frame: .zero)
    private let contentBox = EditorInputBox(frame: .zero)
    private let textView: NSTextView
    private var focusObservers: [NSObjectProtocol] = []

    init(isEditing: Bool, tag: String?, initialParts: [QuickReplyDraft]) {
        let contentHeight: CGFloat = 104
        let textView = NSTextView(frame: NSRect(x: 0, y: 0, width: 340, height: contentHeight))
        self.textView = textView
        super.init(frame: NSRect(x: 0, y: 0, width: 388, height: Self.cardHeight))
        wantsLayer = true

        // 顶部卡片标题（新建快捷回复 / 编辑快捷回复）
        let titleLabel = NSTextField(labelWithString: isEditing ? "编辑快捷回复" : "新建快捷回复")
        titleLabel.font = CPFont.semibold(12)
        titleLabel.textColor = .labelColor
        titleLabel.frame = NSRect(x: 14, y: 11, width: 200, height: 18)
        addSubview(titleLabel)

        let closeButton = EditorPillButton(title: "取消", iconOnly: true)
        closeButton.frame = NSRect(x: 388 - 14 - 26, y: 7, width: 26, height: 26)
        closeButton.toolTip = "取消（Esc）"
        closeButton.onClick = { [weak self] in self?.onCancel?() }
        addSubview(closeButton)

        // 标签输入框（顶部框高 32pt，内部 22pt 字段垂直居中）
        tagBox.frame = NSRect(x: 14, y: 36, width: 388 - 28, height: 32)
        tagBox.setAccessibilityLabel("标签输入框")
        addSubview(tagBox)

        let fieldHeight: CGFloat = 22
        tagField.cell = EditorTextFieldCell()
        tagField.isBordered = false
        tagField.isBezeled = false
        tagField.drawsBackground = false
        tagField.backgroundColor = .clear
        tagField.focusRingType = .none
        tagField.isEditable = true
        tagField.isSelectable = true
        tagField.font = CPFont.regular(13)
        tagField.textColor = .labelColor
        tagField.stringValue = tag ?? ""
        tagField.placeholderAttributedString = NSAttributedString(
            string: "标签（可选）",
            attributes: [
                .font: CPFont.regular(12.5),
                .foregroundColor: NSColor.placeholderTextColor
            ]
        )
        tagField.font = CPFont.regular(12.5)
        tagField.frame = NSRect(
            x: 11,
            y: floor((tagBox.bounds.height - fieldHeight) / 2),
            width: tagBox.bounds.width - 22,
            height: fieldHeight
        )
        tagField.delegate = self
        tagField.setAccessibilityLabel("快捷回复标签")
        tagBox.addSubview(tagField)

        // 内容混排输入区（无边框富文本 NSTextView）
        let contentY = tagBox.frame.maxY + 8
        contentBox.frame = NSRect(x: 14, y: contentY, width: 388 - 28, height: contentHeight)
        addSubview(contentBox)

        let scrollView = NSScrollView(frame: NSRect(x: 2, y: 2, width: contentBox.bounds.width - 4, height: contentBox.bounds.height - 4))
        scrollView.autoresizingMask = [.width, .height]
        scrollView.borderType = .noBorder
        scrollView.hasVerticalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.scrollerStyle = .overlay
        scrollView.drawsBackground = false
        scrollView.contentView.drawsBackground = false

        textView.minSize = NSSize(width: 0, height: scrollView.bounds.height)
        textView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.textContainer?.widthTracksTextView = true
        textView.textContainer?.containerSize = NSSize(width: scrollView.bounds.width, height: CGFloat.greatestFiniteMagnitude)
        textView.isRichText = true
        textView.importsGraphics = true
        textView.isEditable = true
        textView.isSelectable = true
        textView.allowsUndo = true
        textView.focusRingType = .none
        textView.font = CPFont.regular(13)
        textView.textColor = .labelColor
        textView.drawsBackground = false
        textView.backgroundColor = .clear
        textView.textContainerInset = NSSize(width: 8, height: 7)
        textView.isAutomaticQuoteSubstitutionEnabled = false
        textView.isAutomaticDashSubstitutionEnabled = false
        textView.toolTip = "可直接输入文字或链接，⌘V 粘贴图片"
        textView.setAccessibilityLabel("快捷回复内容")
        textView.textStorage?.setAttributedString(Self.makeAttributedString(from: initialParts))
        scrollView.documentView = textView
        contentBox.addSubview(scrollView)

        // 底部自绘胶囊按钮行
        let buttonY = contentBox.frame.maxY + 10

        let cancelButton = EditorPillButton(title: "取消")
        cancelButton.frame = NSRect(x: 388 - 14 - 64 - 8 - 68, y: buttonY, width: 64, height: 28)
        cancelButton.toolTip = "取消（Esc）"
        cancelButton.onClick = { [weak self] in self?.onCancel?() }
        addSubview(cancelButton)

        let saveButton = EditorPillButton(title: "保存", isPrimary: true)
        saveButton.frame = NSRect(x: 388 - 14 - 68, y: buttonY, width: 68, height: 28)
        saveButton.toolTip = "保存（⌘↩）"
        saveButton.onClick = { [weak self] in self?.save() }
        addSubview(saveButton)

        tagField.nextKeyView = textView
        textView.nextKeyView = tagField

        let center = NotificationCenter.default
        focusObservers.append(center.addObserver(forName: NSText.didBeginEditingNotification, object: textView, queue: .main) { [weak self] _ in
            self?.contentBox.setFocused(true)
        })
        focusObservers.append(center.addObserver(forName: NSText.didEndEditingNotification, object: textView, queue: .main) { [weak self] _ in
            self?.contentBox.setFocused(false)
        })
    }

    deinit {
        for o in focusObservers { NotificationCenter.default.removeObserver(o) }
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func draw(_ dirtyRect: NSRect) {
        // 卡片外观：圆角浅色底 + 主题蓝边框（与选中卡片呼应，但底色干净便于输入）
        let rect = bounds.insetBy(dx: 0.8, dy: 0.8)
        let path = NSBezierPath(roundedRect: rect, xRadius: 12, yRadius: 12)
        NSColor.cpCard.setFill()
        path.fill()
        NSColor.cpAccent.withAlphaComponent(0.75).setStroke()
        path.lineWidth = 1.3
        path.stroke()
    }

    /// 加入窗口后聚焦标签输入框。
    func focusTagField() {
        window?.makeFirstResponder(tagField)
        tagBox.setFocused(true)
        contentBox.setFocused(false)
    }

    func controlTextDidBeginEditing(_ obj: Notification) {
        tagBox.setFocused(tagField.currentEditor() != nil)
    }

    func controlTextDidEndEditing(_ obj: Notification) {
        tagBox.setFocused(false)
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        if commandSelector == #selector(NSResponder.insertNewline(_:)) {
            save()
            return true
        }
        return false
    }

    private func save() {
        let drafts = Self.parseDrafts(from: textView.textStorage ?? NSAttributedString())
        guard !drafts.isEmpty else {
            NSSound.beep()
            window?.makeFirstResponder(textView)
            return
        }
        let trimmedTag = tagField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        onSave?(drafts, trimmedTag.isEmpty ? nil : trimmedTag)
    }

    /// 供面板键盘拦截器调用（⌘↩）。
    func performSave() {
        save()
    }

    /// 供面板键盘拦截器调用（⌘V）：不依赖系统 Edit 菜单，直接把剪贴板文字/图片插进临时卡片。
    func pasteFromClipboard() -> Bool {
        let parts = Self.readClipboardParts()
        if parts.isEmpty {
            NSSound.beep()
            return true
        }

        // 焦点在标签输入框且剪贴板是纯文字：直接插入到标签光标处。
        if let editor = tagField.currentEditor(), window?.firstResponder === editor {
            let textOnly = parts.compactMap { part -> String? in
                if case .text(let s) = part { return s }
                return nil
            }.joined(separator: " ")
            if !textOnly.isEmpty {
                editor.replaceCharacters(in: editor.selectedRange, with: textOnly)
                return true
            }
        }

        // 默认插入到正文光标位置（未聚焦正文时插到末尾）。
        insertDraftsAtCursor(parts)
        window?.makeFirstResponder(textView)
        return true
    }

    private func insertDraftsAtCursor(_ drafts: [QuickReplyDraft]) {
        guard !drafts.isEmpty, let textStorage = textView.textStorage else { return }
        let maxLen = textStorage.length
        let sel = textView.selectedRange()
        let location = min(max(0, sel.location), maxLen)
        let length = min(sel.length, max(0, maxLen - location))
        let replacement = Self.makeAttributedString(from: drafts)
        textStorage.replaceCharacters(in: NSRange(location: location, length: length), with: replacement)
        textView.setSelectedRange(NSRange(location: location + replacement.length, length: 0))
        textView.needsDisplay = true
    }

    /// 读取系统剪贴板中的文字与图片（支持屏幕截图、应用复制的图片以及访达中复制的图片文件）。
    private static func readClipboardParts() -> [QuickReplyDraft] {
        let pb = NSPasteboard.general
        let rawText = pb.string(forType: .string)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let text = (rawText?.isEmpty == false) ? rawText : nil

        let imageExts: Set<String> = ["png", "jpg", "jpeg", "webp", "gif", "bmp", "tif", "tiff", "heic", "heif"]
        let fileURLs = (pb.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL]) ?? []
        let imageFileURLs = fileURLs.filter { imageExts.contains($0.pathExtension.lowercased()) && FileManager.default.fileExists(atPath: $0.path) }

        var drafts: [QuickReplyDraft] = []
        if !imageFileURLs.isEmpty {
            // 剪贴板里是图片文件：逐张读取原图（避免把文件路径当文字重复贴入）。
            if let text, !imageFileURLs.contains(where: { $0.path == text || $0.lastPathComponent == text }) {
                drafts.append(.text(text))
            }
            for url in imageFileURLs {
                if let png = pngData(fromImageFileURL: url) { drafts.append(.image(png)) }
            }
            return drafts
        }

        if let text { drafts.append(.text(text)) }
        if let png = ClipboardMonitor.pngData(from: pb) {
            drafts.append(.image(png))
        }
        return drafts
    }

    private static func pngData(fromImageFileURL url: URL) -> Data? {
        guard let image = NSImage(contentsOf: url),
              let tiff = image.tiffRepresentation,
              let rep = NSBitmapImageRep(data: tiff) else { return nil }
        return rep.representation(using: .png, properties: [:])
    }

    // MARK: - 富文本与片段互转

    private static func makeAttributedString(from drafts: [QuickReplyDraft]) -> NSAttributedString {
        let result = NSMutableAttributedString()
        let attrs: [NSAttributedString.Key: Any] = [
            .font: CPFont.regular(13),
            .foregroundColor: NSColor.labelColor
        ]
        var index = 0
        for draft in drafts {
            if index > 0 { result.append(NSAttributedString(string: "\n", attributes: attrs)) }
            switch draft {
            case .text(let text):
                result.append(NSAttributedString(string: text, attributes: attrs))
            case .image(let png):
                let attachment = NSTextAttachment(data: png, ofType: "public.png")
                if let image = NSImage(data: png) {
                    attachment.image = image
                    attachment.bounds = attachmentDisplayBounds(for: image)
                }
                result.append(NSAttributedString(attachment: attachment))
            }
            index += 1
        }
        return result
    }

    private static func attachmentDisplayBounds(for image: NSImage) -> CGRect {
        let w = max(1, image.size.width)
        let h = max(1, image.size.height)
        let scale = min(1, min(240 / w, 90 / h))
        return CGRect(x: 0, y: 0, width: floor(w * scale), height: floor(h * scale))
    }

    private static func parseDrafts(from attributed: NSAttributedString) -> [QuickReplyDraft] {
        var drafts: [QuickReplyDraft] = []
        let nsString = attributed.string as NSString
        let fullRange = NSRange(location: 0, length: attributed.length)
        attributed.enumerateAttribute(.attachment, in: fullRange, options: []) { value, range, _ in
            if let attachment = value as? NSTextAttachment {
                if let png = extractPNG(from: attachment) {
                    drafts.append(.image(png))
                }
            } else {
                let raw = nsString.substring(with: range)
                let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty {
                    drafts.append(.text(trimmed))
                }
            }
        }
        return drafts
    }

    private static func extractPNG(from attachment: NSTextAttachment) -> Data? {
        if let fileData = attachment.fileWrapper?.regularFileContents,
           let rep = NSBitmapImageRep(data: fileData),
           let png = rep.representation(using: .png, properties: [:]) {
            return png
        }
        guard let image = attachment.image, let tiff = image.tiffRepresentation,
              let rep = NSBitmapImageRep(data: tiff) else { return nil }
        return rep.representation(using: .png, properties: [:])
    }
}
