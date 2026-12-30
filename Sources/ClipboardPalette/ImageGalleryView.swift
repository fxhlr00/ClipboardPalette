import AppKit
import QuartzCore
import ClipboardCore

private final class GalleryImageCache {
    static let shared = GalleryImageCache()
    let cache = NSCache<NSString, NSImage>()

    private init() {
        cache.countLimit = 60
    }
}

/// 图库中的单个图片格子：只显示原比例缩略图，悬停时在图片内部显示复制/删除按钮。
final class ImageTileView: FlippedView {
    var onCopy: ((ClipItem) -> Void)?
    var onDelete: ((ClipItem) -> Void)?
    var onToggleQuickReply: ((ClipItem) -> Void)?

    private(set) var representedID: UUID?

    private var item: ClipItem?
    private var image: NSImage?
    private var failed = false
    private var isSelected = false
    private var isHovering = false
    private var isPressed = false
    private var trackingArea: NSTrackingArea?
    private var displayIndex: Int = 1

    private let copyButton: IconButton
    private let deleteButton: IconButton

    override init(frame frameRect: NSRect) {
        copyButton = IconButton(
            symbolName: "doc.on.doc",
            pointSize: 10.5,
            weight: .semibold,
            tint: .white,
            restingFill: NSColor.black.withAlphaComponent(0.46),
            hoverFill: NSColor.black.withAlphaComponent(0.75),
            hoverCornerRadius: 7,
            frame: .zero
        )
        deleteButton = IconButton(
            symbolName: "trash",
            pointSize: 10.5,
            weight: .semibold,
            tint: .white,
            restingFill: NSColor.black.withAlphaComponent(0.46),
            hoverFill: NSColor.black.withAlphaComponent(0.75),
            hoverCornerRadius: 7,
            frame: .zero
        )
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.cornerRadius = 10
        layer?.masksToBounds = true
        layer?.borderWidth = 0.8

        copyButton.setAccessibilityLabel("复制")
        copyButton.toolTip = "复制 (↩)"
        copyButton.onClick = { [weak self] in
            guard let self, let item = self.item else { return }
            self.onCopy?(item)
        }
        addSubview(copyButton)

        deleteButton.setAccessibilityLabel("删除")
        deleteButton.toolTip = "删除 (⌘⌫)"
        deleteButton.onClick = { [weak self] in
            guard let self, let item = self.item else { return }
            self.onDelete?(item)
        }
        addSubview(deleteButton)

        copyButton.setVisible(false)
        deleteButton.setVisible(false)

        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        applyStyle()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func configure(item: ClipItem,
                   imageURL: URL?,
                   isSelected: Bool,
                   displayIndex: Int = 1,
                   onCopy: @escaping (ClipItem) -> Void,
                   onDelete: @escaping (ClipItem) -> Void) {
        self.item = item
        self.representedID = item.id
        self.onCopy = onCopy
        self.onDelete = onDelete
        self.isSelected = isSelected
        self.isPressed = false
        self.displayIndex = displayIndex

        loadImage(url: imageURL)
        setAccessibilityLabel("第 \(displayIndex) 项，图片，\(item.accessibilitySnippet)")
        setAccessibilityHelp("按下回车复制回剪切板")

        updateActionVisibility()
        applyStyle()
        needsLayout = true
        needsDisplay = true
    }

    func setSelected(_ selected: Bool) {
        guard isSelected != selected else { return }
        isSelected = selected
        applyStyle()
        needsDisplay = true
    }

    func clearHover() {
        guard isHovering || isPressed else { return }
        isHovering = false
        isPressed = false
        updateActionVisibility()
        applyStyle()
    }

    private func loadImage(url: URL?) {
        guard let url else {
            image = nil
            failed = true
            return
        }
        let key = url.path as NSString
        if let cached = GalleryImageCache.shared.cache.object(forKey: key) {
            image = cached
            failed = false
            return
        }
        if let loaded = NSImage(contentsOf: url) {
            GalleryImageCache.shared.cache.setObject(loaded, forKey: key)
            image = loaded
            failed = false
        } else {
            image = nil
            failed = true
        }
    }

    private func imageDrawRect() -> NSRect {
        guard let image, image.size.width > 0, image.size.height > 0 else { return bounds }
        let scale = min(bounds.width / image.size.width, bounds.height / image.size.height)
        let size = NSSize(width: image.size.width * scale, height: image.size.height * scale)
        return NSRect(
            x: bounds.midX - size.width / 2,
            y: bounds.midY - size.height / 2,
            width: size.width,
            height: size.height
        )
    }

    override func layout() {
        super.layout()
        // 按钮统一对齐格子的右下角，而不是图片本身的右下角。
        let buttonSize: CGFloat = 22
        let gap: CGFloat = 2
        let padding: CGFloat = 6
        let y = bounds.maxY - padding - buttonSize
        let deleteX = bounds.maxX - padding - buttonSize
        let copyX = deleteX - gap - buttonSize

        copyButton.frame = NSRect(x: copyX, y: y, width: buttonSize, height: buttonSize)
        deleteButton.frame = NSRect(x: deleteX, y: y, width: buttonSize, height: buttonSize)
    }

    private func applyStyle() {
        cpResolveLayerColors {
            let background: NSColor
            if isSelected {
                background = NSColor.cpAccent.withAlphaComponent(0.13)
            } else if isPressed {
                background = NSColor.cpAccent.withAlphaComponent(0.19)
            } else if isHovering {
                background = NSColor.cpCardHover
            } else {
                background = NSColor.cpCodeWell
            }
            layer?.backgroundColor = background.cgColor
            layer?.borderWidth = isSelected ? 1.2 : 0.8
            layer?.borderColor = (isSelected
                ? NSColor.cpAccent.withAlphaComponent(0.55)
                : NSColor.labelColor.withAlphaComponent(isHovering ? 0.12 : 0.07)).cgColor
        }
    }

    private func updateActionVisibility() {
        copyButton.setVisible(isHovering)
        deleteButton.setVisible(isHovering)
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applyStyle()
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        if let image, image.size.width > 0, image.size.height > 0 {
            let rect = imageDrawRect()
            image.draw(
                in: rect,
                from: .zero,
                operation: .sourceOver,
                fraction: 1,
                respectFlipped: true,
                hints: [.interpolation: NSImageInterpolation.high.rawValue]
            )
        } else {
            let text = failed ? "图片不可用" : "加载中…"
            let font = CPFont.medium(11)
            let textWidth = cpTextWidth(text, font: font)
            (text as NSString).draw(
                at: NSPoint(x: (bounds.width - textWidth) / 2, y: bounds.midY + 16),
                withAttributes: [.font: font, .foregroundColor: NSColor.tertiaryLabelColor]
            )
            if let icon = cpSymbol(named: "photo", pointSize: 22, weight: .medium, color: .tertiaryLabelColor) {
                let iconRect = NSRect(x: bounds.midX - 14, y: bounds.midY - 24, width: 28, height: 28)
                icon.draw(in: iconRect, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
            }
        }

        let badgeRect = NSRect(x: 6, y: 6, width: 20, height: 18)
        let path = NSBezierPath(roundedRect: badgeRect, xRadius: 5, yRadius: 5)
        NSColor.black.withAlphaComponent(0.46).setFill()
        path.fill()
        let font = CPFont.mono(10.5, weight: .semibold)
        let text = "\(displayIndex)" as NSString
        let width = cpTextWidth("\(displayIndex)", font: font)
        let height = cpLineHeight(for: font)
        text.draw(
            at: NSPoint(x: badgeRect.midX - width / 2, y: badgeRect.minY + (18 - height) / 2),
            withAttributes: [.font: font, .foregroundColor: NSColor.white]
        )
    }

    // MARK: - 鼠标与右键菜单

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

    override func mouseEntered(with event: NSEvent) {
        isHovering = true
        updateActionVisibility()
        applyStyle()
    }

    override func mouseExited(with event: NSEvent) {
        // 鼠标只是移进了内部按钮时，保持按钮显示。
        let point = convert(event.locationInWindow, from: nil)
        if bounds.contains(point) { return }
        isHovering = false
        isPressed = false
        updateActionVisibility()
        applyStyle()
    }

    override func mouseDown(with event: NSEvent) {
        guard item != nil else { return }
        isPressed = true
        applyStyle()
    }

    override func mouseUp(with event: NSEvent) {
        let inside = bounds.contains(convert(event.locationInWindow, from: nil))
        let shouldCopy = isPressed && inside
        isPressed = false
        applyStyle()
        if shouldCopy, let item {
            onCopy?(item)
        }
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        guard item != nil else { return nil }
        let menu = NSMenu()

        let copyItem = NSMenuItem(title: "复制图片", action: #selector(copyFromMenu), keyEquivalent: "")
        copyItem.image = cpSymbol(named: "doc.on.doc", pointSize: 12, weight: .regular)
        copyItem.target = self
        menu.addItem(copyItem)

        menu.addItem(.separator())
        let quickReplyItem = NSMenuItem(
            title: (item?.isQuickReply == true) ? "移出快捷回复" : "加入快捷回复",
            action: #selector(toggleQuickReplyFromMenu),
            keyEquivalent: ""
        )
        quickReplyItem.image = NSImage(systemSymbolName: (item?.isQuickReply == true) ? "bookmark.fill" : "bookmark", accessibilityDescription: nil)
        quickReplyItem.target = self
        menu.addItem(quickReplyItem)
        menu.addItem(.separator())
        let deleteItem = NSMenuItem(title: "删除", action: #selector(deleteFromMenu), keyEquivalent: "")
        deleteItem.image = cpSymbol(named: "trash", pointSize: 12, weight: .regular)
        deleteItem.target = self
        menu.addItem(deleteItem)

        return menu
    }

    @objc private func toggleQuickReplyFromMenu() {
        guard let item else { return }
        onToggleQuickReply?(item)
    }

    override func accessibilityPerformPress() -> Bool {
        guard let item else { return false }
        onCopy?(item)
        return true
    }

    @objc private func copyFromMenu() {
        guard let item else { return }
        onCopy?(item)
    }

    @objc private func deleteFromMenu() {
        guard let item else { return }
        onDelete?(item)
    }
}
