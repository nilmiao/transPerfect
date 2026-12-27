import Foundation
import SwiftUI
import TransCore
import Translation

enum Settings {
    static var autoSpeak: Bool {
        get { UserDefaults.standard.object(forKey: "autoSpeak") as? Bool ?? false }
        set { UserDefaults.standard.set(newValue, forKey: "autoSpeak") }
    }
    static var accent: Accent {
        get { Accent(rawValue: UserDefaults.standard.string(forKey: "accent") ?? "") ?? .us }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: "accent") }
    }
    /// 整句翻译用哪条路：某家大模型服务的 id，或下面两个固定值
    static var engine: String {
        get {
            // 环境变量只给自动化测试临时指定用，不改用户保存的选择
            if let override = ProcessInfo.processInfo.environment["TRANSPERFECT_ENGINE"], !override.isEmpty { return override }
            return UserDefaults.standard.string(forKey: "engine") ?? LLMProvider.presets[0].id
        }
        set { UserDefaults.standard.set(newValue, forKey: "engine") }
    }
    /// 呼出侧栏的全局快捷键
    static var hotkey: HotkeySpec {
        get {
            let d = UserDefaults.standard
            guard let code = d.object(forKey: "hotkeyKeyCode") as? Int, let mods = d.object(forKey: "hotkeyModifiers") as? Int else {
                return .default
            }
            return HotkeySpec(keyCode: code, modifiers: mods,
                              keyLabel: d.string(forKey: "hotkeyLabel") ?? HotkeySpec.label(keyCode: code, characters: nil))
        }
        set {
            let d = UserDefaults.standard
            d.set(newValue.keyCode, forKey: "hotkeyKeyCode")
            d.set(newValue.modifiers, forKey: "hotkeyModifiers")
            d.set(newValue.keyLabel, forKey: "hotkeyLabel")
        }
    }
    /// 固定：失去焦点时不自动收起
    static var pinned: Bool {
        get { UserDefaults.standard.bool(forKey: "pinned") }
        set { UserDefaults.standard.set(newValue, forKey: "pinned") }
    }
    /// 启动应用时是否显示管理窗口
    static var showSettingsOnLaunch: Bool {
        get { UserDefaults.standard.object(forKey: "showSettingsOnLaunch") as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: "showSettingsOnLaunch") }
    }
    static let engineSystem = "system"
    static let engineWeb = "web"
}

@MainActor
final class LookupViewModel: ObservableObject {
    enum State: Equatable {
        case idle
        case entry(Entry, queried: String)
        case translating(String)
        case translated(source: String, target: String)
        case failed(source: String, message: String)
    }

    @Published var text = ""
    @Published private(set) var state: State = .idle
    @Published private(set) var translationConfig: TranslationSession.Configuration?
    /// 每次呼出加一，视图据此把焦点放回输入框
    @Published private(set) var focusTick = 0
    /// 结果卡片标题里显示的来源，如「DeepSeek · deepseek-flash · 0.9 秒」
    @Published private(set) var translationMeta = ""
    @Published var pinned = Settings.pinned { didSet { Settings.pinned = pinned } }
    @Published var hotkeyDisplay = Settings.hotkey.display
    /// 界面内容的实际高度，窗口据此伸缩
    @Published var panelHeight: CGFloat = 0
    /// 应用自己往剪贴板写了东西时通知外面，免得下次呼出把它当成用户刚复制的内容
    var onCopy: (() -> Void)?
    var onClose: (() -> Void)?

    func copy(_ string: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(string, forType: .string)
        onCopy?()
    }

    func clear() {
        setText("")
        cancelTranslation()
        speaker.stop()
        state = .idle
        focusTick += 1
    }

    let dictionary: DictionaryStore?
    let speaker = Speaker()
    private(set) var providers: [LLMProvider] = LLMProvider.presets
    private(set) var providersProblem: String?
    private let resolver: Resolver
    private var lastText = ""
    private var debounce: DispatchWorkItem?
    private var pending: (sentence: String, startedAt: Date)?
    private var translation: Task<Void, Never>?

    /// 手动输入时停顿多久自动查
    static let typingDelay: TimeInterval = 0.3

    private let network: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.timeoutIntervalForRequest = 15 // 两次数据之间的最长间隔
        c.timeoutIntervalForResource = 60
        return URLSession(configuration: c)
    }()

    init() {
        dictionary = try? DictionaryStore(path: Paths.dictionaryDB.path)
        resolver = Resolver(dictionary: dictionary)
        ProviderStore.ensureFile(at: Paths.providersFile)
        reloadProviders()
    }

    /// 配置文件是用户手改的，每次用之前重读，改完不用重启。
    func reloadProviders() {
        (providers, providersProblem) = ProviderStore.load(from: Paths.providersFile)
    }

    var isTranslating: Bool {
        if case .translating = state { return true }
        return false
    }

    // MARK: 输入

    /// 呼出浮层。`prefill` 非空时直接填入并查询。
    func present(prefill: String?) {
        focusTick += 1
        if let prefill {
            setText(TextCleaner.clean(prefill)) // 输入框是单行的，多行内容先整理成一行再显示
            run(prefill, trigger: "prefill")
        } else {
            setText("")
            cancelTranslation()
            state = .idle
        }
    }

    private func setText(_ s: String) {
        debounce?.cancel()
        lastText = s
        text = s
    }

    /// 输入框内容变化：一次变化超过一个字符视为粘贴，立即查；否则等停顿。
    func textChanged(_ new: String) {
        guard new != lastText else { return }
        let jump = abs(new.count - lastText.count) > 1
        lastText = new
        debounce?.cancel()
        if new.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            cancelTranslation()
            state = .idle
            speaker.stop()
            return
        }
        if jump {
            run(new, trigger: "paste")
        } else {
            let work = DispatchWorkItem { [weak self] in self?.run(new, trigger: "typing") }
            debounce = work
            DispatchQueue.main.asyncAfter(deadline: .now() + Self.typingDelay, execute: work)
        }
    }

    /// 回车：不等停顿立即查；上次失败的话就是重试。
    func submit() {
        debounce?.cancel()
        if case .failed = state { state = .idle }
        run(text, trigger: "enter")
    }

    private func run(_ source: String, trigger: String) {
        let t0 = Date()
        let resolution = resolver.resolve(source)
        let micros = Int(Date().timeIntervalSince(t0) * 1_000_000)
        switch resolution {
        case .empty:
            cancelTranslation()
            state = .idle
        case .entry(let entry, let queried):
            cancelTranslation()
            if case .entry(let old, _) = state, old == entry { return } // 同一词条不重复朗读
            state = .entry(entry, queried: queried)
            EventLog.shared.log("query", ["mode": "word", "trigger": trigger, "word": entry.word,
                                          "lemmatized": entry.word.lowercased() != queried.lowercased() ? 1 : 0,
                                          "resolve_us": micros])
            if Settings.autoSpeak { speaker.speak(entry.word, accent: Settings.accent) }
        case .sentence(let sentence):
            if case .translated(let s, _) = state, s == sentence { return }
            if pending?.sentence == sentence { return }
            cancelTranslation()
            speaker.stop()
            state = .translating(sentence)
            pending = (sentence, Date())
            EventLog.shared.log("query", ["mode": "sentence", "trigger": trigger, "len": sentence.count,
                                          "engine": Settings.engine, "resolve_us": micros])
            translate(sentence)
        }
    }

    private func cancelTranslation() {
        translation?.cancel()
        translation = nil
        pending = nil
    }

    // MARK: 整句翻译

    private func translate(_ sentence: String) {
        reloadProviders()
        let engine = Settings.engine
        switch engine {
        case Settings.engineSystem:
            translation = Task { await self.useSystemTranslation(sentence, afterFailure: nil) }
        case Settings.engineWeb:
            translation = Task { await self.translateViaWeb(sentence) }
        default:
            guard let provider = providers.first(where: { $0.id == engine }) else {
                fail(sentence, "当前选的翻译服务「\(engine)」不在服务配置里。在菜单栏图标里重新选一家。", log: "unknown_engine")
                return
            }
            translation = Task { await self.translateViaLLM(sentence, provider: provider) }
        }
    }

    private func isCurrent(_ sentence: String) -> Bool {
        pending?.sentence == sentence && !Task.isCancelled
    }

    private func fail(_ sentence: String, _ message: String, log: String) {
        pending = nil
        translationMeta = ""
        state = .failed(source: sentence, message: message)
        EventLog.shared.log("translate", ["ok": 0, "engine": Settings.engine, "error": log])
    }

    /// 大模型翻译：流式读取，边到边显示。
    private func translateViaLLM(_ sentence: String, provider: LLMProvider) async {
        guard !provider.model.isEmpty else {
            return fail(sentence, "\(provider.name) 还没填模型名。菜单栏图标 > 编辑服务配置，填上 model 后再试。", log: "no_model")
        }
        guard LLMTranslate.endpoint(for: provider) != nil else {
            return fail(sentence, "\(provider.name) 的接口地址不可用。地址必须是 https（本机服务除外），检查服务配置。", log: "bad_url")
        }
        let credential = Keychain.get(for: provider)
        if credential.status == .needsConfirmation {
            return fail(sentence, "接口地址已变更，为防止密钥泄漏已暂停发送，请在设置中重新保存密钥", log: "origin_mismatch")
        }
        if credential.status == .unavailable {
            return fail(sentence, "无法读取或更新钥匙串中的密钥，请检查钥匙串权限后重试。", log: "keychain_error")
        }
        guard let key = credential.key ?? (provider.isLocal ? "" : nil) else {
            return fail(sentence, "还没有设置 \(provider.name) 的密钥。点菜单栏图标 > 设置密钥。", log: "no_key")
        }
        guard let request = LLMTranslate.request(provider: provider, apiKey: key, text: sentence) else {
            return fail(sentence, "\(provider.name) 的接口地址不可用。地址必须是 https（本机服务除外），检查服务配置。", log: "bad_url")
        }
        translationMeta = "\(provider.name) · \(provider.model)"
        let startedAt = Date()
        var firstTokenMs: Int?
        var output = ""
        var failure: (message: String, log: String)?
        do {
            let (bytes, response) = try await network.bytes(for: request)
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            if status != 200 {
                failure = (LLMTranslate.failureMessage(status: status, providerName: provider.name), "http_\(status)")
            } else {
                stream: for try await line in bytes.lines {
                    switch LLMTranslate.parseStreamLine(line) {
                    case .delta(let piece):
                        guard isCurrent(sentence) else { return }
                        if firstTokenMs == nil { firstTokenMs = Int(Date().timeIntervalSince(startedAt) * 1000) }
                        output += piece
                        state = .translated(source: sentence, target: LLMTranslate.tidy(output))
                    case .done: break stream
                    case .ignore: continue
                    }
                }
                if LLMTranslate.tidy(output).isEmpty { failure = ("\(provider.name) 没有返回译文。", "empty") }
            }
        } catch is CancellationError {
            return
        } catch {
            if (error as? URLError)?.code == .cancelled { return }
            let code = (error as? URLError).map { "urlerror_\($0.code.rawValue)" } ?? "error"
            // 已经出了一部分译文就留着，只在一个字都没拿到时才算失败
            if LLMTranslate.tidy(output).isEmpty { failure = ("连不上 \(provider.name)（\(code)）。检查网络后按回车重试。", code) }
        }
        guard isCurrent(sentence) else { return }
        let latency = Int(Date().timeIntervalSince(startedAt) * 1000)
        if let failure {
            EventLog.shared.log("translate", ["ok": 0, "engine": provider.id, "model": provider.model,
                                              "error": failure.log, "latency_ms": latency])
            await useSystemTranslation(sentence, afterFailure: failure.message)
            return
        }
        pending = nil
        state = .translated(source: sentence, target: LLMTranslate.tidy(output))
        translationMeta = "\(provider.name) · \(provider.model) · \(Self.seconds(latency))"
        EventLog.shared.log("translate", ["ok": 1, "engine": provider.id, "model": provider.model, "len": sentence.count,
                                          "first_token_ms": firstTokenMs ?? -1, "latency_ms": latency])
    }

    private static func seconds(_ ms: Int) -> String {
        String(format: "%.1f 秒", Double(ms) / 1000)
    }

    /// 免密钥的网页接口。实测在打包后的应用里会被限流，只作为可选项保留。
    private func translateViaWeb(_ sentence: String) async {
        translationMeta = "网页接口"
        let startedAt = Date()
        var translated: String?
        var failure = "no_response"
        do {
            let (data, response) = try await network.data(for: OnlineTranslate.request(text: sentence))
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            translated = status == 200 ? OnlineTranslate.parse(data) : nil
            if translated == nil { failure = "http_\(status)" }
        } catch {
            failure = (error as? URLError).map { "urlerror_\($0.code.rawValue)" } ?? "error"
        }
        guard isCurrent(sentence) else { return }
        let latency = Int(Date().timeIntervalSince(startedAt) * 1000)
        if let translated {
            pending = nil
            state = .translated(source: sentence, target: translated)
            EventLog.shared.log("translate", ["ok": 1, "engine": Settings.engineWeb, "len": sentence.count, "latency_ms": latency])
        } else {
            EventLog.shared.log("translate", ["ok": 0, "engine": Settings.engineWeb, "error": failure, "latency_ms": latency])
            await useSystemTranslation(sentence, afterFailure: "网页翻译接口没有成功（\(failure)）。")
        }
    }

    /// 系统自带翻译。作为兜底时只在语言包已经装好才用，不主动弹下载；用户主动选它时才允许弹。
    private func useSystemTranslation(_ sentence: String, afterFailure: String?) async {
        let hasCJK = OnlineTranslate.containsCJK(sentence)
        let source = Locale.Language(identifier: hasCJK ? "zh-Hans" : "en")
        let target = Locale.Language(identifier: hasCJK ? "en" : "zh-Hans")
        if let afterFailure {
            let status = await LanguageAvailability().status(from: source, to: target)
            guard isCurrent(sentence) else { return }
            guard status == .installed else {
                pending = nil
                state = .failed(source: sentence, message: afterFailure)
                return
            }
        }
        guard isCurrent(sentence) else { return }
        pending = (sentence, Date())
        translationMeta = "系统翻译"
        if var config = translationConfig, config.source == source, config.target == target {
            config.invalidate() // 语言对没变，只需让翻译任务重跑一次
            translationConfig = config
        } else {
            translationConfig = TranslationSession.Configuration(source: source, target: target)
        }
    }

    /// 由视图上的 translationTask 调用。
    func performTranslation(_ session: TranslationSession) async {
        guard let job = pending else { return }
        do {
            let response = try await session.translate(job.sentence)
            guard pending?.sentence == job.sentence else { return }
            pending = nil
            state = .translated(source: job.sentence, target: response.targetText)
            EventLog.shared.log("translate", ["ok": 1, "engine": Settings.engineSystem, "len": job.sentence.count,
                                              "latency_ms": Int(Date().timeIntervalSince(job.startedAt) * 1000)])
        } catch {
            guard pending?.sentence == job.sentence else { return }
            pending = nil
            state = .failed(source: job.sentence,
                            message: "系统翻译没有成功。它需要英文和中文语言包：系统设置 > 通用 > 语言与地区 > 翻译语言。")
            EventLog.shared.log("translate", ["ok": 0, "engine": Settings.engineSystem,
                                              "error": String(describing: error).prefix(120)])
        }
    }

    // MARK: 朗读

    /// 朗读当前结果的英文部分。
    func speakCurrent(accent: Accent? = nil) {
        let a = accent ?? Settings.accent
        switch state {
        case .entry(let e, _): speaker.speak(e.word, accent: a)
        case .translated(let s, let t): speaker.speak(OnlineTranslate.containsCJK(s) ? t : s, accent: a)
        case .translating(let s), .failed(let s, _): speaker.speak(s, accent: a)
        case .idle: break
        }
    }

    func dismissed() {
        debounce?.cancel()
        speaker.stop()
    }
}
