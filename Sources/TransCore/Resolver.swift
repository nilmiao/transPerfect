import Foundation

/// 一次查询的归类结果。
public enum Resolution: Equatable {
    /// 查到词条。`queried` 是用户实际输入的词，和词条不同时说明做过词形还原或大小写归一。
    case entry(Entry, queried: String)
    /// 当作句子交给翻译服务。
    case sentence(String)
    case empty
}

public enum TextCleaner {
    /// 去掉换行造成的断词和多余空白：行尾连字符拼回单词，其余换行当空格。
    public static func clean(_ raw: String) -> String {
        var s = raw.replacingOccurrences(of: "\r\n", with: "\n")
        s = s.replacingOccurrences(of: "\u{2019}", with: "'").replacingOccurrences(of: "\u{2018}", with: "'")
        s = s.replacingOccurrences(of: "([A-Za-z])-\\n\\s*([a-z])", with: "$1$2", options: .regularExpression)
        s = s.replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
        return s.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static let edge = CharacterSet.punctuationCharacters.union(.symbols).union(.whitespaces)

    /// 去掉首尾的标点和符号（引号、括号、句号等）。
    public static func stripEdges(_ token: String) -> String {
        token.trimmingCharacters(in: edge)
    }

    /// 只由英文字母组成，中间允许连字符和撇号。
    public static func isWordLike(_ token: String) -> Bool {
        token.range(of: "^[A-Za-z]+(?:['-][A-Za-z]+)*$", options: .regularExpression) != nil
    }

    /// 代码标识符（驼峰、下划线、带数字）拆成单词；不是标识符时返回 nil。
    public static func splitIdentifier(_ token: String) -> [String]? {
        guard token.range(of: "^[A-Za-z_][A-Za-z0-9_]*$", options: .regularExpression) != nil else { return nil }
        let hasUnderscore = token.contains("_")
        // 小写接大写（getUser），或连续大写后接小写（HTTPServer）
        let hasCamel = token.range(of: "[a-z0-9][A-Z]|[A-Z][A-Z][a-z]", options: .regularExpression) != nil
        let hasDigit = token.range(of: "[0-9]", options: .regularExpression) != nil
        guard hasUnderscore || hasCamel || hasDigit else { return nil }
        var s = token.replacingOccurrences(of: "_", with: " ")
        s = s.replacingOccurrences(of: "([a-z0-9])([A-Z])", with: "$1 $2", options: .regularExpression)
        s = s.replacingOccurrences(of: "([A-Z]+)([A-Z][a-z])", with: "$1 $2", options: .regularExpression)
        s = s.replacingOccurrences(of: "[0-9]+", with: " ", options: .regularExpression)
        let parts = s.split(separator: " ").map(String.init)
        return parts.isEmpty ? nil : parts
    }
}

public enum Lemmatizer {
    /// 按常见英语变形规则给出可能的原形，按可能性从高到低。只是候选，要靠词库确认。
    public static func candidates(_ word: String) -> [String] {
        let w = word.lowercased()
        var out: [String] = []
        func add(_ s: String) { if s.count >= 2 && s != w && !out.contains(s) { out.append(s) } }
        func dropping(_ n: Int) -> String { String(w.dropLast(n)) }
        func undouble(_ s: String) -> String? {
            let c = Array(s)
            guard c.count >= 3, c[c.count - 1] == c[c.count - 2], !"aeiou".contains(c[c.count - 1]) else { return nil }
            return String(c.dropLast())
        }
        if w.hasSuffix("'s") { add(dropping(2)) }
        if w.hasSuffix("ies") { add(dropping(3) + "y") }
        if w.hasSuffix("es") { add(dropping(2)); add(dropping(1)) }
        if w.hasSuffix("s") && !w.hasSuffix("ss") { add(dropping(1)) }
        if w.hasSuffix("ied") { add(dropping(3) + "y") }
        for suffix in ["ed", "ing", "er", "est"] where w.hasSuffix(suffix) {
            let stem = dropping(suffix.count)
            if let u = undouble(stem) { add(u) }
            add(stem)
            add(stem + "e")
            if stem.hasSuffix("i") { add(String(stem.dropLast()) + "y") }
        }
        if w.hasSuffix("ly") { add(dropping(2)) }
        return out
    }
}

/// 把用户输入归类：短语和单词先查词库，查不到做词形还原，再不行当句子翻译。
public struct Resolver {
    public let dictionary: DictionaryStore?
    public static let maxPhraseTokens = 4

    public init(dictionary: DictionaryStore?) { self.dictionary = dictionary }

    public func resolve(_ raw: String) -> Resolution {
        let cleaned = TextCleaner.clean(raw)
        guard !cleaned.isEmpty else { return .empty }
        let tokens = cleaned.split(separator: " ").map { TextCleaner.stripEdges(String($0)) }.filter { !$0.isEmpty }
        guard !tokens.isEmpty else { return .empty }

        if tokens.count <= Resolver.maxPhraseTokens, tokens.allSatisfy(TextCleaner.isWordLike) {
            let phrase = tokens.joined(separator: " ")
            if let e = dictionary?.lookup(phrase) { return .entry(e, queried: phrase) }
            if tokens.count == 1 {
                for c in Lemmatizer.candidates(phrase) {
                    if let e = dictionary?.lookup(c) { return .entry(e, queried: phrase) }
                }
            }
        }
        if tokens.count == 1, let parts = TextCleaner.splitIdentifier(tokens[0]) {
            if parts.count == 1 {
                if let e = dictionary?.lookup(parts[0]) { return .entry(e, queried: tokens[0]) }
                return .sentence(parts[0])
            }
            return .sentence(parts.joined(separator: " ").lowercased())
        }
        return .sentence(tokens.count == 1 ? tokens[0] : cleaned)
    }
}
