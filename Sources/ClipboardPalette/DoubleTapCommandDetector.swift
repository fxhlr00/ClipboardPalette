import AppKit
import CoreGraphics
import ClipboardCore

/// 监听全局“快速按两次单个 Command 键”（双击 Command）手势。
/// 通过 flagsChanged 跟踪左右 Command（55 / 54）的按下与松开，并排除按住期间夹杂其他键的快捷键操作。
final class DoubleTapCommandDetector {
    var onDoubleTap: (() -> Void)?

    private var state = CommandDoubleTapState(maxInterval: 0.35)
    private var timer: Timer?
    private var monitors: [Any] = []
    private var workspaceObserver: NSObjectProtocol?
    private var isRunning = false

    private var leftDown = false
    private var rightDown = false
    private var leftPressClean = false
    private var rightPressClean = false
    private var lastFlagsEvent = Date.distantPast

    private let leftKeyCode: UInt16 = 55
    private let rightKeyCode: UInt16 = 54
    private let leftCGKeyCode: CGKeyCode = 55
    private let rightCGKeyCode: CGKeyCode = 54

    func start() {
        guard !isRunning else { return }
        isRunning = true

        if let globalFlags = NSEvent.addGlobalMonitorForEvents(matching: [.flagsChanged], handler: { [weak self] event in
            self?.handleFlags(event)
        }) {
            monitors.append(globalFlags)
        }
        if let localFlags = NSEvent.addLocalMonitorForEvents(matching: [.flagsChanged], handler: { [weak self] event in
            self?.handleFlags(event)
            return event
        }) {
            monitors.append(localFlags)
        }
        if let globalKeys = NSEvent.addGlobalMonitorForEvents(matching: [.keyDown, .keyUp], handler: { [weak self] _ in
            self?.markDirty()
        }) {
            monitors.append(globalKeys)
        }
        if let localKeys = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .keyUp], handler: { [weak self] event in
            // 若按住的是 ⌘ 数字快捷键本身，视为组合键，不触发双击。
            self?.markDirty()
            return event
        }) {
            monitors.append(localKeys)
        }

        let newTimer = Timer(timeInterval: 0.03, repeats: true) { [weak self] _ in
            self?.pollFallback()
        }
        RunLoop.main.add(newTimer, forMode: .common)
        timer = newTimer

        workspaceObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didDeactivateApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.resetHoldState(keepTapHistory: false)
        }
    }

    func stop() {
        guard isRunning else { return }
        isRunning = false
        timer?.invalidate()
        timer = nil
        for monitor in monitors { NSEvent.removeMonitor(monitor) }
        monitors.removeAll()
        if let workspaceObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(workspaceObserver)
            self.workspaceObserver = nil
        }
        resetHoldState(keepTapHistory: false)
    }

    deinit {
        stop()
    }

    // MARK: - 事件处理

    private func handleFlags(_ event: NSEvent) {
        guard isRunning else { return }
        let keyCode = event.keyCode
        lastFlagsEvent = Date()

        let commandNowDown = event.modifierFlags.contains(.command)
        if keyCode == leftKeyCode || keyCode == rightKeyCode {
            if commandNowDown {
                if keyCode == leftKeyCode && !leftDown {
                    leftDown = true
                    leftPressClean = !rightDown
                } else if keyCode == rightKeyCode && !rightDown {
                    rightDown = true
                    rightPressClean = !leftDown
                } else if keyCode == leftKeyCode {
                    // 同一个键重复 down 事件不改变状态
                    leftDown = true
                }
                return
            }
            // Command 松开（无 Command 修饰位）
            var releasedClean = false
            if keyCode == leftKeyCode, leftDown {
                leftDown = false
                releasedClean = leftPressClean && !rightDown
                leftPressClean = false
            } else if keyCode == rightKeyCode, rightDown {
                rightDown = false
                releasedClean = rightPressClean && !leftDown
                rightPressClean = false
            } else {
                leftDown = false
                rightDown = false
            }
            if releasedClean { handleCleanRelease() }
            return
        }

        // Shift / Option / Control 或 Fn 变化：若此时 Command 按住，视为修饰键组合，不作双击计数。
        if leftDown || rightDown {
            leftPressClean = false
            rightPressClean = false
        }
        if !commandNowDown && !leftDown && !rightDown {
            leftPressClean = false
            rightPressClean = false
        }
    }

    private func markDirty() {
        guard isRunning else { return }
        if leftDown || rightDown {
            leftPressClean = false
            rightPressClean = false
        } else {
            // 没有按住 Command 时的普通按键不干扰已经记录的第一次点击
            // （例如按下 C 再按 Command 不常见，但避免连续打字误触可一并清理间隔内的计数）
        }
    }

    private func handleCleanRelease() {
        if state.registerCleanRelease(at: Date()) {
            DispatchQueue.main.async { [weak self] in
                self?.onDoubleTap?()
            }
        }
    }

    // MARK: - 无事件通道时的兜底轮询

    private func pollFallback() {
        guard isRunning else { return }
        if Date().timeIntervalSince(lastFlagsEvent) < 1.5 { return }

        let flags = CGEventSource.flagsState(.combinedSessionState)
        let cmdHeld = CGEventSource.keyState(.combinedSessionState, key: leftCGKeyCode) ||
                      CGEventSource.keyState(.combinedSessionState, key: rightCGKeyCode)
        let otherModifiers = flags.intersection([.maskShift, .maskAlternate, .maskControl]).isEmpty == false

        if cmdHeld {
            if !leftDown {
                leftDown = true
                leftPressClean = !otherModifiers
            } else if otherModifiers {
                leftPressClean = false
            }
        } else {
            if leftDown || rightDown {
                let clean = (leftDown && leftPressClean) || (rightDown && rightPressClean)
                leftDown = false
                rightDown = false
                leftPressClean = false
                rightPressClean = false
                if clean { handleCleanRelease() }
            }
        }
    }

    private func resetHoldState(keepTapHistory: Bool) {
        leftDown = false
        rightDown = false
        leftPressClean = false
        rightPressClean = false
        if !keepTapHistory { state.reset() }
    }
}
