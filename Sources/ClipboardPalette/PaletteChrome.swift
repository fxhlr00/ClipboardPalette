import AppKit
import QuartzCore
import CoreText
import ClipboardCore

// MARK: - 弹窗底板

private final class BorderOverlayView: FlippedView {
    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.cornerRadius = 18
        layer?.borderWidth = 0.8
        updateBorder()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateBorder()
    }

    private func updateBorder() {
        cpResolveLayerColors {
            layer?.borderColor = NSColor.labelColor.withAlphaComponent(0.14).cgColor
        }
    }
}

/// 透明无边框窗口里的毛玻璃圆角底板。
final class PanelSurfaceView: FlippedView {
    private let effectView = NSVisualEffectView()
    private let borderView = BorderOverlayView(frame: .zero)

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.cornerRadius = 18
        layer?.masksToBounds = true
        layer?.backgroundColor = NSColor.clear.cgColor

        effectView.material = .popover
        effectView.blendingMode = .behindWindow
        effectView.state = .active
        effectView.autoresizingMask = [.width, .height]
        addSubview(effectView)

        borderView.autoresizingMask = [.width, .height]
        addSubview(borderView)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func layout() {
        super.layout()
        effectView.frame = bounds
        borderView.frame = bounds
    }
}

// MARK: - 搜索框

final class SearchBarView: FlippedView, NSTextFieldDelegate {
    let textField = NSTextField()

    var onQueryChange: ((String) -> Void)?
    var onClear: (() -> Void)?

    /// 非翻转内层容器：放大镜和标准 NSTextField 都放在里面，统一使用左下原点坐标。
    private let innerView = NSView()
    private let iconView = NSImageView()
    private let clearButton: IconButton
    private var isFocused = false
    private var showsClear = false

    override init(frame frameRect: NSRect) {
        clearButton = IconButton(
            symbolName: "xmark.circle.fill",
            pointSize: 13,
            weight: .regular,
            tint: NSColor.labelColor.withAlphaComponent(0.5),
            hoverFill: NSColor.labelColor.withAlphaComponent(0.08),
            hoverCornerRadius: 10,
            frame: .zero
        )
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.cornerRadius = 11
        layer?.masksToBounds = false

        innerView.autoresizingMask = []
        addSubview(innerView)

        iconView.imageScaling = .scaleNone
        iconView.image = cpSymbol(named: "magnifyingglass", pointSize: 13, weight: .semibold, color: .secondaryLabelColor)
        innerView.addSubview(iconView)

        // 使用原生 NSTextFieldCell，避免重写 select/edit 导致点击时的字段编辑器焦点被系统撤销。
        textField.isBordered = false
        textField.drawsBackground = false
        textField.focusRingType = .none
        textField.isEditable = true
        textField.isSelectable = true
        textField.usesSingleLineMode = true
        textField.cell?.wraps = false
        textField.cell?.isScrollable = true
        textField.cell?.truncatesLastVisibleLine = true
        textField.font = CPFont.regular(13.5)
        textField.textColor = .labelColor
        textField.delegate = self
        textField.placeholderAttributedString = NSAttributedString(
            string: "搜索剪切板历史…",
            attributes: [
                .font: CPFont.regular(13.5),
                .foregroundColor: NSColor.labelColor.withAlphaComponent(0.38)
            ]
        )
        textField.setAccessibilityLabel("搜索剪切板历史")
        innerView.addSubview(textField)

        clearButton.setAccessibilityLabel("清除搜索")
        clearButton.toolTip = "清除搜索"
        clearButton.onClick = { [weak self] in self?.onClear?() }
        clearButton.setVisible(false)
        addSubview(clearButton)

        updateShadow()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func setQuery(_ query: String, showsClear: Bool) {
        if textField.stringValue != query {
            textField.stringValue = query
            if let editor = textField.currentEditor() {
                editor.selectedRange = NSRange(location: query.utf16.count, length: 0)
            }
        }
        if self.showsClear != showsClear {
            self.showsClear = showsClear
            clearButton.setVisible(showsClear)
            needsLayout = true
            needsDisplay = true
        }
    }

    override func layout() {
        super.layout()
        let innerHeight: CGFloat = 22
        innerView.frame = NSRect(
            x: 0,
            y: floor((bounds.height - innerHeight) / 2),
            width: bounds.width,
            height: innerHeight
        )
        iconView.frame = NSRect(x: 11, y: 3, width: 16, height: 16)
        let rightInset: CGFloat = showsClear ? 34 : 11
        // y 微调：让未聚焦 placeholder（约 34.7pt）与聚焦文字/光标（约 35.2pt）都贴近正中心 35pt，聚焦不再上跳。
        textField.frame = NSRect(
            x: 33,
            y: -2.25,
            width: max(60, bounds.width - 33 - rightInset),
            height: innerHeight
        )
        clearButton.frame = NSRect(
            x: bounds.width - 10 - 22,
            y: floor((bounds.height - 22) / 2),
            width: 22,
            height: 22
        )
    }

    func controlTextDidBeginEditing(_ obj: Notification) {
        setFocused(true)
    }

    func controlTextDidEndEditing(_ obj: Notification) {
        setFocused(false)
    }

    func controlTextDidChange(_ obj: Notification) {
        onQueryChange?(textField.stringValue)
    }

    func syncFocusState() {
        setFocused(textField.currentEditor() != nil)
    }

    private func setFocused(_ focused: Bool) {
        guard isFocused != focused else { return }
        isFocused = focused
        iconView.image = cpSymbol(
            named: "magnifyingglass",
            pointSize: 13,
            weight: .semibold,
            color: focused ? .cpAccent : .secondaryLabelColor
        )
        updateShadow()
        needsDisplay = true
    }

    private func updateShadow() {
        cpResolveLayerColors {
            layer?.shadowOpacity = 1
            layer?.shadowRadius = isFocused ? 6 : 0
            layer?.shadowOffset = .zero
            layer?.shadowColor = (isFocused ? NSColor.cpAccent.withAlphaComponent(0.15) : NSColor.clear).cgColor
        }
    }

    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(textField)
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateShadow()
        iconView.image = cpSymbol(
            named: "magnifyingglass",
            pointSize: 13,
            weight: .semibold,
            color: isFocused ? .cpAccent : .secondaryLabelColor
        )
    }

    override func draw(_ dirtyRect: NSRect) {
        let path = NSBezierPath(roundedRect: bounds, xRadius: 11, yRadius: 11)
        NSColor.cpSearchFill.setFill()
        path.fill()

        let borderColor = isFocused
            ? NSColor.cpAccent.withAlphaComponent(0.58)
            : NSColor.labelColor.withAlphaComponent(0.07)
        borderColor.setStroke()
        path.lineWidth = isFocused ? 1.3 : 0.8
        path.stroke()
    }
}

// MARK: - 筛选标签

final class FilterChipView: FlippedView {
    let filter: ClipFilter
    var onClick: ((ClipFilter) -> Void)?

    private var count = 0
    private var isSelected = false
    private var isHovered = false
    private var isPressed = false
    private var trackingArea: NSTrackingArea?

    init(filter: ClipFilter) {
        self.filter = filter
        super.init(frame: .zero)
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    var preferredWidth: CGFloat {
        let attributed = NSAttributedString(
            string: "\(filter.title) \(count)",
            attributes: [.font: chipFont]
        )
        let line = CTLineCreateWithAttributedString(attributed)
        let ink = CTLineGetBoundsWithOptions(line, [.useGlyphPathBounds])
        return ceil(ink.width) + 18
    }

    private var chipFont: NSFont {
        isSelected ? CPFont.semibold(11) : CPFont.medium(11)
    }

    func configure(count: Int, isSelected: Bool) {
        self.count = count
        self.isSelected = isSelected
        if let shortcut = filter.shortcutKey {
            toolTip = "切换到\(filter.title)（⌘\(shortcut)）"
            setAccessibilityLabel("\(filter.title)筛选，共 \(count) 条，快捷键 Command \(shortcut)")
        } else {
            toolTip = "切换到\(filter.title)（⌘·）"
            setAccessibilityLabel("\(filter.title)筛选，共 \(count) 条，快捷键 Command ·")
        }
        needsDisplay = true
    }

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

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .pointingHand)
    }

    override func accessibilityPerformPress() -> Bool {
        onClick?(filter)
        return true
    }

    override func mouseEntered(with event: NSEvent) {
        isHovered = true
        needsDisplay = true
    }

    override func mouseExited(with event: NSEvent) {
        isHovered = false
        needsDisplay = true
    }

    override func mouseDown(with event: NSEvent) {
        isPressed = true
        needsDisplay = true
    }

    override func mouseUp(with event: NSEvent) {
        let inside = bounds.contains(convert(event.locationInWindow, from: nil))
        isPressed = false
        needsDisplay = true
        if inside { onClick?(filter) }
    }

    override func draw(_ dirtyRect: NSRect) {
        let path = NSBezierPath(roundedRect: bounds, xRadius: bounds.height / 2, yRadius: bounds.height / 2)

        if isSelected {
            NSGradient(colors: [NSColor.cpAccent, NSColor.cpAccentBright])?.draw(in: path, angle: 0)
            NSColor.white.withAlphaComponent(0.18).setStroke()
            path.lineWidth = 0.7
            path.stroke()
        } else {
            NSColor.cpChipFill.setFill()
            path.fill()
            if isHovered || isPressed {
                NSColor.labelColor.withAlphaComponent(isPressed ? 0.07 : 0.045).setFill()
                path.fill()
            }
            NSColor.labelColor.withAlphaComponent(0.045).setStroke()
            path.lineWidth = 0.7
            path.stroke()
        }

        let font = chipFont
        let titleColor = isSelected ? NSColor.white : NSColor.labelColor.withAlphaComponent(0.74)
        let countColor = isSelected
            ? NSColor.white.withAlphaComponent(0.82)
            : NSColor.labelColor.withAlphaComponent(0.50)
        // 类型名和数字使用同一字体、同一条基线，并按实际字形范围在胶囊内居中。
        let attributed = NSMutableAttributedString(
            string: filter.title,
            attributes: [.font: font, .foregroundColor: titleColor]
        )
        attributed.append(NSAttributedString(
            string: " ",
            attributes: [.font: font, .foregroundColor: titleColor]
        ))
        attributed.append(NSAttributedString(
            string: "\(count)",
            attributes: [.font: font, .foregroundColor: countColor]
        ))
        let line = CTLineCreateWithAttributedString(attributed)
        let ink = CTLineGetBoundsWithOptions(line, [.useGlyphPathBounds])
        let originX = (bounds.width - ink.width) / 2 - ink.minX
        let baselineY = (bounds.height + ink.maxY + ink.minY) / 2
        if let context = NSGraphicsContext.current?.cgContext {
            context.saveGState()
            context.textMatrix = CGAffineTransform(scaleX: 1, y: -1)
            context.translateBy(x: originX, y: baselineY)
            CTLineDraw(line, context)
            context.restoreGState()
        }
    }
}

final class FilterBarView: FlippedView {
    var onSelect: ((ClipFilter) -> Void)?

    private var chips: [FilterChipView] = []

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        for filter in ClipFilter.allCases {
            let chip = FilterChipView(filter: filter)
            chip.onClick = { [weak self] selected in self?.onSelect?(selected) }
            addSubview(chip)
            chips.append(chip)
        }
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func configure(counts: [ClipFilter: Int], selected: ClipFilter) {
        for chip in chips {
            chip.configure(count: counts[chip.filter] ?? 0, isSelected: chip.filter == selected)
        }
        needsLayout = true
        layoutChips()
    }

    override func layout() {
        super.layout()
        layoutChips()
    }

    private func layoutChips() {
        let gap: CGFloat = 4
        let widths = chips.map(\.preferredWidth)
        let totalWidth = widths.reduce(0, +) + gap * CGFloat(max(0, chips.count - 1))
        let available = max(bounds.width, 0)
        let overflow = max(0, totalWidth - available)
        let visibleCount = max(1, chips.count - 1)
        let gapReduction = overflow > 0 ? min(gap, overflow / CGFloat(visibleCount)) : 0
        var x: CGFloat = 0
        for (index, chip) in chips.enumerated() {
            chip.frame = NSRect(x: x, y: 10, width: widths[index], height: 26)
            x += widths[index] + gap - gapReduction
        }
    }
}

// MARK: - 空状态

final class EmptyHintView: FlippedView {
    private var iconName = "doc.on.clipboard"
    private var title = "剪切板空闲中"

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        setAccessibilityElement(true)
        setAccessibilityRole(.staticText)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func configure(iconName: String, title: String) {
        self.iconName = iconName
        self.title = title
        setAccessibilityLabel(title)
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        let iconCircleSize: CGFloat = 68
        let titleFont = CPFont.medium(12.5)
        let titleHeight = cpLineHeight(for: titleFont)
        let spacing: CGFloat = 14
        let totalHeight = iconCircleSize + spacing + titleHeight
        let top = floor((bounds.height - totalHeight) / 2) - 6
        let centerX = bounds.midX

        let circleRect = NSRect(x: centerX - iconCircleSize / 2, y: top, width: iconCircleSize, height: iconCircleSize)
        let circlePath = NSBezierPath(ovalIn: circleRect)
        NSColor.labelColor.withAlphaComponent(0.055).setFill()
        circlePath.fill()
        NSColor.labelColor.withAlphaComponent(0.07).setStroke()
        circlePath.lineWidth = 0.8
        circlePath.stroke()

        if let icon = cpSymbol(named: iconName, pointSize: 26, weight: .medium, color: NSColor.secondaryLabelColor) {
            icon.draw(
                in: NSRect(x: centerX - 16, y: top + iconCircleSize / 2 - 16, width: 32, height: 32),
                from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil
            )
        }

        let titleWidth = cpTextWidth(title, font: titleFont)
        (title as NSString).draw(
            at: NSPoint(x: floor(centerX - titleWidth / 2), y: top + iconCircleSize + spacing),
            withAttributes: [.font: titleFont, .foregroundColor: NSColor.secondaryLabelColor]
        )
    }
}
