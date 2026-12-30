import Carbon
import AppKit

/// 注册系统级全局快捷键 ⌘1～⌘4（Carbon RegisterEventHotKey）。
/// 不依赖辅助功能权限，可在任意前台应用下直接呼出并进入对应分类。
final class HotKeyManager {
    fileprivate let signature: OSType = 0x43485043 // 'CHPC'
    fileprivate var handler: ((Int) -> Void)?

    private var hotKeyRefs: [EventHotKeyRef] = []
    private var eventHandlerRef: EventHandlerRef?
    private var registeredIDs: [UInt32] = []

    /// 注册 ⌘1～⌘4，回调参数为数字 1～4。
    @discardableResult
    func register(handler: @escaping (Int) -> Void) -> Bool {
        unregister()
        self.handler = handler

        var eventType = EventTypeSpec(
            eventClass: OSType(kEventClassKeyboard),
            eventKind: UInt32(kEventHotKeyPressed)
        )
        let installStatus = InstallEventHandler(
            GetApplicationEventTarget(),
            clipboardHotKeyCallback,
            1,
            &eventType,
            Unmanaged.passUnretained(self).toOpaque(),
            &eventHandlerRef
        )
        guard installStatus == noErr else {
            unregister()
            return false
        }

        let keyCodes: [(id: UInt32, code: UInt32)] = [
            (0, UInt32(kVK_ANSI_Grave)), // ` / · 键（数字 1 左侧）：快捷回复
            (1, UInt32(kVK_ANSI_1)),
            (2, UInt32(kVK_ANSI_2)),
            (3, UInt32(kVK_ANSI_3)),
            (4, UInt32(kVK_ANSI_4))
        ]

        for entry in keyCodes {
            var hotKeyID = EventHotKeyID(signature: signature, id: entry.id)
            var hotKeyRef: EventHotKeyRef?
            let status = RegisterEventHotKey(
                entry.code,
                UInt32(cmdKey),
                hotKeyID,
                GetApplicationEventTarget(),
                0,
                &hotKeyRef
            )
            if status == noErr, let hotKeyRef {
                hotKeyRefs.append(hotKeyRef)
                registeredIDs.append(entry.id)
            } else {
                let label = entry.id == 0 ? "⌘·" : "⌘\(entry.id)"
                NSLog("ClipboardPalette: 无法注册全局快捷键 \(label)，可能已被其他应用占用。")
            }
        }

        // 至少有一个热键注册成功即视为可用；失败的部分保留本地按键兜底。
        return !hotKeyRefs.isEmpty
    }

    fileprivate func fire(id: UInt32) {
        handler?(Int(id))
    }

    func unregister() {
        for ref in hotKeyRefs {
            UnregisterEventHotKey(ref)
        }
        hotKeyRefs.removeAll()
        registeredIDs.removeAll()
        if let eventHandlerRef {
            RemoveEventHandler(eventHandlerRef)
            self.eventHandlerRef = nil
        }
        handler = nil
    }

    deinit {
        unregister()
    }
}

private func clipboardHotKeyCallback(
    _ nextHandler: EventHandlerCallRef?,
    _ event: EventRef?,
    _ userData: UnsafeMutableRawPointer?
) -> OSStatus {
    guard let event, let userData else { return OSStatus(eventNotHandledErr) }

    var hotKeyID = EventHotKeyID()
    let status = GetEventParameter(
        event,
        EventParamName(kEventParamDirectObject),
        EventParamType(typeEventHotKeyID),
        nil,
        MemoryLayout<EventHotKeyID>.size,
        nil,
        &hotKeyID
    )
    guard status == noErr else { return status }

    let manager = Unmanaged<HotKeyManager>.fromOpaque(userData).takeUnretainedValue()
    guard hotKeyID.signature == manager.signature else { return OSStatus(eventNotHandledErr) }

    let id = hotKeyID.id
    DispatchQueue.main.async {
        manager.fire(id: id)
    }
    return noErr
}
