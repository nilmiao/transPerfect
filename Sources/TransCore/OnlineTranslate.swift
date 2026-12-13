import Foundation

/// 联网整句翻译：谷歌翻译的免密钥网页接口（非官方，可能随时变动，调用方要有失败提示或兜底）。
/// 待翻译文本放在 POST 请求体里，不进 URL。
public enum OnlineTranslate {
    public static func containsCJK(_ text: String) -> Bool {
        text.unicodeScalars.contains { $0.value >= 0x4E00 && $0.value <= 0x9FFF }
    }

    /// 含中文就译成英文，否则译成简体中文；源语言交给服务端自动识别。
    public static func targetLanguage(for text: String) -> String {
        containsCJK(text) ? "en" : "zh-CN"
    }

    public static func request(text: String, timeout: TimeInterval = 6) -> URLRequest {
        var c = URLComponents(string: "https://translate.googleapis.com/translate_a/single")!
        c.queryItems = [
            URLQueryItem(name: "client", value: "gtx"),
            URLQueryItem(name: "sl", value: "auto"),
            URLQueryItem(name: "tl", value: targetLanguage(for: text)),
            URLQueryItem(name: "dt", value: "t"),
        ]
        var r = URLRequest(url: c.url!, timeoutInterval: timeout)
        r.httpMethod = "POST"
        r.setValue("application/x-www-form-urlencoded; charset=utf-8", forHTTPHeaderField: "Content-Type")
        r.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        r.httpBody = Data(("q=" + formEncode(text)).utf8)
        return r
    }

    public static let userAgent = "TransPerfect/0.1"

    static func formEncode(_ s: String) -> String {
        s.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? ""
    }

    /// 响应形如 `[[["译文片段","原文片段",...],[...]], null, "en", ...]`，把各片段的译文拼起来。
    public static func parse(_ data: Data) -> String? {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [Any],
              let segments = root.first as? [Any] else { return nil }
        let text = segments.compactMap { ($0 as? [Any])?.first as? String }.joined()
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }
}
