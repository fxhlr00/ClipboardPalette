import AppKit
import ApplicationServices
import ClipboardCore

/// 找到当前使用的外部应用及其最前面的普通窗口，供弹窗定位使用。
final class WindowAnchorService {
    private let ownPID = ProcessInfo.processInfo.processIdentifier
    private weak var lastExternalApp: NSRunningApplication?
    private var activationObserver: NSObjectProtocol?
    private var terminationObserver: NSObjectProtocol?

    init() {
        if let front = NSWorkspace.shared.frontmostApplication, front.processIdentifier != ownPID {
            lastExternalApp = front
        }
        activationObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] note in
            guard let self,
                  let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
                  app.processIdentifier != self.ownPID else { return }
            self.lastExternalApp = app
        }
        terminationObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didTerminateApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] note in
            guard let self,
                  let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication else { return }
            if app.processIdentifier == self.lastExternalApp?.processIdentifier {
                self.lastExternalApp = nil
            }
        }
    }

    deinit {
        if let activationObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(activationObserver)
        }
        if let terminationObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(terminationObserver)
        }
    }

    /// 当前使用的外部应用；如果前台就是自己，则取最近一次激活的外部应用。
    func targetApplication() -> NSRunningApplication? {
        if let front = NSWorkspace.shared.frontmostApplication, front.processIdentifier != ownPID {
            lastExternalApp = front
            return front
        }
        guard let app = lastExternalApp, !app.isTerminated else { return nil }
        return app
    }

    /// 目标应用最前面普通窗口的 AppKit 坐标（左下角原点）。
    func targetWindowFrame(for app: NSRunningApplication?) -> CGRect? {
        guard let app else { return nil }
        let pid = app.processIdentifier
        if let axFrame = focusedWindowFrameAX(pid: pid) {
            return axFrame
        }
        return windowFrameCG(pid: pid)
    }

    /// 解析当前使用窗口：先按目标应用取焦点窗口，失败时取屏幕上最前面的外部普通窗口。
    func resolveTarget() -> (app: NSRunningApplication?, frame: CGRect?) {
        if let app = targetApplication(), let frame = targetWindowFrame(for: app) {
            return (app, frame)
        }
        if let fallback = topmostExternalWindow() {
            let app = NSRunningApplication(processIdentifier: fallback.pid) ?? targetApplication()
            if let app, app.processIdentifier != ownPID {
                lastExternalApp = app
            }
            return (app, fallback.frame)
        }
        return (targetApplication(), nil)
    }

    // 优先使用辅助功能接口读取“焦点窗口”；未授权时自动退回窗口列表。
    private func focusedWindowFrameAX(pid: pid_t) -> CGRect? {
        guard AXIsProcessTrusted() else { return nil }
        let appElement = AXUIElementCreateApplication(pid)
        for attribute in [kAXFocusedWindowAttribute, kAXMainWindowAttribute] {
            var value: CFTypeRef?
            let result = AXUIElementCopyAttributeValue(appElement, attribute as CFString, &value)
            guard result == .success,
                  let value,
                  CFGetTypeID(value) == AXUIElementGetTypeID() else { continue }
            let window = unsafeBitCast(value, to: AXUIElement.self)
            guard let rawFrame = frameForAXWindow(window),
                  rawFrame.width >= 100,
                  rawFrame.height >= 80 else { continue }
            return appKitRect(fromQuartzRect: rawFrame)
        }
        return nil
    }

    private func frameForAXWindow(_ window: AXUIElement) -> CGRect? {
        guard let positionValue = axValue(window, attribute: kAXPositionAttribute),
              let sizeValue = axValue(window, attribute: kAXSizeAttribute) else { return nil }
        var position = CGPoint.zero
        var size = CGSize.zero
        guard AXValueGetValue(positionValue, .cgPoint, &position),
              AXValueGetValue(sizeValue, .cgSize, &size) else { return nil }
        return CGRect(origin: position, size: size)
    }

    private func axValue(_ element: AXUIElement, attribute: String) -> AXValue? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success,
              let value,
              CFGetTypeID(value) == AXValueGetTypeID() else { return nil }
        return unsafeBitCast(value, to: AXValue.self)
    }

    private func windowFrameCG(pid: pid_t) -> CGRect? {
        guard let list = CGWindowListCopyWindowInfo(
            [.optionOnScreenOnly, .excludeDesktopElements],
            kCGNullWindowID
        ) as? [[String: Any]] else { return nil }

        for info in list {
            guard let ownerPID = (info[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value,
                  ownerPID == pid else { continue }
            guard let layer = (info[kCGWindowLayer as String] as? NSNumber)?.intValue,
                  layer == 0 else { continue }
            if let alpha = (info[kCGWindowAlpha as String] as? NSNumber)?.doubleValue, alpha <= 0.01 {
                continue
            }
            guard let dict = info[kCGWindowBounds as String] as? NSDictionary,
                  let rawFrame = CGRect(dictionaryRepresentation: dict),
                  rawFrame.width >= 100,
                  rawFrame.height >= 80 else { continue }
            return appKitRect(fromQuartzRect: rawFrame)
        }
        return nil
    }

    private func topmostExternalWindow() -> (pid: pid_t, frame: CGRect)? {
        guard let list = CGWindowListCopyWindowInfo(
            [.optionOnScreenOnly, .excludeDesktopElements],
            kCGNullWindowID
        ) as? [[String: Any]] else { return nil }

        let ignoredOwners: Set<String> = [
            "剪贴板", "Dock", "Window Server", "SystemUIServer", "Control Center",
            "Notification Center", "Spotlight", "Wallpaper", "TextInputMenuAgent"
        ]

        for info in list {
            guard let ownerPID = (info[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value,
                  ownerPID != ownPID else { continue }
            guard let layer = (info[kCGWindowLayer as String] as? NSNumber)?.intValue,
                  layer == 0 else { continue }
            let ownerName = info[kCGWindowOwnerName as String] as? String ?? ""
            if ignoredOwners.contains(ownerName) { continue }
            if let alpha = (info[kCGWindowAlpha as String] as? NSNumber)?.doubleValue, alpha <= 0.01 {
                continue
            }
            guard let dict = info[kCGWindowBounds as String] as? NSDictionary,
                  let rawFrame = CGRect(dictionaryRepresentation: dict),
                  rawFrame.width >= 200,
                  rawFrame.height >= 120 else { continue }
            return (ownerPID, appKitRect(fromQuartzRect: rawFrame))
        }
        return nil
    }

    private func appKitRect(fromQuartzRect rect: CGRect) -> CGRect {
        let primaryHeight = NSScreen.screens.first?.frame.maxY ?? 0
        return PanelPlacement.screenRect(fromCGWindowBounds: rect, primaryScreenHeight: primaryHeight)
    }
}
