import Carbon.HIToolbox
import Foundation

/// 全局快捷键，基于 Carbon RegisterEventHotKey，不需要任何系统权限。
final class Hotkey {
    private static var actions: [UInt32: () -> Void] = [:]
    private static var handlerInstalled = false
    private static var nextID: UInt32 = 1

    private var ref: EventHotKeyRef?
    private let id: UInt32

    /// 注册失败（通常是和别的应用的全局快捷键冲突）时返回 nil。
    init?(keyCode: UInt32, modifiers: UInt32, action: @escaping () -> Void) {
        Hotkey.installHandlerIfNeeded()
        id = Hotkey.nextID
        Hotkey.nextID += 1
        let hotKeyID = EventHotKeyID(signature: OSType(0x5450_4654), id: id) // 'TPFT'
        let status = RegisterEventHotKey(keyCode, modifiers, hotKeyID, GetApplicationEventTarget(), 0, &ref)
        guard status == noErr, ref != nil else { return nil }
        Hotkey.actions[id] = action
    }

    deinit {
        if let ref { UnregisterEventHotKey(ref) }
        Hotkey.actions[id] = nil
    }

    private static func installHandlerIfNeeded() {
        guard !handlerInstalled else { return }
        handlerInstalled = true
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, event, _ in
            var hk = EventHotKeyID()
            let err = GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                                        nil, MemoryLayout<EventHotKeyID>.size, nil, &hk)
            if err == noErr, let action = Hotkey.actions[hk.id] {
                DispatchQueue.main.async(execute: action)
            }
            return noErr
        }, 1, &spec, nil, nil)
    }
}
