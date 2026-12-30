import AppKit
import ClipboardCore

/// 复制成功后的卡片提示：直接显示刚才复制的那张卡片（带蓝色选中边框），
/// 浮在原列表顶部位置短暂停留后消失，不抢占焦点、不拦截鼠标。
final class CopyToastController {
    private var panel: NSPanel?
    private var cardView: ClipRowView?
    private var dismissTimer: Timer?
    private var generation = 0

    private let cardWidth: CGFloat = 388
    private let padding: CGFloat = 10

    func showCard(item: ClipItem, displayIndex: Int, imageURL: URL?, near referenceFrame: CGRect?) {
        dismissTimer?.invalidate()
        dismissTimer = nil
        generation += 1
        let currentGeneration = generation

        let card = ClipRowView(frame: .zero)
        card.centersImageHorizontally = true
        card.configure(
            item: item,
            isSelected: true,
            isExpanded: false,
            displayIndex: max(1, displayIndex),
            imageURL: imageURL,
            rowWidth: cardWidth,
            onCopy: { _ in },
            onOpenLink: { _ in },
            onSaveCode: { _ in },
            onDelete: { _ in }
        )
        let cardHeight = card.preferredHeight
        card.frame = NSRect(x: padding, y: padding, width: cardWidth, height: cardHeight)
        card.layout()
        card.layoutSubtreeIfNeeded()

        let panelWidth = cardWidth + padding * 2
        let panelHeight = cardHeight + padding * 2

        if panel == nil {
            createPanel(width: panelWidth, height: panelHeight)
        }
        guard let panel else { return }
        panel.contentView?.subviews.forEach { $0.removeFromSuperview() }
        panel.contentView?.addSubview(card)
        cardView = card

        let origin = computeOrigin(panelWidth: panelWidth, panelHeight: panelHeight, referenceFrame: referenceFrame)
        panel.setFrame(NSRect(x: origin.x, y: origin.y, width: panelWidth, height: panelHeight), display: true)
        panel.alphaValue = 1
        panel.orderFrontRegardless()

        // 使用 common 模式的 Timer，避免菜单/鼠标跟踪期间主队列延迟导致卡片迟迟不消失。
        let timer = Timer(timeInterval: 1.1, repeats: false) { [weak self] _ in
            guard let self, self.generation == currentGeneration else { return }
            self.beginDismiss()
        }
        RunLoop.main.add(timer, forMode: .common)
        dismissTimer = timer
    }

    private func beginDismiss() {
        dismissTimer?.invalidate()
        dismissTimer = nil
        guard let panel else { return }
        panel.orderOut(nil)
        panel.alphaValue = 1
    }

    private func computeOrigin(panelWidth: CGFloat, panelHeight: CGFloat, referenceFrame: CGRect?) -> NSPoint {
        if let reference = referenceFrame, reference.width > 0 {
            // 放在原弹窗右上角：卡片右边缘、顶部分别距原弹窗右边缘、顶边内缩约 16pt。
            let origin = CGPoint(
                x: reference.maxX - panelWidth - 6,
                y: reference.maxY - panelHeight - 6
            )
            let screen = NSScreen.screens.first(where: { $0.visibleFrame.intersects(reference) }) ?? NSScreen.main
            let safe = (screen?.visibleFrame ?? CGRect(x: 0, y: 0, width: 1600, height: 1000)).insetBy(dx: 12, dy: 12)
            let x = min(max(origin.x, safe.minX), max(safe.minX, safe.maxX - panelWidth))
            let y = min(max(origin.y, safe.minY), max(safe.minY, safe.maxY - panelHeight))
            return NSPoint(x: x, y: y)
        }
        let screen = NSScreen.main ?? NSScreen.screens[0]
        return NSPoint(
            x: screen.visibleFrame.maxX - panelWidth - 24,
            y: screen.visibleFrame.maxY - panelHeight - 24
        )
    }

    private func createPanel(width: CGFloat, height: CGFloat) {
        let panel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: width, height: height),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.level = .floating
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.hidesOnDeactivate = false
        panel.ignoresMouseEvents = true
        panel.isReleasedWhenClosed = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        self.panel = panel
    }
}
