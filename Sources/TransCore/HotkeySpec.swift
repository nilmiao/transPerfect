import Foundation

/// 一个全局快捷键：按键码加修饰键。修饰键用 Carbon 的位（RegisterEventHotKey 要的那种）。
public struct HotkeySpec: Equatable, Sendable {
    public static let command = 256, shift = 512, option = 2048, control = 4096

    public var keyCode: Int
    public var modifiers: Int
    /// 按键的显示名，如 A、Space、F5
    public var keyLabel: String

    public init(keyCode: Int, modifiers: Int, keyLabel: String) {
        self.keyCode = keyCode; self.modifiers = modifiers; self.keyLabel = keyLabel
    }

    /// 出厂默认 ⌥A
    public static let `default` = HotkeySpec(keyCode: 0, modifiers: option, keyLabel: "A")

    /// 不打字时也能按出来的特殊键
    private static let specialKeys: [Int: String] = [
        49: "Space", 36: "Return", 48: "Tab", 51: "Delete", 53: "Esc",
        123: "←", 124: "→", 125: "↓", 126: "↑",
        122: "F1", 120: "F2", 99: "F3", 118: "F4", 96: "F5", 97: "F6", 98: "F7", 100: "F8",
        101: "F9", 109: "F10", 103: "F11", 111: "F12",
    ]
    private static let functionKeyCodes: Set<Int> = [122, 120, 99, 118, 96, 97, 98, 100, 101, 109, 103, 111]

    /// 由按键事件的信息拼出显示名：特殊键查表，其余用键帽上的字符。
    public static func label(keyCode: Int, characters: String?) -> String {
        if let special = specialKeys[keyCode] { return special }
        let c = (characters ?? "").trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        return c.isEmpty ? "键\(keyCode)" : c
    }

    /// 按系统惯例的顺序显示：⌃⌥⇧⌘ 加按键。
    public var display: String {
        var s = ""
        if modifiers & HotkeySpec.control != 0 { s += "⌃" }
        if modifiers & HotkeySpec.option != 0 { s += "⌥" }
        if modifiers & HotkeySpec.shift != 0 { s += "⇧" }
        if modifiers & HotkeySpec.command != 0 { s += "⌘" }
        return s + keyLabel
    }

    /// 能不能当全局快捷键。必须带 ⌃、⌥ 或 ⌘ 之一（F 功能键可以单独用），
    /// 否则会吞掉正常打字；Esc、回车、Tab、删除这类键也不允许，免得把基本操作占掉。
    public var problem: String? {
        let strong = modifiers & (HotkeySpec.control | HotkeySpec.option | HotkeySpec.command) != 0
        if HotkeySpec.functionKeyCodes.contains(keyCode) { return nil }
        if !strong { return "要带上 ⌃、⌥ 或 ⌘ 中的至少一个，否则会影响正常打字" }
        if [36, 48, 51, 53].contains(keyCode) { return "\(keyLabel) 不适合当快捷键" }
        return nil
    }
}

extension Entry {
    /// 一条释义：词性（可能没有）加内容。`vt. 擦亮, 使完美` 拆成 ("vt.", "擦亮, 使完美")。
    public struct Sense: Equatable, Sendable {
        public var pos: String?
        public var text: String
    }

    public var senses: [Sense] {
        translationLines.map { line in
            guard let r = line.range(of: "^[a-z]{1,7}\\.(?=\\s|$)", options: .regularExpression) else {
                return Sense(pos: nil, text: line)
            }
            let rest = line[r.upperBound...].trimmingCharacters(in: .whitespaces)
            return rest.isEmpty ? Sense(pos: nil, text: line) : Sense(pos: String(line[r]), text: rest)
        }
    }
}
