import AppKit
import QuartzCore
import ClipboardCore

private final class PassthroughLabel: NSTextField {
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

private final class ThumbnailCache {
    static let shared = ThumbnailCache()
    let cache = NSCache<NSString, NSImage>()

    private init() {
        cache.countLimit = 40
    }
}

// MARK: - 图片缩略图

private final class ThumbnailView: FlippedView {
    private var loadedImage: NSImage?
    private var failed = false

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.cornerRadius = 8
        layer?.masksToBounds = true
        layer?.borderWidth = 0.7
        applyAppearance()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    func configure(url: URL?) {
        guard let url else {
            loadedImage = nil
            failed = true
            needsDisplay = true
            return
        }
        let key = url.path as NSString
        if let cached = ThumbnailCache.shared.cache.object(forKey: key) {
            loadedImage = cached
            failed = false
            needsDisplay = true
            return
        }
        if let image = NSImage(contentsOf: url) {
            ThumbnailCache.shared.cache.setObject(image, forKey: key)
            loadedImage = image
            failed = false
        } else {
            loadedImage = nil
            failed = true
        }
        needsDisplay = true
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applyAppearance()
        needsDisplay = true
    }

    private func applyAppearance() {
        cpResolveLayerColors {
            layer?.backgroundColor = NSColor.cpImageKind.withAlphaComponent(0.08).cgColor
            layer?.borderColor = NSColor.labelColor.withAlphaComponent(0.08).cgColor
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        if let loadedImage {
            let imageSize = loadedImage.size
            guard imageSize.width > 0, imageSize.height > 0 else { return }
            let scale = min(bounds.width / imageSize.width, bounds.height / imageSize.height)
            let drawSize = NSSize(width: imageSize.width * scale, height: imageSize.height * scale)
            let drawRect = NSRect(
                x: bounds.midX - drawSize.width / 2,
                y: bounds.midY - drawSize.height / 2,
                width: drawSize.width,
                height: drawSize.height
            )
            loadedImage.draw(
                in: drawRect,
                from: .zero,
                operation: .sourceOver,
                fraction: 1,
                respectFlipped: true,
                hints: [.interpolation: NSImageInterpolation.high.rawValue]
            )
            return
        }

        NSColor.cpImageKind.withAlphaComponent(0.08).setFill()
        bounds.fill()

        let dim = failed ? "图片不可用" : "加载中…"
        let font = CPFont.medium(11)
        let textWidth = cpTextWidth(dim, font: font)
        let textHeight = cpLineHeight(for: font)
        let textRect = NSRect(
            x: (bounds.width - textWidth) / 2,
            y: (bounds.height + 22) / 2,
            width: textWidth,
            height: textHeight
        )
        (dim as NSString).draw(
            in: textRect,
            withAttributes: [.font: font, .foregroundColor: NSColor.tertiaryLabelColor]
        )
        if let icon = cpSymbol(named: "photo", pointSize: 20, weight: .medium, color: .tertiaryLabelColor) {
            let iconRect = NSRect(x: (bounds.width - 24) / 2, y: bounds.height / 2 - 32, width: 24, height: 24)
            icon.draw(in: iconRect, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
        }
    }
}

// MARK: - 单条历史记录

final class ClipRowView: FlippedView {
    var onCopy: ((ClipItem) -> Void)?
    var onOpenLink: ((ClipItem) -> Void)?
    var onSaveCode: ((ClipItem) -> Void)?
    var onDelete: ((ClipItem) -> Void)?
    var onToggleExpand: ((UUID) -> Void)?
    var onToggleQuickReply: ((ClipItem) -> Void)?
    var onEdit: ((ClipItem) -> Void)?
    /// 复制确认卡片等场景下让图片缩略图居中并使用更宽的可用区域。
    var centersImageHorizontally = false

    private(set) var preferredHeight: CGFloat = 64
    private(set) var representedID: UUID?

    private var item: ClipItem?
    private var isSelected = false
    private var isHovering = false
    private var isPressed = false
    private var trackingArea: NSTrackingArea?

    private let horizontalPadding: CGFloat = 14
    private let contentX: CGFloat = 14
    private let actionWidth: CGFloat = 22
    private let topPadding: CGFloat = 12
    private let bottomPadding: CGFloat = 12
    private let previewToMetaGap: CGFloat = 8
    private let metaHeight: CGFloat = 20
    private let imageMaxHeight: CGFloat = 180
    private let minimumRowHeight: CGFloat = 64
    private let threeActionMinimumRowHeight: CGFloat = 84

    private var previewHeight: CGFloat = 18
    private var hasExpandableContent = false
    private var isExpanded = false
    private var displayIndex: Int = 1
    private var imageThumbSize: CGSize = .zero
    private var linkTitleHeight: CGFloat = 17
    private var assumedRowWidth: CGFloat = 388

    private let textLabel = PassthroughLabel(wrappingLabelWithString: "")
    private let linkTitleLabel = PassthroughLabel(wrappingLabelWithString: "")
    private let linkURLLabel = PassthroughLabel(wrappingLabelWithString: "")
    private let codeLabel = PassthroughLabel(wrappingLabelWithString: "")
    private lazy var thumbnailView = ThumbnailView(frame: .zero)

    private let copyButton = IconButton(
        symbolName: "doc.on.doc",
        pointSize: 10.5,
        weight: .semibold,
        tint: .cpAccent,
        frame: .zero
    )
    private let openButton = IconButton(
        symbolName: "arrow.up.right",
        pointSize: 10.5,
        weight: .semibold,
        tint: .cpLinkKind,
        frame: .zero
    )
    private let saveButton = IconButton(
        symbolName: "square.and.arrow.down",
        pointSize: 10.5,
        weight: .semibold,
        tint: .cpCodeKind,
        frame: .zero
    )
    private let editButton = IconButton(
        symbolName: "square.and.pencil",
        pointSize: 10.5,
        weight: .semibold,
        tint: .cpAccent,
        frame: .zero
    )
    private let deleteButton = IconButton(
        symbolName: "trash",
        pointSize: 10.5,
        weight: .semibold,
        tint: .cpDanger,
        frame: .zero
    )
    private let expandButton = ClosureButton(frame: .zero)

    // MARK: - 生命周期

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.cornerRadius = 12
        layer?.masksToBounds = false

        configureLabel(textLabel, maxLines: 2, wraps: true)
        configureLabel(linkTitleLabel, maxLines: 1, wraps: false)
        configureLabel(linkURLLabel, maxLines: 2, wraps: true)
        configureLabel(codeLabel, maxLines: 2, wraps: true)

        addSubview(textLabel)
        addSubview(linkTitleLabel)
        addSubview(linkURLLabel)
        addSubview(codeLabel)
        addSubview(thumbnailView)

        expandButton.font = CPFont.medium(10.5)
        expandButton.imageScaling = .scaleNone
        expandButton.imagePosition = .imageRight
        expandButton.contentTintColor = .cpAccent
        expandButton.toolTip = "展开或收起完整内容"
        expandButton.onClick = { [weak self] in
            guard let self, let item = self.item else { return }
            self.onToggleExpand?(item.id)
        }
        addSubview(expandButton)
        expandButton.isHidden = true
        expandButton.isEnabled = false

        copyButton.onClick = { [weak self] in
            guard let self, let item = self.item else { return }
            self.onCopy?(item)
        }
        copyButton.setAccessibilityLabel("复制")
        copyButton.toolTip = "复制 (↩)"
        addSubview(copyButton)

        openButton.onClick = { [weak self] in
            guard let self, let item = self.item else { return }
            self.onOpenLink?(item)
        }
        openButton.setAccessibilityLabel("在浏览器中打开")
        openButton.toolTip = "在浏览器中打开"
        addSubview(openButton)

        saveButton.onClick = { [weak self] in
            guard let self, let item = self.item else { return }
            self.onSaveCode?(item)
        }
        saveButton.setAccessibilityLabel("保存为文件")
        saveButton.toolTip = "保存为文件…"
        addSubview(saveButton)

        editButton.onClick = { [weak self] in
            guard let self, let item = self.item else { return }
            self.onEdit?(item)
        }
        editButton.setAccessibilityLabel("编辑快捷回复")
        editButton.toolTip = "编辑快捷回复"
        addSubview(editButton)

        deleteButton.onClick = { [weak self] in
            guard let self, let item = self.item else { return }
            self.onDelete?(item)
        }
        deleteButton.setAccessibilityLabel("删除")
        deleteButton.toolTip = "删除 (⌘⌫)"
        addSubview(deleteButton)

        textLabel.isHidden = true
        linkTitleLabel.isHidden = true
        linkURLLabel.isHidden = true
        codeLabel.isHidden = true
        thumbnailView.isHidden = true
        copyButton.setVisible(false)
        openButton.setVisible(false)
        saveButton.setVisible(false)
        editButton.setVisible(false)
        deleteButton.setVisible(false)

        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        applyStyle()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func configureLabel(_ label: NSTextField, maxLines: Int, wraps: Bool) {
        label.isEditable = false
        label.isSelectable = false
        label.isBordered = false
        label.drawsBackground = false
        label.focusRingType = .none
        label.maximumNumberOfLines = maxLines
        let breakMode: NSLineBreakMode = wraps ? .byWordWrapping : .byTruncatingTail
        label.cell?.wraps = wraps
        label.cell?.isScrollable = false
        label.cell?.truncatesLastVisibleLine = true
        label.cell?.lineBreakMode = breakMode
        label.lineBreakMode = breakMode
        label.alignment = .left
        label.translatesAutoresizingMaskIntoConstraints = true
    }

    // MARK: - 配置

    func configure(item: ClipItem,
                   isSelected: Bool,
                   isExpanded: Bool = false,
                   displayIndex: Int = 1,
                   imageURL: URL?,
                   rowWidth: CGFloat,
                   onCopy: @escaping (ClipItem) -> Void,
                   onOpenLink: @escaping (ClipItem) -> Void,
                   onSaveCode: @escaping (ClipItem) -> Void,
                   onDelete: @escaping (ClipItem) -> Void,
                   onToggleExpand: @escaping (UUID) -> Void = { _ in }) {
        self.item = item
        self.representedID = item.id
        self.onCopy = onCopy
        self.onOpenLink = onOpenLink
        self.onSaveCode = onSaveCode
        self.onDelete = onDelete
        self.onToggleExpand = onToggleExpand
        self.isSelected = isSelected
        self.displayIndex = displayIndex
        self.assumedRowWidth = rowWidth
        self.isPressed = false

        let contentWidth = max(80, rowWidth - 58)
        textLabel.isHidden = true
        linkTitleLabel.isHidden = true
        linkURLLabel.isHidden = true
        codeLabel.isHidden = true
        thumbnailView.isHidden = true
        self.isExpanded = isExpanded
        self.hasExpandableContent = false
        expandButton.isHidden = true
        expandButton.isEnabled = false

        // 混合快捷回复（文字+图片）：左侧显示文字摘要、右侧显示首图缩略图。
        let sideThumbWidth: CGFloat = (item.isQuickReply && item.kind != .image && !item.referencedImageFileNames.isEmpty) ? 88 : 0
        let textMeasureWidth = contentWidth - (sideThumbWidth > 0 ? sideThumbWidth + 8 : 0)

        switch item.kind {
        case .text:
            textLabel.attributedStringValue = attributed(
                item.text ?? "",
                font: CPFont.regular(13),
                lineSpacing: 2.5,
                lineBreak: .byWordWrapping,
                color: .labelColor
            )
            let collapsed = measuredHeight(textLabel, width: textMeasureWidth, maxLines: 2, lineSpacing: 2.5, font: CPFont.regular(13))
            textLabel.maximumNumberOfLines = 0
            let full = measuredHeight(textLabel, width: textMeasureWidth, maxLines: 0, lineSpacing: 2.5, font: CPFont.regular(13))
            hasExpandableContent = sideThumbWidth == 0 && (full > collapsed + 1)
            let showFull = isExpanded && hasExpandableContent
            textLabel.maximumNumberOfLines = showFull ? 0 : 2
            textLabel.cell?.truncatesLastVisibleLine = true
            previewHeight = sideThumbWidth > 0 ? max(showFull ? full : collapsed, 54) : (showFull ? full : collapsed)
            if sideThumbWidth > 0 {
                thumbnailView.configure(url: imageURL)
                thumbnailView.isHidden = false
            }
            textLabel.isHidden = false

        case .link:
            let raw = item.text ?? ""
            linkTitleLabel.attributedStringValue = attributed(
                linkHost(raw),
                font: CPFont.semibold(13),
                lineSpacing: 0,
                lineBreak: .byTruncatingTail,
                color: .labelColor
            )
            linkTitleLabel.maximumNumberOfLines = 1
            linkTitleLabel.isHidden = false
            linkTitleHeight = measuredHeight(linkTitleLabel, width: contentWidth, maxLines: 1, lineSpacing: 0, font: CPFont.semibold(13))

            linkURLLabel.attributedStringValue = attributed(
                raw,
                font: CPFont.regular(11.5),
                lineSpacing: 1.5,
                lineBreak: .byWordWrapping,
                color: .secondaryLabelColor
            )
            linkURLLabel.maximumNumberOfLines = 2
            linkURLLabel.isHidden = false
            let urlHeight = measuredHeight(linkURLLabel, width: contentWidth, maxLines: 2, lineSpacing: 1.5, font: CPFont.regular(11.5))
            previewHeight = linkTitleHeight + 3 + urlHeight

        case .code:
            let cleaned = (item.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            codeLabel.attributedStringValue = attributed(
                cleaned,
                font: CPFont.mono(11.5),
                lineSpacing: 2,
                lineBreak: .byWordWrapping,
                color: NSColor.labelColor.withAlphaComponent(0.88)
            )
            let collapsed = measuredHeight(codeLabel, width: contentWidth - 16, maxLines: 2, lineSpacing: 2, font: CPFont.mono(11.5))
            codeLabel.maximumNumberOfLines = 0
            let full = measuredHeight(codeLabel, width: contentWidth - 16, maxLines: 0, lineSpacing: 2, font: CPFont.mono(11.5))
            hasExpandableContent = full > collapsed + 1
            let showFull = isExpanded && hasExpandableContent
            codeLabel.maximumNumberOfLines = showFull ? 0 : 2
            codeLabel.cell?.truncatesLastVisibleLine = !showFull
            previewHeight = (showFull ? full : collapsed) + 12
            codeLabel.isHidden = false

        case .image:
            let thumbMaxWidth = centersImageHorizontally ? max(80, rowWidth - 28) : contentWidth
            imageThumbSize = fittedThumbnailSize(
                item: item,
                url: imageURL,
                maxWidth: thumbMaxWidth,
                maxHeight: item.isQuickReply ? 110 : imageMaxHeight
            )
            thumbnailView.configure(url: imageURL)
            thumbnailView.isHidden = false
            previewHeight = imageThumbSize.height
        }

        if item.kind == .image {
            if item.isQuickReply {
                preferredHeight = topPadding + imageThumbSize.height + previewToMetaGap + metaHeight + bottomPadding
            } else {
                preferredHeight = max(minimumRowHeight, topPadding + imageThumbSize.height + bottomPadding)
            }
        } else {
            let baseHeight = topPadding + previewHeight + previewToMetaGap + metaHeight + bottomPadding
            let actionCount = 2 + ((item.kind == .link || item.kind == .code) ? 1 : 0) + (item.isQuickReply ? 1 : 0)
            let buttonsMinHeight = topPadding + CGFloat(actionCount) * 24 + 8
            if actionCount >= 3 {
                preferredHeight = max(baseHeight, max(threeActionMinimumRowHeight, buttonsMinHeight))
            } else if item.kind == .link || item.kind == .code {
                preferredHeight = max(baseHeight, threeActionMinimumRowHeight)
            } else {
                preferredHeight = baseHeight
            }
        }

        copyButton.toolTip = "复制 (↩)"
        openButton.toolTip = "在浏览器中打开"
        saveButton.toolTip = "保存为文件…"
        editButton.toolTip = "编辑快捷回复"
        deleteButton.toolTip = "删除 (⌘⌫)"

        updateExpandButton()

        let tagSuffix = item.customTagOrNil.map { "，标签：\($0)" } ?? ""
        let kindLabel = item.isQuickReply ? "快捷回复" : item.kind.title
        setAccessibilityLabel("第 \(displayIndex) 项，\(kindLabel)，\(item.accessibilitySnippet)\(tagSuffix)")
        setAccessibilityHelp("按下回车复制回剪切板")

        updateActionVisibility()
        applyStyle()
        needsLayout = true
        needsDisplay = true
    }

    func setSelected(_ selected: Bool) {
        guard isSelected != selected else { return }
        isSelected = selected
        updateActionVisibility()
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

    private func measuredHeight(_ label: NSTextField,
                                width: CGFloat,
                                maxLines: Int,
                                lineSpacing: CGFloat,
                                font: NSFont) -> CGFloat {
        label.preferredMaxLayoutWidth = width
        let measured = ceil(label.sizeThatFits(NSSize(width: width, height: 2_000)).height)
        let lineHeight = cpLineHeight(for: font)
        if maxLines <= 0 {
            return max(measured, lineHeight)
        }
        let cap = lineHeight * CGFloat(maxLines) + lineSpacing * CGFloat(maxLines - 1)
        return min(max(measured, lineHeight), ceil(cap))
    }

    private func attributed(_ text: String,
                            font: NSFont,
                            lineSpacing: CGFloat,
                            lineBreak: NSLineBreakMode,
                            color: NSColor) -> NSAttributedString {
        let style = cpParagraphStyle(lineSpacing: lineSpacing, lineBreakMode: lineBreak, alignment: .left)
        return NSAttributedString(
            string: text,
            attributes: [
                .font: font,
                .foregroundColor: color,
                .paragraphStyle: style
            ]
        )
    }

    private func linkHost(_ raw: String) -> String {
        let candidate = raw.lowercased().hasPrefix("www.") ? "https://" + raw : raw
        if let host = URL(string: candidate)?.host, !host.isEmpty {
            return host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
        }
        return raw
    }

    private func fittedThumbnailSize(item: ClipItem,
                                     url: URL?,
                                     maxWidth: CGFloat,
                                     maxHeight: CGFloat) -> CGSize {
        var source = CGSize.zero
        if let width = item.pixelWidth, let height = item.pixelHeight, width > 0, height > 0 {
            source = CGSize(width: CGFloat(width), height: CGFloat(height))
        } else if let url {
            let key = url.path as NSString
            if let cached = ThumbnailCache.shared.cache.object(forKey: key) {
                source = cached.size
            } else if let image = NSImage(contentsOf: url) {
                ThumbnailCache.shared.cache.setObject(image, forKey: key)
                source = image.size
            }
        }
        guard source.width > 0, source.height > 0 else {
            return CGSize(width: maxWidth, height: min(116, maxHeight))
        }
        let scale = min(maxWidth / source.width, maxHeight / source.height)
        return CGSize(
            width: max(1, floor(source.width * scale)),
            height: max(1, floor(source.height * scale))
        )
    }

    // MARK: - 布局

    private func updateExpandButton() {
        let showFull = isExpanded && hasExpandableContent
        let title = showFull ? "收起" : "展开"
        expandButton.attributedTitle = NSAttributedString(
            string: title,
            attributes: [
                .font: CPFont.medium(10.5),
                .foregroundColor: NSColor.cpAccent
            ]
        )
        expandButton.image = cpSymbol(named: showFull ? "chevron.up" : "chevron.down", pointSize: 8, weight: .bold, color: .cpAccent)
        expandButton.setAccessibilityLabel(showFull ? "收起全文" : "展开全文")
        expandButton.isHidden = !hasExpandableContent
        expandButton.isEnabled = hasExpandableContent
    }

    override func layout() {
        super.layout()
        let width = bounds.width > 0 ? bounds.width : assumedRowWidth
        let contentWidth = max(80, width - 58)
        let actionX = width - horizontalPadding - actionWidth
        let top = topPadding

        let mixedSideThumb = item?.isQuickReply == true && item?.kind != .image && (item?.referencedImageFileNames.isEmpty == false)
        let textFieldWidth = mixedSideThumb ? max(60, contentWidth - 96) : contentWidth
        textLabel.frame = NSRect(x: contentX, y: top, width: textFieldWidth, height: previewHeight)
        linkTitleLabel.frame = NSRect(x: contentX, y: top, width: contentWidth, height: linkTitleHeight)
        let urlHeight = max(1, previewHeight - linkTitleHeight - 3)
        linkURLLabel.frame = NSRect(x: contentX, y: top + linkTitleHeight + 3, width: contentWidth, height: urlHeight)
        codeLabel.frame = NSRect(x: contentX + 8, y: top + 6, width: max(40, contentWidth - 16), height: max(10, previewHeight - 12))
        let metaY = top + previewHeight + previewToMetaGap
        let tagExtra = customTagPillWidth(item?.customTagOrNil)
        let hasKindTag = !(item?.isQuickReply ?? false)
        let expandX: CGFloat
        if hasKindTag {
            expandX = contentX + 24 + 32 + 6 + (tagExtra > 0 ? tagExtra + 6 : 0)
        } else {
            expandX = tagExtra > 0 ? (contentX + 24 + tagExtra + 6) : (contentX + 24)
        }
        expandButton.frame = hasExpandableContent
            ? NSRect(x: expandX, y: metaY + 1, width: 42, height: 18)
            : .zero
        if item?.kind == .image {
            let contentHeight = preferredHeight - topPadding - bottomPadding
            let imageY = top + max(0, (contentHeight - imageThumbSize.height) / 2)
            let imageX = centersImageHorizontally ? floor((bounds.width - imageThumbSize.width) / 2) : contentX
            thumbnailView.frame = NSRect(
                x: imageX,
                y: imageY,
                width: imageThumbSize.width,
                height: imageThumbSize.height
            )
        } else {
            thumbnailView.frame = .zero
        }
        if mixedSideThumb {
            thumbnailView.frame = NSRect(x: contentX + textFieldWidth + 8, y: top, width: 88, height: min(max(previewHeight, 50), 64))
        }

        let buttonWidth = actionWidth
        let actionRect = { (y: CGFloat) in
            NSRect(x: actionX, y: y, width: buttonWidth, height: 22)
        }
        var actionY = top - 2
        if item?.isQuickReply == true {
            editButton.frame = actionRect(actionY)
            actionY += 24
        } else {
            editButton.frame = .zero
        }
        if item?.kind == .link {
            openButton.frame = actionRect(actionY)
            actionY += 24
        } else {
            openButton.frame = .zero
        }
        if item?.kind == .code {
            saveButton.frame = actionRect(actionY)
            actionY += 24
        } else {
            saveButton.frame = .zero
        }
        copyButton.frame = actionRect(actionY)
        actionY += 24
        deleteButton.frame = actionRect(actionY)
    }

    // MARK: - 外观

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
                background = NSColor.cpCard
            }
            layer?.backgroundColor = background.cgColor
            layer?.borderWidth = isSelected ? 1.0 : 0.8
            layer?.borderColor = (isSelected
                ? NSColor.cpAccent.withAlphaComponent(0.55)
                : NSColor.labelColor.withAlphaComponent(isHovering ? 0.11 : 0.055)).cgColor
            layer?.shadowColor = (isSelected
                ? NSColor.cpAccent.withAlphaComponent(0.16)
                : NSColor.black.withAlphaComponent(isHovering ? 0.07 : 0.03)).cgColor
            layer?.shadowOpacity = 1
            layer?.shadowRadius = isSelected ? 6 : 4
            layer?.shadowOffset = CGSize(width: 0, height: -1)
        }
    }

    private func updateActionVisibility() {
        let reveal = isHovering
        copyButton.setVisible(reveal)
        openButton.setVisible(reveal && item?.kind == .link)
        saveButton.setVisible(reveal && item?.kind == .code)
        editButton.setVisible(reveal && item?.isQuickReply == true)
        deleteButton.setVisible(reveal)
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applyStyle()
        needsDisplay = true
    }

    // MARK: - 绘制

    override func draw(_ dirtyRect: NSRect) {
        // 普通图片条目只显示原比例缩略图；快捷回复图片带元信息标签行。
        guard let item, item.kind != .image || item.isQuickReply else { return }
        let width = bounds.width > 0 ? bounds.width : assumedRowWidth
        let contentWidth = max(80, width - 58)
        let top = topPadding

        if item.kind == .code {
            let wellRect = NSRect(x: contentX, y: top, width: contentWidth, height: previewHeight)
            NSColor.cpCodeWell.setFill()
            NSBezierPath(roundedRect: wellRect, xRadius: 8, yRadius: 8).fill()
        }

        let metaY = top + previewHeight + previewToMetaGap
        drawMetadata(item: item, x: contentX, y: metaY, width: contentWidth)
    }

    private func drawMetadata(item: ClipItem, x: CGFloat, y: CGFloat, width: CGFloat) {
        // 序号角标
        let indexRect = NSRect(x: x, y: y + 1, width: 18, height: 18)
        let indexPath = NSBezierPath(roundedRect: indexRect, xRadius: 5, yRadius: 5)
        NSColor.labelColor.withAlphaComponent(0.06).setFill()
        indexPath.fill()
        NSColor.labelColor.withAlphaComponent(0.08).setStroke()
        indexPath.lineWidth = 0.6
        indexPath.stroke()

        let indexFont = CPFont.mono(10, weight: .semibold)
        let indexText = "\(displayIndex)" as NSString
        let indexWidth = cpTextWidth("\(displayIndex)", font: indexFont)
        let indexHeight = cpLineHeight(for: indexFont)
        indexText.draw(
            at: NSPoint(x: indexRect.midX - indexWidth / 2, y: indexRect.minY + (18 - indexHeight) / 2),
            withAttributes: [.font: indexFont, .foregroundColor: NSColor.labelColor.withAlphaComponent(0.72)]
        )

        // 普通分类显示类型小标签；快捷回复只显示自定义标签，不显示类别标签。
        let tagFont = CPFont.bold(9.5)
        let tagLineHeight = cpLineHeight(for: tagFont)
        let showKindTag = !item.isQuickReply
        var trailingX: CGFloat
        if showKindTag {
            let tagText = item.kind.title as NSString
            let tagTextWidth = ceil(tagText.size(withAttributes: [.font: tagFont]).width)
            let tagRect = NSRect(x: x + 24, y: y + 1, width: 32, height: 18)
            let tagPath = NSBezierPath(roundedRect: tagRect, xRadius: 5, yRadius: 5)
            item.kind.tintColor.withAlphaComponent(0.14).setFill()
            tagPath.fill()
            item.kind.tintColor.withAlphaComponent(0.22).setStroke()
            tagPath.lineWidth = 0.6
            tagPath.stroke()
            tagText.draw(
                at: NSPoint(x: tagRect.midX - tagTextWidth / 2, y: tagRect.minY + (18 - tagLineHeight) / 2),
                withAttributes: [.font: tagFont, .foregroundColor: item.kind.tintColor]
            )
            trailingX = tagRect.maxX
        } else {
            trailingX = x + 18
        }

        let metaFont = CPFont.regular(10.5)
        let metaMediumFont = CPFont.medium(10.5)
        let metaSecondary = NSColor.labelColor.withAlphaComponent(0.64)
        let metaTertiary = NSColor.labelColor.withAlphaComponent(0.36)
        let metaLineHeight = cpLineHeight(for: metaFont)
        let textY = y + (metaHeight - metaLineHeight) / 2
        let dot = "·" as NSString
        let dotWidth = ceil(dot.size(withAttributes: [.font: metaMediumFont]).width)
        let rightEdge = x + width

        // 自定义标签胶囊（紫色小胶囊）。
        if let customTag = item.customTagOrNil {
            let pillW = customTagPillWidth(customTag)
            if pillW > 0 {
                let pillStartX = showKindTag ? trailingX + 6 : x + 24
                let pillRect = NSRect(x: pillStartX, y: y + 1, width: pillW, height: 18)
                let purple = NSColor.systemPurple
                let pillPath = NSBezierPath(roundedRect: pillRect, xRadius: 5, yRadius: 5)
                purple.withAlphaComponent(0.14).setFill()
                pillPath.fill()
                purple.withAlphaComponent(0.26).setStroke()
                pillPath.lineWidth = 0.6
                pillPath.stroke()

                let tagStr = customTag as NSString
                let style = cpParagraphStyle(lineSpacing: 0, lineBreakMode: .byTruncatingTail, alignment: .center)
                tagStr.draw(
                    in: NSRect(x: pillRect.minX + 5, y: pillRect.minY + (18 - tagLineHeight) / 2, width: pillW - 10, height: tagLineHeight),
                    withAttributes: [
                        .font: tagFont,
                        .foregroundColor: purple,
                        .paragraphStyle: style
                    ]
                )
                trailingX = pillRect.maxX
            }
        }

        var cursor = hasExpandableContent ? (expandButton.frame.maxX + 8) : (trailingX + 6)
        if let detail = detailText(for: item) {
            let detailWidth = cpTextWidth(detail, font: metaMediumFont)
            (detail as NSString).draw(
                at: NSPoint(x: cursor, y: textY),
                withAttributes: [.font: metaMediumFont, .foregroundColor: metaSecondary]
            )
            cursor += detailWidth + 4
            dot.draw(
                at: NSPoint(x: cursor, y: textY),
                withAttributes: [.font: metaMediumFont, .foregroundColor: metaTertiary]
            )
            cursor += dotWidth + 4
        }

        let timeText = CPTimeFormat.relative(item.lastUsedAt)
        let timeWidth = cpTextWidth(timeText, font: metaMediumFont)
        let timeX = rightEdge - timeWidth
        (timeText as NSString).draw(
            at: NSPoint(x: timeX, y: textY),
            withAttributes: [.font: metaMediumFont, .foregroundColor: metaSecondary]
        )

        let dotX = timeX - dotWidth - 5
        dot.draw(
            at: NSPoint(x: dotX, y: textY),
            withAttributes: [.font: metaMediumFont, .foregroundColor: metaTertiary]
        )

        let sourceRect = NSRect(x: cursor, y: textY, width: max(0, dotX - 5 - cursor), height: metaLineHeight + 2)
        if sourceRect.width > 20 {
            let source = (item.sourceApp?.isEmpty == false ? item.sourceApp ?? "" : "剪切板") as NSString
            let style = cpParagraphStyle(lineSpacing: 0, lineBreakMode: .byTruncatingTail, alignment: .left)
            source.draw(
                in: sourceRect,
                withAttributes: [
                    .font: metaFont,
                    .foregroundColor: metaSecondary,
                    .paragraphStyle: style
                ]
            )
        }
    }

    private func customTagPillWidth(_ tag: String?) -> CGFloat {
        guard let tag, !tag.isEmpty else { return 0 }
        let font = CPFont.bold(9.5)
        let textW = ceil((tag as NSString).size(withAttributes: [.font: font]).width)
        return min(116, textW + 12)
    }

    private func detailText(for item: ClipItem) -> String? {
        switch item.kind {
        case .text:
            guard let text = item.text else { return nil }
            return "\(text.count) 字"
        case .code:
            guard let text = item.text else { return nil }
            let lineCount = text.components(separatedBy: .newlines)
                .filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
                .count
            return "\(lineCount) 行"
        case .image:
            guard let width = item.pixelWidth, let height = item.pixelHeight else { return nil }
            return "\(width)×\(height)"
        case .link:
            return nil
        }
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
        guard let item else { return nil }
        let menu = NSMenu()

        if item.kind == .link {
            let openItem = NSMenuItem(title: "在浏览器中打开", action: #selector(openFromMenu), keyEquivalent: "")
            openItem.image = cpSymbol(named: "arrow.up.right", pointSize: 12, weight: .regular)
            openItem.target = self
            menu.addItem(openItem)
        }
        if item.kind == .code {
            let saveItem = NSMenuItem(title: "保存为文件…", action: #selector(saveFromMenu), keyEquivalent: "")
            saveItem.image = cpSymbol(named: "square.and.arrow.down", pointSize: 12, weight: .regular)
            saveItem.target = self
            menu.addItem(saveItem)
        }

        let copyItem = NSMenuItem(title: "复制", action: #selector(copyFromMenu), keyEquivalent: "")
        copyItem.image = cpSymbol(named: "doc.on.doc", pointSize: 12, weight: .regular)
        copyItem.target = self
        menu.addItem(copyItem)

        if hasExpandableContent {
            let toggleItem = NSMenuItem(
                title: isExpanded ? "收起全文" : "展开全文",
                action: #selector(toggleExpandFromMenu),
                keyEquivalent: ""
            )
            toggleItem.image = cpSymbol(named: isExpanded ? "chevron.up" : "chevron.down", pointSize: 12, weight: .regular)
            toggleItem.target = self
            menu.addItem(toggleItem)
        }

        menu.addItem(.separator())
        if item.isQuickReply {
            let editItem = NSMenuItem(title: "编辑快捷回复", action: #selector(editFromMenu), keyEquivalent: "")
            editItem.image = cpSymbol(named: "square.and.pencil", pointSize: 12, weight: .regular)
            editItem.target = self
            menu.addItem(editItem)
        }
        let quickReplyItem = NSMenuItem(
            title: item.isQuickReply ? "移出快捷回复" : "加入快捷回复",
            action: #selector(toggleQuickReplyFromMenu),
            keyEquivalent: ""
        )
        quickReplyItem.image = cpSymbol(named: item.isQuickReply ? "bookmark.fill" : "bookmark", pointSize: 12, weight: .regular)
        quickReplyItem.target = self
        menu.addItem(quickReplyItem)
        menu.addItem(.separator())
        let deleteItem = NSMenuItem(title: "删除", action: #selector(deleteFromMenu), keyEquivalent: "")
        deleteItem.image = cpSymbol(named: "trash", pointSize: 12, weight: .regular)
        deleteItem.target = self
        menu.addItem(deleteItem)

        return menu
    }

    @objc private func copyFromMenu() {
        guard let item else { return }
        onCopy?(item)
    }

    @objc private func openFromMenu() {
        guard let item else { return }
        onOpenLink?(item)
    }

    @objc private func saveFromMenu() {
        guard let item else { return }
        onSaveCode?(item)
    }

    @objc private func deleteFromMenu() {
        guard let item else { return }
        onDelete?(item)
    }

    @objc private func toggleQuickReplyFromMenu() {
        guard let item else { return }
        onToggleQuickReply?(item)
    }

    @objc private func editFromMenu() {
        guard let item else { return }
        onEdit?(item)
    }

    @objc private func toggleExpandFromMenu() {
        guard let item else { return }
        onToggleExpand?(item.id)
    }
}
