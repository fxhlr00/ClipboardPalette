import AppKit
import QuartzCore

/// 统一使用左上角为原点的坐标系。
class FlippedView: NSView {
    override var isFlipped: Bool { true }
}

final class HairlineView: FlippedView {
    override func draw(_ dirtyRect: NSRect) {
        NSColor.cpHairline.setFill()
        bounds.fill()
    }
}

class ClosureButton: NSButton {
    var onClick: (() -> Void)?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        isBordered = false
        setButtonType(.momentaryChange)
        target = self
        action = #selector(handleClick)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    @objc private func handleClick() {
        onClick?()
    }
}

/// 用于“更多”、删除、清除搜索等位置的图标按钮。
final class IconButton: ClosureButton {
    private var symbolName: String
    private let pointSize: CGFloat
    private let weight: NSFont.Weight
    private let hoverCornerRadius: CGFloat
    private let restingFillColor: NSColor
    private let hoverFillColor: NSColor
    private var tintColor: NSColor
    private var isHovered = false
    private var trackingArea: NSTrackingArea?

    init(symbolName: String,
         pointSize: CGFloat,
         weight: NSFont.Weight = .semibold,
         tint: NSColor,
         restingFill: NSColor = .clear,
         hoverFill: NSColor = NSColor.labelColor.withAlphaComponent(0.10),
         hoverCornerRadius: CGFloat = 6,
         frame: NSRect) {
        self.symbolName = symbolName
        self.pointSize = pointSize
        self.weight = weight
        self.tintColor = tint
        self.restingFillColor = restingFill
        self.hoverFillColor = hoverFill
        self.hoverCornerRadius = hoverCornerRadius
        super.init(frame: frame)

        wantsLayer = true
        layer?.cornerRadius = hoverCornerRadius
        layer?.backgroundColor = NSColor.clear.cgColor
        imageScaling = .scaleNone
        imagePosition = .imageOnly
        contentTintColor = tint
        configureImage()
        updateHoverBackground()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func configureImage() {
        let image = NSImage(systemSymbolName: symbolName, accessibilityDescription: nil)
        image?.isTemplate = true
        self.image = image
    }

    func update(tint: NSColor, symbolName: String? = nil) {
        tintColor = tint
        contentTintColor = tint
        if let symbolName, symbolName != self.symbolName {
            self.symbolName = symbolName
            configureImage()
        }
    }

    func setVisible(_ visible: Bool) {
        isHidden = !visible
        isEnabled = visible
        if !visible {
            isHovered = false
            updateHoverBackground()
        }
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

    override func mouseEntered(with event: NSEvent) {
        isHovered = true
        updateHoverBackground()
    }

    override func mouseExited(with event: NSEvent) {
        isHovered = false
        updateHoverBackground()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateHoverBackground()
    }

    private func updateHoverBackground() {
        cpResolveLayerColors {
            layer?.backgroundColor = (isHovered ? hoverFillColor : restingFillColor).cgColor
        }
    }
}
