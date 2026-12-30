import AppKit
import CoreGraphics
import ClipboardCore

/// 混排快捷回复的「分段多次粘贴」协调器：
/// - 正常复制混排快捷回复时写入标准剪贴板并记下内容与 changeCount（标记当前可分段粘贴）。
/// - 用户在任意目标输入框按普通 ⌘V 且剪贴板仍是这份内容时，拦截原按键，按结构顺序依次粘贴各段（文字段/图片段）。
/// - 分段期间临时抑制历史捕获；完成后恢复完整剪贴板，因此可以在多个不同应用连续按 ⌘V 多次粘贴。
/// - 需要“辅助功能”权限用于 CGEventTap；未授权时每 2 秒自动重试，开启权限后无需重启即生效。
final class MultiStagePasteCoordinator: NSObject {
    private enum Segment {
        case text(String)
        case image(Data)
    }

    private weak var monitor: ClipboardMonitor?
    private let pasteboard = NSPasteboard.general
    private let magicSourceTag: Int64 = 0x51504C54 // 'QPLT'

    private var originalParts: [QuickReplyDraft] = []
    private var segments: [Segment] = []
    private var armedChangeCount: Int = 0
    private var isPasting = false

    private var eventTap: CFMachPort?
    private var runLoopSource: CFRunLoopSource?
    private var permissionTimer: Timer?

    init(monitor: ClipboardMonitor) {
        self.monitor = monitor
        super.init()
    }

    func start() {
        installTapIfPossible()
        permissionTimer?.invalidate()
        permissionTimer = Timer(timeInterval: 2.0, repeats: true) { [weak self] _ in
            guard let self else { return }
            if self.eventTap == nil {
                self.installTapIfPossible()
            } else if !AXIsProcessTrusted() {
                self.removeTap()
            }
        }
        RunLoop.main.add(permissionTimer!, forMode: .common)
    }

    func stop() {
        permissionTimer?.invalidate()
        permissionTimer = nil
        removeTap()
    }

    /// 复制混排快捷回复后激活标记。
    func arm(parts: [QuickReplyDraft]) {
        var built: [Segment] = []
        for part in parts {
            switch part {
            case .text(let s):
                let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !t.isEmpty else { continue }
                if case .text(let prev) = built.last {
                    built[built.count - 1] = .text(prev + "\n" + t)
                } else {
                    built.append(.text(t))
                }
            case .image(let d):
                guard !d.isEmpty else { continue }
                built.append(.image(d))
            }
        }
        let hasText = built.contains { if case .text = $0 { return true }; return false }
        let hasImage = built.contains { if case .image = $0 { return true }; return false }
        guard hasText && hasImage else {
            disarm()
            return
        }
        originalParts = parts
        segments = built
        armedChangeCount = pasteboard.changeCount
    }

    func disarm() {
        originalParts = []
        segments = []
        armedChangeCount = 0
    }

    var isAccessibilityTrusted: Bool {
        AXIsProcessTrusted()
    }

    /// 触发一次系统辅助功能授权提示（仅未授权时）。
    func requestAccessibilityPromptIfNeeded() {
        guard !AXIsProcessTrusted() else { return }
        let opts = ["AXTrustedCheckOptionPrompt": true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(opts)
    }

    private func installTapIfPossible() {
        guard eventTap == nil, AXIsProcessTrusted() else { return }
        let mask: CGEventMask = CGEventMask(1) << CGEventType.keyDown.rawValue
        let userInfo = Unmanaged.passUnretained(self).toOpaque()
        guard let tap = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            options: .defaultTap,
            eventsOfInterest: mask,
            callback: multiStageTapCallback,
            userInfo: userInfo
        ) else { return }
        eventTap = tap
        let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
        runLoopSource = source
        if let source {
            CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        }
        CGEvent.tapEnable(tap: tap, enable: true)
    }

    private func removeTap() {
        if let runLoopSource {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), runLoopSource, .commonModes)
            self.runLoopSource = nil
        }
        if let eventTap {
            CGEvent.tapEnable(tap: eventTap, enable: false)
            self.eventTap = nil
        }
    }

    fileprivate func handleTapDisabled() {
        if let eventTap {
            CGEvent.tapEnable(tap: eventTap, enable: true)
        }
    }

    fileprivate func shouldIntercept(_ event: CGEvent) -> Bool {
        guard !segments.isEmpty, !isPasting, eventTap != nil, AXIsProcessTrusted() else { return false }
        guard event.type == .keyDown else { return false }
        guard event.getIntegerValueField(.keyboardEventKeycode) == 9 else { return false } // 'V'
        guard event.getIntegerValueField(.eventSourceUserData) != magicSourceTag else { return false }
        let flags = event.flags.intersection([.maskCommand, .maskShift, .maskAlternate, .maskControl])
        guard flags == .maskCommand else { return false } // 仅普通 ⌘V，不含 ⌘⇧V / ⌥⌘V 等
        guard pasteboard.changeCount == armedChangeCount else { return false }
        let frontID = NSWorkspace.shared.frontmostApplication?.bundleIdentifier
        guard let frontID, frontID != Bundle.main.bundleIdentifier else { return false }
        return true
    }

    fileprivate func triggerPaste() {
        DispatchQueue.main.async { [weak self] in
            self?.runSegments()
        }
    }

    private func runSegments() {
        guard !isPasting, !segments.isEmpty else { return }
        isPasting = true
        monitor?.suppressCapture = true
        pasteNext(index: 0)
    }

    private func pasteNext(index: Int) {
        guard index < segments.count else {
            finishSequence()
            return
        }
        writeSegmentToPasteboard(segments[index])
        postCommandV()
        // 每段之间留 0.38s 让目标应用完成一次粘贴（图片和富文本加载需要一点时间）
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.38) { [weak self] in
            self?.pasteNext(index: index + 1)
        }
    }

    private func writeSegmentToPasteboard(_ segment: Segment) {
        pasteboard.clearContents()
        switch segment {
        case .text(let s):
            pasteboard.setString(s, forType: .string)
        case .image(let png):
            pasteboard.setData(png, forType: .png)
            if let rep = NSBitmapImageRep(data: png),
               let tiff = rep.representation(using: .tiff, properties: [:]) {
                pasteboard.setData(tiff, forType: .tiff)
            }
        }
        monitor?.markCurrentChangeHandled()
    }

    private func finishSequence() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [weak self] in
            guard let self else { return }
            // 恢复完整混排剪贴板，用户可在别的窗口继续按 ⌘V 分段粘贴
            _ = self.monitor?.writeQuickReply(parts: self.originalParts)
            self.monitor?.suppressCapture = false
            self.armedChangeCount = self.pasteboard.changeCount
            self.isPasting = false
        }
    }

    private func postCommandV() {
        let src = CGEventSource(stateID: .hidSystemState)
        if let down = CGEvent(keyboardEventSource: src, virtualKey: 9, keyDown: true) {
            down.flags = .maskCommand
            down.setIntegerValueField(.eventSourceUserData, value: magicSourceTag)
            down.post(tap: .cgSessionEventTap)
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.04) { [weak self] in
            guard let self, let up = CGEvent(keyboardEventSource: CGEventSource(stateID: .hidSystemState), virtualKey: 9, keyDown: false) else { return }
            up.flags = .maskCommand
            up.setIntegerValueField(.eventSourceUserData, value: self.magicSourceTag)
            up.post(tap: .cgSessionEventTap)
        }
    }
}

private func multiStageTapCallback(
    _ proxy: CGEventTapProxy,
    _ type: CGEventType,
    _ event: CGEvent,
    _ userInfo: UnsafeMutableRawPointer?
) -> Unmanaged<CGEvent>? {
    guard let userInfo else { return Unmanaged.passUnretained(event) }
    let coordinator = Unmanaged<MultiStagePasteCoordinator>.fromOpaque(userInfo).takeUnretainedValue()

    if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
        coordinator.handleTapDisabled()
        return Unmanaged.passUnretained(event)
    }
    guard type == .keyDown else { return Unmanaged.passUnretained(event) }

    if coordinator.shouldIntercept(event) {
        coordinator.triggerPaste()
        return nil // 吞掉原始 ⌘V，改由分段流程发送
    }
    return Unmanaged.passUnretained(event)
}
