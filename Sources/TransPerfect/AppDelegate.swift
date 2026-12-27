import AppKit
import Carbon.HIToolbox
import Combine
import SwiftUI
import TransCore

/// 能成为 key window 的无边框浮层，否则输入框收不到键盘。
private final class KeyPanel: NSPanel {
    override var canBecomeKey: Bool { true }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate, NSMenuDelegate {
    private let model = LookupViewModel()
    private var statusItem: NSStatusItem!
    private var panel: KeyPanel?
    private var hotkey: Hotkey?
    private var keyMonitor: Any?
    private var heightObserver: AnyCancellable?
    private var settings: SettingsWindowController?
    /// 侧栏当前贴着的那块屏幕可用区域
    private var anchorArea: NSRect?

    // 剪贴板：只轮询变更计数（一个整数），内容只在呼出那一刻读
    private var clipboardTimer: Timer?
    private var lastChangeCount = NSPasteboard.general.changeCount
    private var lastChangeAt = Date.distantPast
    private var consumedChangeCount = NSPasteboard.general.changeCount

    /// 复制后多少秒内呼出才自动填入
    static let prefillWindow: TimeInterval = 10
    static let prefillMaxLength = 2000
    static let debugNotification = Notification.Name("app.transperfect.TransPerfect.debug")

    /// 菜单栏应用默认没有主菜单，⌘V/⌘C/⌘A 等快捷键靠「编辑」菜单分发给输入框，
    /// 不补的话弹窗和设置窗口里的输入框无法粘贴。菜单本身不会显示（accessory 模式）。
    private func setupMainMenu() {
        let main = NSMenu()
        let appItem = NSMenuItem()
        let appMenu = NSMenu()
        appMenu.addItem(withTitle: "退出 TransPerfect", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appItem.submenu = appMenu
        main.addItem(appItem)

        let editItem = NSMenuItem()
        let edit = NSMenu(title: "编辑")
        edit.addItem(withTitle: "撤销", action: Selector(("undo:")), keyEquivalent: "z")
        let redo = edit.addItem(withTitle: "重做", action: Selector(("redo:")), keyEquivalent: "z")
        redo.keyEquivalentModifierMask = [.command, .shift]
        edit.addItem(.separator())
        edit.addItem(withTitle: "剪切", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: "拷贝", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "粘贴", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: "全选", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editItem.submenu = edit
        main.addItem(editItem)

        let windowItem = NSMenuItem()
        let window = NSMenu(title: "窗口")
        window.addItem(withTitle: "关闭", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        windowItem.submenu = window
        main.addItem(windowItem)

        NSApp.mainMenu = main
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        // 单实例：已有更早启动的同名实例就退出自己
        let me = NSRunningApplication.current
        let others = NSRunningApplication.runningApplications(withBundleIdentifier: Bundle.main.bundleIdentifier ?? "-")
            .filter { $0.processIdentifier != me.processIdentifier }
        if !others.isEmpty {
            EventLog.shared.log("duplicate_exit", ["other_pid": others[0].processIdentifier])
            EventLog.shared.flush()
            NSApp.terminate(nil)
            return
        }

        setupMainMenu()
        setupStatusItem()
        let d = UserDefaults.standard
        registerHotkey(Settings.hotkey)

        model.onCopy = { [weak self] in
            // 应用自己写的剪贴板内容不算「用户刚复制的」
            guard let self else { return }
            self.lastChangeCount = NSPasteboard.general.changeCount
            self.consumedChangeCount = self.lastChangeCount
        }
        model.onClose = { [weak self] in self?.hide(reason: "button") }
        heightObserver = model.$panelHeight.removeDuplicates().sink { [weak self] height in
            self?.resizePanel(to: height)
        }

        let settingsModel = SettingsModel(dictionaryCount: model.dictionary?.count ?? 0)
        settingsModel.changeHotkey = { [weak self] in self?.editHotkey() }
        settingsModel.editKey = { [weak self] id in self?.editKey(providerID: id) }
        settingsModel.hotkeyWorking = hotkey != nil
        settings = SettingsWindowController(model: settingsModel)
        // 打开应用就能看到管理窗口；这里不抢焦点，免得打断正在别处做的事
        if Settings.showSettingsOnLaunch { settings?.show(activate: false) }

        clipboardTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.pollClipboard() }
        }

        if d.bool(forKey: "debugTrigger") {
            DistributedNotificationCenter.default().addObserver(
                self, selector: #selector(debugTriggered(_:)), name: Self.debugNotification, object: nil)
        }

        EventLog.shared.log("launch", ["dict_entries": model.dictionary?.count ?? 0,
                                       "hotkey": hotkey == nil ? "conflict" : "ok",
                                       "auto_speak": Settings.autoSpeak ? 1 : 0, "accent": Settings.accent.rawValue,
                                       "engine": Settings.engine])
    }

    /// 应用已在运行时再次打开它（双击图标、从启动台点）：显示管理窗口。
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        settings?.show(activate: true)
        return false
    }

    @objc private func openSettings() { settings?.show(activate: true) }

    func applicationWillTerminate(_ notification: Notification) {
        EventLog.shared.log("quit")
        EventLog.shared.flush()
    }

    // MARK: 菜单栏

    private func setupStatusItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        statusItem.button?.image = NSImage(systemSymbolName: "character.book.closed", accessibilityDescription: "TransPerfect")
        let menu = NSMenu()
        menu.delegate = self
        statusItem.menu = menu
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        let open = NSMenuItem(title: "查词翻译", action: #selector(openFromMenu), keyEquivalent: "")
        open.target = self
        menu.addItem(open)
        let prefs = NSMenuItem(title: "设置…", action: #selector(openSettings), keyEquivalent: ",")
        prefs.target = self
        menu.addItem(prefs)
        let combo = Settings.hotkey.display
        menu.addItem(disabled(hotkey == nil ? "快捷键 \(combo) 被别的应用占用，未生效" : "快捷键 \(combo)"))
        let record = NSMenuItem(title: "设置快捷键…", action: #selector(editHotkey), keyEquivalent: "")
        record.target = self
        menu.addItem(record)
        menu.addItem(.separator())

        let auto = NSMenuItem(title: "出结果后自动朗读单词", action: #selector(toggleAutoSpeak), keyEquivalent: "")
        auto.target = self
        auto.state = Settings.autoSpeak ? .on : .off
        menu.addItem(auto)
        for accent in [Accent.us, Accent.uk] {
            let item = NSMenuItem(title: "默认\(accent.label)", action: #selector(chooseAccent(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = accent.rawValue
            item.state = Settings.accent == accent ? .on : .off
            menu.addItem(item)
        }
        menu.addItem(.separator())

        // 整句翻译走哪一家：点一下就换，下一次查询生效
        model.reloadProviders()
        menu.addItem(disabled("整句翻译用"))
        let engine = Settings.engine
        for p in model.providers {
            var title = p.model.isEmpty ? "\(p.name)（未填模型名）" : "\(p.name) · \(p.model)"
            switch Keychain.status(for: p) {
            case .missing where !p.isLocal: title += "（未设置密钥）"
            case .needsConfirmation: title += "（请重新保存密钥）"
            case .unavailable: title += "（钥匙串不可用）"
            default: break
            }
            menu.addItem(engineItem(title, id: p.id, current: engine))
        }
        menu.addItem(engineItem("系统自带翻译（离线，需下载语言包）", id: Settings.engineSystem, current: engine))
        menu.addItem(engineItem("免密钥网页接口（不稳定）", id: Settings.engineWeb, current: engine))
        if let p = model.providers.first(where: { $0.id == engine }) {
            let key = NSMenuItem(title: "设置 \(p.name) 的密钥…", action: #selector(editKey(_:)), keyEquivalent: "")
            key.target = self
            key.representedObject = p.id
            menu.addItem(key)
        }
        let edit = NSMenuItem(title: "编辑服务配置（增删服务、改模型）…", action: #selector(openProvidersFile), keyEquivalent: "")
        edit.target = self
        menu.addItem(edit)
        if let problem = model.providersProblem { menu.addItem(disabled("注意：\(problem)")) }
        menu.addItem(.separator())
        if let dict = model.dictionary {
            menu.addItem(disabled("本地词库 \(dict.count) 条"))
        } else {
            menu.addItem(disabled("本地词库未安装（运行 scripts/fetch-dict.sh）"))
        }
        menu.addItem(.separator())
        menu.addItem(NSMenuItem(title: "退出 TransPerfect", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
    }

    private func disabled(_ title: String) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        item.isEnabled = false
        return item
    }

    // MARK: 快捷键

    @discardableResult
    private func registerHotkey(_ spec: HotkeySpec) -> Bool {
        hotkey = nil // 先注销旧的，同一组合不能注册两次
        hotkey = Hotkey(keyCode: UInt32(spec.keyCode), modifiers: UInt32(spec.modifiers)) { [weak self] in
            self?.toggle(source: "hotkey")
        }
        model.hotkeyDisplay = spec.display
        return hotkey != nil
    }

    @objc private func editHotkey() {
        let old = Settings.hotkey
        hotkey = nil // 录制期间停用，否则按下原来的组合会被自己截走

        let recorder = HotkeyRecorderView(frame: NSRect(x: 0, y: 0, width: 300, height: 54), current: old)
        let alert = NSAlert()
        alert.messageText = "设置呼出快捷键"
        alert.informativeText = "直接按下想用的组合键。要带 ⌃、⌥ 或 ⌘ 中的至少一个，F 功能键可以单独用。"
        alert.accessoryView = recorder
        alert.addButton(withTitle: "保存")
        alert.addButton(withTitle: "取消")
        alert.addButton(withTitle: "恢复默认 \(HotkeySpec.default.display)")
        NSApp.activate(ignoringOtherApps: true)
        alert.window.initialFirstResponder = recorder
        let response = alert.runModal()

        var wanted = old
        if response == .alertFirstButtonReturn, let recorded = recorder.recorded, recorded.problem == nil { wanted = recorded }
        if response == .alertThirdButtonReturn { wanted = .default }

        if registerHotkey(wanted) {
            Settings.hotkey = wanted
            EventLog.shared.log("hotkey", ["combo": wanted.display, "ok": 1])
        } else {
            // 新组合被别的应用占了：退回原来的，并说清楚
            EventLog.shared.log("hotkey", ["combo": wanted.display, "ok": 0])
            registerHotkey(old)
            let failed = NSAlert()
            failed.messageText = "\(wanted.display) 已被别的应用占用"
            failed.informativeText = "快捷键保持为 \(old.display)。换一个组合再试。"
            failed.runModal()
        }
        settings?.model.hotkeyDisplay = Settings.hotkey.display
        settings?.model.hotkeyWorking = hotkey != nil
    }

    private func engineItem(_ title: String, id: String, current: String) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: #selector(chooseEngine(_:)), keyEquivalent: "")
        item.target = self
        item.representedObject = id
        item.state = id == current ? .on : .off
        return item
    }

    @objc private func chooseEngine(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? String else { return }
        Settings.engine = id
        EventLog.shared.log("engine", ["id": id])
    }

    /// 密钥由用户在这里亲手输入，直接进钥匙串；不写日志，不落文件。
    @objc private func editKey(_ sender: NSMenuItem) {
        if let id = sender.representedObject as? String { editKey(providerID: id) }
    }

    private func editKey(providerID id: String) {
        model.reloadProviders()
        defer { settings?.model.refreshKeys() }
        guard let provider = model.providers.first(where: { $0.id == id }) else { return }
        let alert = NSAlert()
        alert.messageText = "设置 \(provider.name) 的密钥"
        alert.informativeText = "密钥只保存在这台 Mac 的钥匙串里，请求时发给 \(provider.baseURL)。留空并点「保存」表示不改动。"
        let field = NSSecureTextField(frame: NSRect(x: 0, y: 0, width: 320, height: 24))
        let hasKey = Keychain.status(for: provider) != .missing
        field.placeholderString = hasKey ? "已设置，输入新的可替换" : "粘贴密钥"
        alert.accessoryView = field
        alert.addButton(withTitle: "保存")
        alert.addButton(withTitle: "取消")
        if hasKey { alert.addButton(withTitle: "删除已存的密钥") }
        NSApp.activate(ignoringOtherApps: true)
        alert.window.initialFirstResponder = field
        switch alert.runModal() {
        case .alertFirstButtonReturn:
            let value = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !value.isEmpty else { return }
            let ok = Keychain.set(value, for: provider)
            if !ok {
                let failure = NSAlert()
                failure.messageText = "密钥保存失败"
                failure.informativeText = "请检查接口地址和钥匙串权限后重试。"
                failure.runModal()
            }
            EventLog.shared.log("key", ["provider": id, "action": "set", "ok": ok ? 1 : 0])
        case .alertThirdButtonReturn:
            let ok = Keychain.delete(id)
            EventLog.shared.log("key", ["provider": id, "action": "delete", "ok": ok ? 1 : 0])
        default:
            break
        }
    }

    @objc private func openProvidersFile() {
        ProviderStore.ensureFile(at: Paths.providersFile)
        NSWorkspace.shared.open(Paths.providersFile)
    }

    @objc private func openFromMenu() { show(source: "menu", forcedText: nil) }

    @objc private func toggleAutoSpeak() { Settings.autoSpeak.toggle() }

    @objc private func chooseAccent(_ sender: NSMenuItem) {
        if let raw = sender.representedObject as? String, let a = Accent(rawValue: raw) { Settings.accent = a }
    }

    @objc private func debugTriggered(_ note: Notification) {
        let text = note.object as? String
        if text == "__hide__" {
            hide(reason: "debug")
        } else if let text, text.hasPrefix("__settings__:"), let tab = Int(text.dropFirst(13)) {
            // 自动化测试切换管理窗口的标签页，只显示不抢焦点
            settings?.model.tab = tab
            settings?.show(activate: false)
        } else {
            show(source: "debug", forcedText: text)
        }
    }

    // MARK: 剪贴板

    private func pollClipboard() {
        let count = NSPasteboard.general.changeCount
        if count != lastChangeCount {
            lastChangeCount = count
            lastChangeAt = Date()
        }
    }

    /// 刚复制的、看起来是可查文本的内容才返回；每次复制只自动填入一次。
    private func freshClipboardText() -> String? {
        pollClipboard()
        let pb = NSPasteboard.general
        guard pb.changeCount != consumedChangeCount,
              Date().timeIntervalSince(lastChangeAt) <= Self.prefillWindow else { return nil }
        // 密码管理器会给敏感内容打这个标记，不读
        if pb.types?.contains(NSPasteboard.PasteboardType("org.nspasteboard.ConcealedType")) == true { return nil }
        guard let s = pb.string(forType: .string)?.trimmingCharacters(in: .whitespacesAndNewlines),
              !s.isEmpty, s.count <= Self.prefillMaxLength,
              s.unicodeScalars.contains(where: { ($0.value >= 65 && $0.value <= 90) || ($0.value >= 97 && $0.value <= 122) })
        else { return nil }
        consumedChangeCount = pb.changeCount
        return s
    }

    // MARK: 浮层

    private func toggle(source: String) {
        if panel?.isVisible == true { hide(reason: "hotkey") } else { show(source: source, forcedText: nil) }
    }

    private func show(source: String, forcedText: String?) {
        let t0 = Date()
        let panel = self.panel ?? makePanel()
        self.panel = panel
        let prefill = forcedText ?? freshClipboardText()
        model.present(prefill: prefill)

        // 贴在鼠标所在屏幕的右上角，做成侧栏，不挡屏幕中间
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { $0.frame.contains(mouse) } ?? NSScreen.main
        if let visible = screen?.visibleFrame {
            anchorArea = visible
            panel.setFrame(Self.sidebarFrame(in: visible, height: model.panelHeight), display: true)
        }
        if source == "debug" {
            // 自动化测试只显示不抢键盘，否则会截走用户正在别处打的字（实测发生过）
            panel.orderFrontRegardless()
        } else {
            panel.makeKeyAndOrderFront(nil)
            panel.orderFrontRegardless()
            installKeyMonitor()
        }
        EventLog.shared.log("show", ["source": source, "prefill": prefill == nil ? 0 : 1,
                                     "prefill_len": prefill?.count ?? 0,
                                     "latency_ms": Int(Date().timeIntervalSince(t0) * 1000)])
    }

    /// 侧栏位置：贴可用区域的右上角，高度跟内容走，但不超出屏幕。内容高度还没量出来时先给一个起步值。
    static func sidebarFrame(in visible: NSRect, height contentHeight: CGFloat) -> NSRect {
        let m = ResultView.edgeMargin
        let height = min(max(contentHeight, 120), visible.height - 2 * m)
        return NSRect(x: visible.maxX - ResultView.width - m, y: visible.maxY - m - height,
                      width: ResultView.width, height: height)
    }

    /// 内容高度变了（出结果、流式译文变长）就跟着伸缩，右上角不动。
    private func resizePanel(to height: CGFloat) {
        guard let panel, let area = anchorArea, height > 0 else { return }
        panel.setFrame(Self.sidebarFrame(in: area, height: height), display: true)
    }

    private func makePanel() -> KeyPanel {
        let p = KeyPanel(contentRect: NSRect(x: 0, y: 0, width: ResultView.width, height: 160),
                         styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        p.level = .floating
        p.isFloatingPanel = true
        p.hidesOnDeactivate = false
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = true
        p.isMovableByWindowBackground = true
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        p.delegate = self
        p.contentView = NSHostingView(rootView: ResultView(model: model))
        return p
    }

    private func hide(reason: String) {
        guard let panel, panel.isVisible else { return }
        panel.orderOut(nil)
        model.dismissed()
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
        keyMonitor = nil
        EventLog.shared.log("hide", ["reason": reason])
    }

    private func installKeyMonitor() {
        guard keyMonitor == nil else { return }
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, self.panel?.isKeyWindow == true else { return event }
            if event.keyCode == UInt16(kVK_Escape) {
                self.hide(reason: "esc")
                return nil
            }
            if event.keyCode == UInt16(kVK_Return), event.modifierFlags.contains(.command) {
                self.model.speakCurrent()
                return nil
            }
            return event
        }
    }

    func windowDidResignKey(_ notification: Notification) {
        // 翻译进行中不关：系统的语言包下载确认会抢走焦点，这时关掉会打断它
        if model.isTranslating { return }
        if model.pinned { return } // 固定时点别处不收起，用快捷键、Esc 或关闭按钮收
        hide(reason: "blur")
    }
}
