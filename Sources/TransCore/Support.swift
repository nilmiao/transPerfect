import Foundation

/// 应用用到的本地路径，集中在一处。
public enum Paths {
    public static var supportDir: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("TransPerfect", isDirectory: true)
    }
    public static var dictionaryDB: URL { supportDir.appendingPathComponent("ecdict.db") }
    /// 大模型服务列表，用户可手改
    /// 环境变量 TRANSPERFECT_PROVIDERS 可以临时指向另一份配置（自动化测试用，不动用户自己的那份）
    public static var providersFile: URL {
        if let override = ProcessInfo.processInfo.environment["TRANSPERFECT_PROVIDERS"], !override.isEmpty {
            return URL(fileURLWithPath: override)
        }
        return supportDir.appendingPathComponent("providers.json")
    }
    public static var audioCacheDir: URL {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("TransPerfect/audio", isDirectory: true)
    }
    public static var logFile: URL {
        FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Logs/TransPerfect/events.log")
    }
}

/// 一行一事件的本地日志：`时间 事件名 key=value ...`
public final class EventLog: @unchecked Sendable {
    public static let shared = EventLog(url: Paths.logFile)
    private let url: URL
    private let queue = DispatchQueue(label: "transperfect.log")
    private let formatter: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        f.timeZone = .current
        return f
    }()

    public init(url: URL) { self.url = url }

    public func log(_ event: String, _ fields: KeyValuePairs<String, Any> = [:]) {
        let line = EventLog.format(time: formatter.string(from: Date()), event: event, fields: fields)
        queue.async { [url] in
            try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            guard let data = (line + "\n").data(using: .utf8) else { return }
            if let h = try? FileHandle(forWritingTo: url) {
                defer { try? h.close() }
                _ = try? h.seekToEnd()
                try? h.write(contentsOf: data)
            } else {
                try? data.write(to: url)
            }
        }
    }

    /// 等待已排队的日志写完（退出前或测试里用）。
    public func flush() { queue.sync {} }

    public static func format(time: String, event: String, fields: KeyValuePairs<String, Any>) -> String {
        var parts = [time, event]
        for (k, v) in fields {
            let s = "\(v)".replacingOccurrences(of: "\n", with: " ")
            parts.append(s.contains(" ") ? "\(k)=\"\(s)\"" : "\(k)=\(s)")
        }
        return parts.joined(separator: " ")
    }
}

public enum Accent: String, Sendable {
    case us, uk
    public var label: String { self == .us ? "美音" : "英音" }
    public var voiceLanguage: String { self == .us ? "en-US" : "en-GB" }
}

/// 在线单词发音（非官方端点，随时可能失效，调用方必须有系统合成兜底）。
public enum Pronunciation {
    /// 只有纯英文单词才走在线发音，其余一律用系统合成。
    public static func isOnlineEligible(_ word: String) -> Bool {
        !word.isEmpty && word.count <= 40 && word.unicodeScalars.allSatisfy {
            ($0.value >= 65 && $0.value <= 90) || ($0.value >= 97 && $0.value <= 122) || $0 == "-" || $0 == "'"
        }
    }

    public static func url(word: String, accent: Accent) -> URL? {
        var c = URLComponents(string: "https://dict.youdao.com/dictvoice")
        c?.queryItems = [
            URLQueryItem(name: "audio", value: word.lowercased()),
            URLQueryItem(name: "type", value: accent == .us ? "2" : "1"),
        ]
        return c?.url
    }

    public static func cacheFile(word: String, accent: Accent, dir: URL = Paths.audioCacheDir) -> URL {
        let safe = word.lowercased().map { $0.isLetter || $0 == "-" ? String($0) : "_" }.joined()
        return dir.appendingPathComponent("\(safe).\(accent.rawValue).mp3")
    }
}
