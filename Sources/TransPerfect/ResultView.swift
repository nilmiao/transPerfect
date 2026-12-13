import SwiftUI
import TransCore
import Translation

/// 侧栏界面：标题栏、输入卡片、结果卡片。颜色全部用系统语义色，自动跟随深浅色。
struct ResultView: View {
    @ObservedObject var model: LookupViewModel
    @State private var resultHeight: CGFloat = 0

    static let width: CGFloat = 400
    static let edgeMargin: CGFloat = 12
    /// 结果区超过这个高度就改为滚动
    static let maxResultHeight: CGFloat = 520

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            titleBar
            inputCard
            ScrollView {
                result
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(GeometryReader { geo in
                        Color.clear.preference(key: HeightKey.self, value: geo.size.height)
                    })
            }
            .frame(height: min(resultHeight, Self.maxResultHeight))
            .onPreferenceChange(HeightKey.self) { resultHeight = $0 }
        }
        .padding(12)
        .frame(width: Self.width)
        .background(Color(nsColor: .windowBackgroundColor))
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Color.primary.opacity(0.12), lineWidth: 1))
        .fixedSize(horizontal: false, vertical: true)
        .background(GeometryReader { geo in
            Color.clear.preference(key: PanelHeightKey.self, value: geo.size.height)
        })
        .onPreferenceChange(PanelHeightKey.self) { model.panelHeight = $0 }
        .frame(maxHeight: .infinity, alignment: .top)
        .onChange(of: model.text) { _, new in model.textChanged(new) }
        .translationTask(model.translationConfig) { session in
            await model.performTranslation(session)
        }
    }

    // MARK: 标题栏

    private var titleBar: some View {
        HStack(spacing: 6) {
            Image(systemName: "character.book.closed.fill")
                .font(.system(size: 12))
                .foregroundStyle(Color.accentColor)
            Text("TransPerfect")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.secondary)
            Spacer()
            Text(model.hotkeyDisplay)
                .font(.system(size: 11, weight: .medium, design: .rounded))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(Color.primary.opacity(0.07), in: RoundedRectangle(cornerRadius: 5))
                .help("呼出和收起的快捷键，在菜单栏图标里可以改")
            IconButton(symbol: model.pinned ? "pin.fill" : "pin", tint: model.pinned ? .accentColor : .secondary,
                       help: model.pinned ? "已固定：点别处不会收起" : "固定：点别处不收起") { model.pinned.toggle() }
            IconButton(symbol: "xmark", help: "收起（Esc）") { model.onClose?() }
        }
        .padding(.horizontal, 2)
    }

    // MARK: 输入

    private var inputCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            QueryField(text: $model.text, focusTick: model.focusTick) { model.submit() }
                .frame(height: 24)
            HStack(spacing: 4) {
                IconButton(symbol: "speaker.wave.2", help: "朗读（⌘回车）") { model.speakCurrent() }
                    .disabled(model.text.isEmpty)
                IconButton(symbol: "xmark.circle", help: "清空") { model.clear() }
                    .disabled(model.text.isEmpty)
                Spacer()
                Text("粘贴即查 · 回车重查")
                    .font(.system(size: 11))
                    .foregroundStyle(.tertiary)
            }
        }
        .padding(.horizontal, 12)
        .padding(.top, 10)
        .padding(.bottom, 8)
        .cardBackground()
    }

    // MARK: 结果

    @ViewBuilder private var result: some View {
        switch model.state {
        case .idle:
            Text(model.dictionary == nil
                 ? "本地词库还没安装，单词暂时只能走整句翻译。在项目目录运行 scripts/fetch-dict.sh 安装。"
                 : "复制英文后按 \(model.hotkeyDisplay)，会自动填入并查询。")
                .font(.system(size: 12))
                .foregroundStyle(.tertiary)
                .padding(.horizontal, 4)
                .padding(.vertical, 2)
        case .entry(let entry, let queried):
            Card(symbol: "book.closed", title: "本地词典", trailing: entry.collins > 0 ? String(repeating: "★", count: entry.collins) : nil) {
                EntryView(entry: entry, queried: queried, speak: { model.speakCurrent(accent: $0) },
                          copy: { model.copy(entry.translationLines.joined(separator: "\n")) })
            }
        case .translating:
            Card(symbol: "sparkles", title: model.translationMeta.isEmpty ? "翻译" : model.translationMeta) {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("翻译中").font(.system(size: 13)).foregroundStyle(.secondary)
                }
            }
        case .translated(_, let target):
            Card(symbol: "sparkles", title: model.translationMeta.isEmpty ? "翻译" : model.translationMeta) {
                VStack(alignment: .leading, spacing: 10) {
                    Text(target)
                        .font(.system(size: 16))
                        .lineSpacing(4)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                    HStack(spacing: 4) {
                        IconButton(symbol: "doc.on.doc", help: "复制译文") { model.copy(target) }
                        IconButton(symbol: "speaker.wave.2", help: "朗读英文") { model.speakCurrent() }
                    }
                }
            }
        case .failed(_, let message):
            Card(symbol: "exclamationmark.triangle", title: "没有翻译成功", tint: .orange) {
                Text(message)
                    .font(.system(size: 13))
                    .lineSpacing(3)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

private struct HeightKey: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = max(value, nextValue()) }
}

private struct PanelHeightKey: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = max(value, nextValue()) }
}

// MARK: 组件

private extension View {
    /// 卡片底：比窗口底色亮一层，细描边
    func cardBackground() -> some View {
        background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Color.primary.opacity(0.08), lineWidth: 1))
    }
}

/// 结果卡片：一行小标题（图标、来源、右侧附注）加内容。
private struct Card<Content: View>: View {
    let symbol: String
    let title: String
    var trailing: String?
    var tint: Color = .accentColor
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                Image(systemName: symbol).font(.system(size: 11, weight: .semibold)).foregroundStyle(tint)
                Text(title).font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary).lineLimit(1)
                Spacer()
                if let trailing {
                    Text(trailing).font(.system(size: 10)).foregroundStyle(.orange.opacity(0.9))
                }
            }
            content
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .cardBackground()
    }
}

/// 无边框的小图标按钮，悬停时出底色。
private struct IconButton: View {
    let symbol: String
    var tint: Color = .secondary
    let help: String
    let action: () -> Void
    @State private var hovering = false
    @Environment(\.isEnabled) private var enabled

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(enabled ? tint : Color.secondary.opacity(0.4))
                .frame(width: 24, height: 22)
                .background(Color.primary.opacity(hovering && enabled ? 0.09 : 0), in: RoundedRectangle(cornerRadius: 6))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help(help)
    }
}

/// 带文字的发音按钮：美、英
private struct AccentButton: View {
    let accent: Accent
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 3) {
                Text(accent == .us ? "美" : "英").font(.system(size: 11, weight: .medium))
                Image(systemName: "speaker.wave.2.fill").font(.system(size: 9))
            }
            .foregroundStyle(Color.accentColor)
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .background(Color.accentColor.opacity(hovering ? 0.2 : 0.1), in: Capsule())
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help("\(accent.label)发音")
    }
}

/// 放不下就换行的横向排布，给标签用。
private struct FlowLayout: Layout {
    var spacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let rows = arrange(width: proposal.width ?? .infinity, subviews: subviews)
        return CGSize(width: proposal.width ?? rows.width, height: rows.height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (index, origin) in arrange(width: bounds.width, subviews: subviews).origins.enumerated() {
            subviews[index].place(at: CGPoint(x: bounds.minX + origin.x, y: bounds.minY + origin.y), proposal: .unspecified)
        }
    }

    private func arrange(width: CGFloat, subviews: Subviews) -> (origins: [CGPoint], width: CGFloat, height: CGFloat) {
        var origins: [CGPoint] = []
        var x: CGFloat = 0, y: CGFloat = 0, rowHeight: CGFloat = 0, maxX: CGFloat = 0
        for view in subviews {
            let size = view.sizeThatFits(.unspecified)
            if x > 0, x + size.width > width {
                x = 0
                y += rowHeight + spacing
                rowHeight = 0
            }
            origins.append(CGPoint(x: x, y: y))
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
            maxX = max(maxX, x - spacing)
        }
        return (origins, maxX, y + rowHeight)
    }
}

// MARK: 词条

private struct EntryView: View {
    let entry: Entry
    let queried: String
    let speak: (Accent) -> Void
    let copy: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 6) {
                Text(entry.word)
                    .font(.system(size: 24, weight: .bold))
                    .textSelection(.enabled)
                HStack(spacing: 8) {
                    if !entry.phonetic.isEmpty {
                        Text("/\(entry.phonetic)/")
                            .font(.system(size: 14))
                            .foregroundStyle(.secondary)
                            .textSelection(.enabled)
                    }
                    AccentButton(accent: .us) { speak(.us) }
                    AccentButton(accent: .uk) { speak(.uk) }
                    Spacer(minLength: 0)
                }
                if queried.lowercased() != entry.word.lowercased() {
                    Text("查的是 \(queried)，显示它的原形").font(.system(size: 11)).foregroundStyle(.tertiary)
                } else if let lemma = entry.lemma {
                    Text("原形 \(lemma)").font(.system(size: 11)).foregroundStyle(.tertiary)
                }
            }

            VStack(alignment: .leading, spacing: 7) {
                ForEach(Array(entry.senses.enumerated()), id: \.offset) { _, sense in
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        if let pos = sense.pos {
                            Text(pos)
                                .font(.system(size: 12, weight: .semibold, design: .rounded))
                                .foregroundStyle(Color.accentColor)
                                .frame(minWidth: 26, alignment: .leading)
                        }
                        Text(sense.text)
                            .font(.system(size: 15))
                            .lineSpacing(3)
                            .textSelection(.enabled)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }

            if !entry.forms.isEmpty {
                Divider().opacity(0.6)
                FlowLayout(spacing: 10) {
                    ForEach(Array(entry.forms.enumerated()), id: \.offset) { _, form in
                        HStack(spacing: 4) {
                            Text(form.label).foregroundStyle(.tertiary)
                            Text(form.value).foregroundStyle(.secondary).textSelection(.enabled)
                        }
                        .font(.system(size: 12))
                    }
                }
            }

            HStack(alignment: .center, spacing: 6) {
                FlowLayout(spacing: 5) {
                    ForEach(entry.tagLabels + (entry.oxford ? ["牛津核心"] : []), id: \.self) { tag in
                        Text(tag)
                            .font(.system(size: 10, weight: .medium))
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Color.primary.opacity(0.07), in: Capsule())
                    }
                }
                Spacer(minLength: 0)
                IconButton(symbol: "doc.on.doc", help: "复制释义", action: copy)
            }
        }
    }
}

// MARK: 输入框

/// 原生输入框：焦点时机和内容写入都由自己控制（等窗口成为 key 后再拿焦点，预填内容全选）。
private struct QueryField: NSViewRepresentable {
    @Binding var text: String
    let focusTick: Int
    let onSubmit: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSTextField {
        let field = NSTextField()
        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.font = .systemFont(ofSize: 17)
        field.placeholderString = "输入或粘贴英文"
        field.cell?.usesSingleLineMode = true
        field.cell?.lineBreakMode = .byTruncatingTail
        field.delegate = context.coordinator
        return field
    }

    func updateNSView(_ field: NSTextField, context: Context) {
        context.coordinator.parent = self
        if field.stringValue != text { field.stringValue = text }
        if context.coordinator.lastFocusTick != focusTick {
            context.coordinator.lastFocusTick = focusTick
            // 等窗口成为 key 之后再拿焦点；预填的内容保持全选，直接打字就能替换
            DispatchQueue.main.async { field.window?.makeFirstResponder(field) }
        }
    }

    final class Coordinator: NSObject, NSTextFieldDelegate {
        var parent: QueryField
        var lastFocusTick = -1

        init(_ parent: QueryField) { self.parent = parent }

        func controlTextDidChange(_ note: Notification) {
            guard let field = note.object as? NSTextField else { return }
            parent.text = field.stringValue
        }

        func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
            if selector == #selector(NSResponder.insertNewline(_:)) {
                parent.onSubmit()
                return true
            }
            return false
        }
    }
}
