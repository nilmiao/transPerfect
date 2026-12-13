import AppKit
import Carbon.HIToolbox
import TransCore

/// 录制快捷键的小方框：获得焦点后，按下的组合键显示在里面。
final class HotkeyRecorderView: NSView {
    private(set) var recorded: HotkeySpec?
    private let current: HotkeySpec
    private let comboLabel = NSTextField(labelWithString: "")
    private let hintLabel = NSTextField(labelWithString: "")

    init(frame: NSRect, current: HotkeySpec) {
        self.current = current
        super.init(frame: frame)
        wantsLayer = true
        layer?.cornerRadius = 8
        layer?.borderWidth = 1
        comboLabel.font = .systemFont(ofSize: 20, weight: .semibold)
        comboLabel.alignment = .center
        hintLabel.font = .systemFont(ofSize: 11)
        hintLabel.alignment = .center
        hintLabel.textColor = .secondaryLabelColor
        addSubview(comboLabel)
        addSubview(hintLabel)
        refresh()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("不从 nib 创建") }

    override var acceptsFirstResponder: Bool { true }

    override func layout() {
        super.layout()
        comboLabel.frame = NSRect(x: 8, y: bounds.height - 32, width: bounds.width - 16, height: 26)
        hintLabel.frame = NSRect(x: 8, y: 5, width: bounds.width - 16, height: 15)
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        refresh()
    }

    private func refresh() {
        let shown = recorded ?? current
        comboLabel.stringValue = shown.display
        let problem = recorded?.problem
        hintLabel.stringValue = problem ?? (recorded == nil ? "当前的快捷键，按下新组合可替换" : "按「保存」生效")
        hintLabel.textColor = problem == nil ? .secondaryLabelColor : .systemOrange
        effectiveAppearance.performAsCurrentDrawingAppearance {
            layer?.backgroundColor = NSColor.controlBackgroundColor.cgColor
            layer?.borderColor = (problem == nil ? NSColor.separatorColor : NSColor.systemOrange).cgColor
        }
    }

    private func capture(_ event: NSEvent) {
        var modifiers = 0
        let flags = event.modifierFlags
        if flags.contains(.command) { modifiers |= HotkeySpec.command }
        if flags.contains(.shift) { modifiers |= HotkeySpec.shift }
        if flags.contains(.option) { modifiers |= HotkeySpec.option }
        if flags.contains(.control) { modifiers |= HotkeySpec.control }
        let code = Int(event.keyCode)
        recorded = HotkeySpec(keyCode: code, modifiers: modifiers,
                              keyLabel: HotkeySpec.label(keyCode: code, characters: event.charactersIgnoringModifiers))
        refresh()
    }

    /// 不带修饰键的回车和 Esc 留给对话框的「保存」「取消」，其余按键都当作在录制。
    private func isDialogKey(_ event: NSEvent) -> Bool {
        let plain = event.modifierFlags.intersection([.command, .option, .control, .shift]).isEmpty
        return plain && [kVK_Return, kVK_Escape, kVK_Tab, kVK_ANSI_KeypadEnter].contains(Int(event.keyCode))
    }

    override func keyDown(with event: NSEvent) {
        if isDialogKey(event) { return super.keyDown(with: event) }
        capture(event)
    }

    /// 带 ⌘ 的组合会先走这里（否则会被当成菜单快捷键），焦点在本视图时截下来。
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard window?.firstResponder === self, event.type == .keyDown, !isDialogKey(event) else {
            return super.performKeyEquivalent(with: event)
        }
        capture(event)
        return true
    }
}
