import XCTest
@testable import TransCore

/// 测试词库：格式与 ECDICT 的 CSV 一致，含带逗号的引号字段、字面量 \n、大小写同形词、无释义行。
private let fixtureCSV = """
word,phonetic,definition,translation,pos,collins,oxford,tag,bnc,frq,exchange,detail,audio
hello,hə'ləu,"an expression of greeting","interj. 喂, 嘿",,3,1,zk gk,2319,2238,,,
go,gәu,,"vi. 走, 去\\nn. 去, 进行",,5,1,zk gk,57,65,p:went/d:gone/i:going/3:goes/s:goes,,
went,went,,"go的过去式",,3,0,,1210,1180,0:go/1:p,,
run,rʌn,,"vi. 跑, 运行\\nvt. 经营",,5,1,zk gk,205,185,p:ran/d:run/i:running/3:runs/s:runs,,
study,'stʌdi,,"n. 学习, 研究\\nvt. 学习",,5,1,zk gk,300,320,p:studied/d:studied/i:studying/3:studies/s:studies,,
make,meik,,"vt. 制造, 使得",,5,1,zk gk,40,45,p:made/d:made/i:making/3:makes/s:makes,,
stop,stɒp,,"vi. 停止",,5,1,zk gk,400,410,p:stopped/d:stopped/i:stopping/3:stops/s:stops,,
big,big,,"a. 大的",,5,1,zk gk,250,180,r:bigger/t:biggest,,
box,bɒks,,"n. 盒子",,4,1,zk gk,900,950,s:boxes,,
user,'ju:zә,,"n. 用户, 使用者",,3,1,cet4 cet6,1500,1400,s:users,,
name,neim,,"n. 名字",,5,1,zk gk,200,210,s:names,,
quick,kwik,,"a. 快的",,4,1,zk gk cet4,1800,1700,r:quicker/t:quickest,,
look up,,,"查阅, 向上看",,0,0,,0,0,,,
well-known,'wel'nәun,,"a. 著名的",,2,0,cet4 cet6,5200,6100,,,
don't,dәunt,,"abbr. 不要",,0,0,,0,0,,,
polish,'pɒliʃ,,"vt. 擦亮",,3,1,cet4 cet6 ky,4500,4300,,,
Polish,'pәuliʃ,,"a. 波兰的",,0,0,,0,0,,,
deprecate,'deprikeit,,"vt. 不赞成, 反对",,1,0,gre,30000,28000,p:deprecated/d:deprecated/i:deprecating/3:deprecates,,
http,,,"abbr. 超文本传输协议",,0,0,,0,0,,,
server,'sә:vә,,"n. 服务器",,3,1,cet4,2600,2500,s:servers,,
serendipity,.serәn'dipiti,,"n. 意外发现珍宝的运气",,1,0,gre,40000,38000,,,
ghostword,,,,,0,0,,0,0,,,
"comma, word",,,"n. 带逗号的词条",,0,0,,0,0,,,

"""

final class TransCoreTests: XCTestCase {
    private var dir: URL!
    private var dict: DictionaryStore!
    private var resolver: Resolver!

    override func setUpWithError() throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("tp-test-\(UUID().uuidString)")
        let path = dir.appendingPathComponent("test.db").path
        let n = try DictionaryStore.importCSV(data: Data(fixtureCSV.utf8), to: path)
        XCTAssertEqual(n, 22, "应导入 22 条：23 行数据里 ghostword 没有释义被跳过")
        dict = try DictionaryStore(path: path)
        resolver = Resolver(dictionary: dict)
    }

    override func tearDownWithError() throws {
        dict = nil
        try? FileManager.default.removeItem(at: dir)
    }

    // MARK: 词库

    func testImportAndLookupFields() throws {
        XCTAssertEqual(dict.count, 22)
        let go = try XCTUnwrap(dict.lookup("go"))
        XCTAssertEqual(go.phonetic, "gәu")
        XCTAssertEqual(go.translationLines, ["vi. 走, 去", "n. 去, 进行"], "字面量 \\n 应转成换行")
        XCTAssertEqual(go.collins, 5)
        XCTAssertTrue(go.oxford)
        XCTAssertEqual(go.tagLabels, ["中考", "高考"])
        XCTAssertEqual(go.forms.map(\.label), ["过去式", "过去分词", "现在分词", "第三人称单数", "复数"])
        XCTAssertEqual(go.forms.first?.value, "went")
        XCTAssertNil(go.lemma)
        XCTAssertEqual(dict.lookup("went")?.lemma, "go")
    }

    func testLookupCaseHandling() {
        XCTAssertEqual(dict.lookup("HELLO")?.word, "hello")
        XCTAssertEqual(dict.lookup("polish")?.translation, "vt. 擦亮")
        XCTAssertEqual(dict.lookup("Polish")?.translation, "a. 波兰的", "大小写完全一致的词条优先")
        XCTAssertEqual(dict.lookup("POLISH")?.word, "polish", "都不精确匹配时取有词频的那条")
    }

    func testLookupMissAndSkippedRows() {
        XCTAssertNil(dict.lookup("zzzznotaword"))
        XCTAssertNil(dict.lookup("ghostword"), "没有释义的行不入库")
        XCTAssertEqual(dict.lookup("comma, word")?.translation, "n. 带逗号的词条", "引号字段里的逗号不能拆列")
    }

    func testImportRejectsBadHeader() {
        let path = dir.appendingPathComponent("bad.db").path
        XCTAssertThrowsError(try DictionaryStore.importCSV(data: Data("a,b,c\n1,2,3\n".utf8), to: path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: path), "导入失败不应留下词库文件")
        XCTAssertFalse(FileManager.default.fileExists(atPath: path + ".importing"), "导入失败不应留下临时文件")
    }

    func testImportReplacesExisting() throws {
        let path = dir.appendingPathComponent("test.db").path
        let n = try DictionaryStore.importCSV(data: Data("word,translation\nalpha,甲\n".utf8), to: path)
        XCTAssertEqual(n, 1)
        XCTAssertEqual(try DictionaryStore(path: path).lookup("alpha")?.translation, "甲")
    }

    func testCSVParser() {
        var rows: [[String]] = []
        CSV.parse(Data("a,\"b,1\",\"say \"\"hi\"\"\"\r\nx,\"line1\nline2\",\nlast,1,2".utf8)) { rows.append($0) }
        XCTAssertEqual(rows, [["a", "b,1", "say \"hi\""], ["x", "line1\nline2", ""], ["last", "1", "2"]])
    }

    // MARK: 文本清洗

    func testClean() {
        XCTAssertEqual(TextCleaner.clean("  hello \n world  "), "hello world")
        XCTAssertEqual(TextCleaner.clean("exam-\n  ple text"), "example text", "行尾连字符断词要拼回")
        XCTAssertEqual(TextCleaner.clean("well-known"), "well-known", "行内连字符保留")
        XCTAssertEqual(TextCleaner.clean("don\u{2019}t"), "don't")
        XCTAssertEqual(TextCleaner.clean(" \n\t "), "")
    }

    func testSplitIdentifier() {
        XCTAssertEqual(TextCleaner.splitIdentifier("getUserName"), ["get", "User", "Name"])
        XCTAssertEqual(TextCleaner.splitIdentifier("user_name"), ["user", "name"])
        XCTAssertEqual(TextCleaner.splitIdentifier("HTTPServer"), ["HTTP", "Server"])
        XCTAssertEqual(TextCleaner.splitIdentifier("__name__"), ["name"])
        XCTAssertEqual(TextCleaner.splitIdentifier("utf8"), ["utf"])
        XCTAssertNil(TextCleaner.splitIdentifier("hello"))
        XCTAssertNil(TextCleaner.splitIdentifier("HTTP"))
        XCTAssertNil(TextCleaner.splitIdentifier("Hello"))
    }

    func testLemmaCandidates() {
        XCTAssertTrue(Lemmatizer.candidates("running").contains("run"))
        XCTAssertTrue(Lemmatizer.candidates("studies").contains("study"))
        XCTAssertTrue(Lemmatizer.candidates("making").contains("make"))
        XCTAssertTrue(Lemmatizer.candidates("boxes").contains("box"))
        XCTAssertTrue(Lemmatizer.candidates("biggest").contains("big"))
        XCTAssertTrue(Lemmatizer.candidates("quickly").contains("quick"))
        XCTAssertFalse(Lemmatizer.candidates("class").contains("clas"), "ss 结尾不当复数处理")
        XCTAssertEqual(Lemmatizer.candidates("go"), [])
    }

    // MARK: 金标集：输入 -> 期望归类

    private enum Want { case entry(String), sentence(String), empty }

    func testGoldenSet() {
        let cases: [(String, Want)] = [
            // 直接命中
            ("hello", .entry("hello")), ("Hello", .entry("hello")), ("HELLO", .entry("hello")),
            ("  hello  ", .entry("hello")), ("hello\n", .entry("hello")),
            // 首尾标点
            ("hello.", .entry("hello")), ("\"hello\"", .entry("hello")), ("(hello),", .entry("hello")),
            ("hello!", .entry("hello")), ("\u{201C}hello\u{201D}", .entry("hello")), ("`run`", .entry("run")),
            // 变形词：词库里有的直接返回，没有的还原
            ("went", .entry("went")), ("running", .entry("run")), ("runs", .entry("run")),
            ("studies", .entry("study")), ("studied", .entry("study")), ("studying", .entry("study")),
            ("making", .entry("make")), ("makes", .entry("make")), ("stopped", .entry("stop")),
            ("stopping", .entry("stop")), ("bigger", .entry("big")), ("biggest", .entry("big")),
            ("boxes", .entry("box")), ("users", .entry("user")), ("user's", .entry("user")),
            ("deprecated", .entry("deprecate")), ("quickly", .entry("quick")), ("Servers", .entry("server")),
            // 连字符、撇号、短语、大小写同形
            ("well-known", .entry("well-known")), ("don't", .entry("don't")), ("don\u{2019}t", .entry("don't")),
            ("look up", .entry("look up")), ("look\nup", .entry("look up")), ("Look  Up", .entry("look up")),
            ("Polish", .entry("Polish")), ("polish", .entry("polish")),
            ("seren-\ndipity", .entry("serendipity")),
            // 标识符
            ("user_name", .sentence("user name")), ("getUserName", .sentence("get user name")),
            ("HTTPServer", .sentence("http server")), ("_user", .entry("user")), ("server2", .entry("server")),
            ("__zzqx__", .sentence("zzqx")),
            // 查不到的单词交给翻译
            ("zzqx", .sentence("zzqx")), ("ghostword", .sentence("ghostword")),
            // 句子
            ("hello user", .sentence("hello user")),
            ("The quick user  runs.\nStop it", .sentence("The quick user runs. Stop it")),
            ("a b c d e", .sentence("a b c d e")), ("go 123", .sentence("go 123")),
            ("你好", .sentence("你好")), ("hello 世界", .sentence("hello 世界")),
            // 空
            ("", .empty), ("   \n ", .empty), ("...", .empty), ("\"\"", .empty),
        ]
        XCTAssertGreaterThanOrEqual(cases.count, 50)
        for (input, want) in cases {
            let got = resolver.resolve(input)
            switch (want, got) {
            case (.entry(let w), .entry(let e, _)):
                XCTAssertEqual(e.word, w, "输入 \(input.debugDescription)")
            case (.sentence(let w), .sentence(let s)):
                XCTAssertEqual(s, w, "输入 \(input.debugDescription)")
            case (.empty, .empty):
                break
            default:
                XCTFail("输入 \(input.debugDescription) 期望 \(want)，实际 \(got)")
            }
        }
    }

    func testQueriedKeepsUserInput() {
        guard case .entry(let e, let queried) = resolver.resolve("Running.") else { return XCTFail("应命中词条") }
        XCTAssertEqual(e.word, "run")
        XCTAssertEqual(queried, "Running")
    }

    func testResolverWithoutDictionaryFallsBackToSentence() {
        let r = Resolver(dictionary: nil)
        XCTAssertEqual(r.resolve("hello"), .sentence("hello"))
        XCTAssertEqual(r.resolve("getUserName"), .sentence("get user name"))
        XCTAssertEqual(r.resolve(" "), .empty)
    }

    // MARK: 联网翻译

    func testOnlineTranslateParse() {
        // 实测抓到的真实响应
        let real = #"[[["由于缺少依赖项，构建失败。","The build failed because of a missing dependency.",null,null,3,null,null,[[]],[[["6ffafab0da7e640be86ac09d0d5e539c","en_zh_2023q1.md"]]]]],null,"en",null,null,null,1,[],[["en"],null,[1],["en"]]]"#
        XCTAssertEqual(OnlineTranslate.parse(Data(real.utf8)), "由于缺少依赖项，构建失败。")
        let multi = #"[[["第一句。","One. ",null],["第二句。","Two.",null],[null,null,"pinyin"]],null,"en"]"#
        XCTAssertEqual(OnlineTranslate.parse(Data(multi.utf8)), "第一句。第二句。", "多个片段要拼起来，没有译文的片段跳过")
        XCTAssertNil(OnlineTranslate.parse(Data("<html>error</html>".utf8)), "错误页不能当译文")
        XCTAssertNil(OnlineTranslate.parse(Data("[]".utf8)))
        XCTAssertNil(OnlineTranslate.parse(Data(#"[[["  ","x"]]]"#.utf8)), "空白译文视为失败")
        XCTAssertNil(OnlineTranslate.parse(Data(#"{"error":"x"}"#.utf8)))
    }

    func testOnlineTranslateRequest() throws {
        let r = OnlineTranslate.request(text: "a & b = c?\n你好")
        XCTAssertEqual(r.httpMethod, "POST")
        XCTAssertEqual(r.value(forHTTPHeaderField: "User-Agent"), "TransPerfect/0.1")
        let url = try XCTUnwrap(r.url?.absoluteString)
        XCTAssertTrue(url.hasSuffix("tl=en&dt=t"), "含中文时译成英文")
        XCTAssertFalse(url.contains("q="), "待翻译文本不能出现在 URL 里")
        let body = String(decoding: try XCTUnwrap(r.httpBody), as: UTF8.self)
        XCTAssertEqual(body, "q=a%20%26%20b%20%3D%20c%3F%0A%E4%BD%A0%E5%A5%BD", "特殊字符必须编码，否则 & 和 = 会截断文本")
        XCTAssertTrue(try XCTUnwrap(OnlineTranslate.request(text: "hello world").url?.absoluteString).contains("tl=zh-CN"))
    }

    // MARK: 大模型翻译

    func testLLMRequest() throws {
        let p = LLMProvider(id: "x", name: "X", baseURL: "https://api.example.com/v1/", model: "m-1",
                            extraBody: ["thinking": .object(["type": .string("disabled")]), "top_k": .number(3)])
        let r = try XCTUnwrap(LLMTranslate.request(provider: p, apiKey: "sk-test", text: "a \"quoted\" line\nsecond"))
        XCTAssertEqual(r.url?.absoluteString, "https://api.example.com/v1/chat/completions", "结尾的斜杠不能变成双斜杠")
        XCTAssertEqual(r.httpMethod, "POST")
        XCTAssertEqual(r.value(forHTTPHeaderField: "Authorization"), "Bearer sk-test")
        XCTAssertFalse(r.url!.absoluteString.contains("sk-test"), "密钥不能进 URL")
        let body = try XCTUnwrap(JSONSerialization.jsonObject(with: try XCTUnwrap(r.httpBody)) as? [String: Any])
        XCTAssertEqual(body["model"] as? String, "m-1")
        XCTAssertEqual(body["stream"] as? Bool, true)
        XCTAssertEqual((body["thinking"] as? [String: Any])?["type"] as? String, "disabled", "附加参数要并入请求体")
        XCTAssertEqual(body["top_k"] as? Double, 3)
        let messages = try XCTUnwrap(body["messages"] as? [[String: String]])
        XCTAssertEqual(messages.map { $0["role"] }, ["system", "user"])
        XCTAssertEqual(messages[1]["content"], "<text>\na \"quoted\" line\nsecond\n</text>")
    }

    func testLLMRequestRejectsBadBaseURL() {
        func make(_ base: String) -> URLRequest? {
            LLMTranslate.request(provider: LLMProvider(id: "x", name: "X", baseURL: base, model: "m"), apiKey: "k", text: "t")
        }
        XCTAssertNil(make("http://api.example.com"), "明文 http 会把密钥暴露在网络上，只允许本机地址")
        XCTAssertNil(make(""))
        XCTAssertNotNil(make("http://localhost:11434/v1"), "本机模型服务允许 http")
        let local = LLMProvider(id: "l", name: "L", baseURL: "http://127.0.0.1:8080/v1", model: "m")
        XCTAssertTrue(local.isLocal)
        XCTAssertFalse(LLMProvider.presets[0].isLocal)
        XCTAssertNil(LLMTranslate.request(provider: local, apiKey: "", text: "t")?.value(forHTTPHeaderField: "Authorization"),
                     "没有密钥时不发空的认证头")
        XCTAssertNotNil(make("https://api.deepseek.com"))
    }

    func testLLMEndpointValidation() {
        func provider(_ base: String) -> LLMProvider {
            LLMProvider(id: "x", name: "X", baseURL: base, model: "m")
        }
        for base in ["http://localhost.evil.com", "http://127.0.0.1.evil.com",
                     "http://user:pass@127.0.0.1:11434", "http://user@localhost",
                     "https://localhost@evil.com", "https://@localhost", "http://example.com",
                     "https://", "https://:443", "http://localhost:", "http://localhost:0",
                     "http://localhost:65536", "http://localhost:-1", "https://example.com:abc"] {
            let p = provider(base)
            XCTAssertFalse(p.isLocal, base)
            XCTAssertNil(LLMTranslate.endpoint(for: p), base)
        }
        for base in ["http://localhost:11434", "http://127.0.0.1:8080", "http://[::1]:11434",
                     "HTTPS://LOCALHOST/"] {
            let p = provider(base)
            XCTAssertTrue(p.isLocal, base)
            XCTAssertNotNil(LLMTranslate.endpoint(for: p), base)
        }
        let remote = provider("https://api.deepseek.com")
        XCTAssertFalse(remote.isLocal)
        XCTAssertNotNil(LLMTranslate.endpoint(for: remote))
    }

    func testLLMNormalizedOrigin() {
        func origin(_ base: String) -> String? {
            LLMProvider(id: "x", name: "X", baseURL: base, model: "m").normalizedOrigin
        }
        XCTAssertEqual(origin("HTTPS://API.DeepSeek.COM:443/v1/"), "https://api.deepseek.com:443")
        XCTAssertEqual(origin("https://api.deepseek.com/"), "https://api.deepseek.com:443")
        XCTAssertEqual(origin("http://LOCALHOST:80/"), "http://localhost:80")
        XCTAssertEqual(origin("http://localhost"), "http://localhost:80")
        XCTAssertEqual(origin("http://[::1]:11434"), "http://[::1]:11434")
        XCTAssertNotEqual(origin("https://api.deepseek.com"), origin("https://api.openai.com"))
        XCTAssertNotEqual(origin("https://api.deepseek.com"), origin("https://api.deepseek.com:8443"))
        XCTAssertNil(origin("https://user@api.deepseek.com"))
        XCTAssertNil(origin("https://api.deepseek.com:65536"))
    }

    func testLLMStreamParsing() {
        XCTAssertEqual(LLMTranslate.parseStreamLine(#"data: {"choices":[{"index":0,"delta":{"content":"由于"}}]}"#), .delta("由于"))
        XCTAssertEqual(LLMTranslate.parseStreamLine(#"data:{"choices":[{"delta":{"content":"缺少"}}]}"#), .delta("缺少"))
        XCTAssertEqual(LLMTranslate.parseStreamLine("data: [DONE]"), .done)
        XCTAssertEqual(LLMTranslate.parseStreamLine(""), .ignore)
        XCTAssertEqual(LLMTranslate.parseStreamLine(": keep-alive"), .ignore)
        XCTAssertEqual(LLMTranslate.parseStreamLine(#"data: {"choices":[{"delta":{"role":"assistant"}}]}"#), .ignore)
        XCTAssertEqual(LLMTranslate.parseStreamLine(#"data: {"choices":[{"delta":{"reasoning_content":"想一想"}}]}"#), .ignore,
                       "思考过程不是译文")
        XCTAssertEqual(LLMTranslate.parseStreamLine(#"data: {"choices":[],"usage":{"total_tokens":9}}"#), .ignore)
        XCTAssertEqual(LLMTranslate.parseStreamLine("data: not json"), .ignore)
    }

    func testLLMTidyAndFailureMessages() {
        XCTAssertEqual(LLMTranslate.tidy("  <text>\n构建失败。\n</text>\n"), "构建失败。")
        XCTAssertEqual(LLMTranslate.tidy("第一行\n第二行"), "第一行\n第二行", "译文内部的换行保留")
        XCTAssertTrue(LLMTranslate.failureMessage(status: 401, providerName: "甲").contains("密钥"))
        XCTAssertTrue(LLMTranslate.failureMessage(status: 402, providerName: "甲").contains("余额"))
        XCTAssertTrue(LLMTranslate.failureMessage(status: 404, providerName: "甲").contains("模型名"))
        XCTAssertTrue(LLMTranslate.failureMessage(status: 503, providerName: "甲").contains("503"))
    }

    func testProviderStore() throws {
        let url = dir.appendingPathComponent("cfg/providers.json")
        XCTAssertEqual(ProviderStore.load(from: url).providers, LLMProvider.presets, "没有文件时用出厂预设")
        ProviderStore.ensureFile(at: url)
        let first = ProviderStore.load(from: url)
        XCTAssertEqual(first.providers, LLMProvider.presets, "写出的预设要能原样读回，含附加参数")
        XCTAssertNil(first.problem)

        try Data(#"[{"id":"local","name":"本机","baseURL":"http://localhost:11434/v1","model":"q"}]"#.utf8).write(to: url)
        ProviderStore.ensureFile(at: url)
        XCTAssertEqual(ProviderStore.load(from: url).providers.map(\.id), ["local"], "已有文件不能被预设覆盖")

        try Data("{ not json".utf8).write(to: url)
        let broken = ProviderStore.load(from: url)
        XCTAssertEqual(broken.providers, LLMProvider.presets)
        XCTAssertNotNil(broken.problem, "配置写坏了要说出来")

        try Data(#"[{"id":"Bad Id","name":"x","baseURL":"https://a.b","model":"m"},{"id":"ok","name":"y","baseURL":"https://a.b","model":"m"}]"#.utf8).write(to: url)
        let mixed = ProviderStore.load(from: url)
        XCTAssertEqual(mixed.providers.map(\.id), ["ok"])
        XCTAssertNotNil(mixed.problem)
    }

    func testProviderSaveAndNewID() {
        let url = dir.appendingPathComponent("cfg2/providers.json")
        var list = LLMProvider.presets
        XCTAssertEqual(ProviderStore.newID(existing: list), "custom-1")
        list.append(LLMProvider(id: "custom-1", name: "我的服务", baseURL: "https://x.example/v1", model: "m"))
        XCTAssertEqual(ProviderStore.newID(existing: list), "custom-2", "新 id 不能和已有的重复，它是钥匙串账号名")
        XCTAssertTrue(ProviderStore.save(list, to: url))
        let loaded = ProviderStore.load(from: url)
        XCTAssertEqual(loaded.providers, list, "保存后要能原样读回，含预设里的附加参数")
        XCTAssertNil(loaded.problem)
    }

    func testPresetsAreUsable() {
        let deepseek = LLMProvider.presets[0]
        XCTAssertEqual(LLMTranslate.endpoint(for: deepseek)?.absoluteString, "https://api.deepseek.com/chat/completions")
        XCTAssertEqual(Set(LLMProvider.presets.map(\.id)).count, LLMProvider.presets.count, "id 是钥匙串账号名，不能重复")
    }

    // MARK: 快捷键与释义拆分

    func testHotkeySpec() {
        XCTAssertEqual(HotkeySpec.default.display, "⌥A")
        let all = HotkeySpec(keyCode: 49, modifiers: HotkeySpec.command | HotkeySpec.shift | HotkeySpec.option | HotkeySpec.control,
                             keyLabel: HotkeySpec.label(keyCode: 49, characters: " "))
        XCTAssertEqual(all.display, "⌃⌥⇧⌘Space", "修饰键按系统惯例的顺序显示")
        XCTAssertEqual(HotkeySpec.label(keyCode: 2, characters: "d"), "D")
        XCTAssertEqual(HotkeySpec.label(keyCode: 96, characters: "\u{F708}"), "F5", "功能键查表，不用它的私有字符")
        XCTAssertEqual(HotkeySpec.label(keyCode: 200, characters: nil), "键200")

        XCTAssertNil(HotkeySpec.default.problem)
        XCTAssertNil(HotkeySpec(keyCode: 96, modifiers: 0, keyLabel: "F5").problem, "功能键可以单独用")
        XCTAssertNotNil(HotkeySpec(keyCode: 0, modifiers: 0, keyLabel: "A").problem, "裸字母会吞掉打字")
        XCTAssertNotNil(HotkeySpec(keyCode: 0, modifiers: HotkeySpec.shift, keyLabel: "A").problem, "只带 Shift 等于打大写字母")
        XCTAssertNotNil(HotkeySpec(keyCode: 53, modifiers: HotkeySpec.command, keyLabel: "Esc").problem)
        XCTAssertNil(HotkeySpec(keyCode: 49, modifiers: HotkeySpec.control, keyLabel: "Space").problem)
    }

    func testSenses() {
        let e = Entry(word: "polish", translation: "a. 波兰的\nvt. 擦亮, 使完美\n[计] 查阅\ngo的过去式\nabbr. 不要\nn.")
        XCTAssertEqual(e.senses, [
            Entry.Sense(pos: "a.", text: "波兰的"),
            Entry.Sense(pos: "vt.", text: "擦亮, 使完美"),
            Entry.Sense(pos: nil, text: "[计] 查阅"),
            Entry.Sense(pos: nil, text: "go的过去式"),
            Entry.Sense(pos: "abbr.", text: "不要"),
            Entry.Sense(pos: nil, text: "n."),
        ])
    }

    // MARK: 发音与日志

    func testPronunciation() {
        XCTAssertEqual(Pronunciation.url(word: "Hello", accent: .us)?.absoluteString,
                       "https://dict.youdao.com/dictvoice?audio=hello&type=2")
        XCTAssertEqual(Pronunciation.url(word: "hello", accent: .uk)?.absoluteString,
                       "https://dict.youdao.com/dictvoice?audio=hello&type=1")
        XCTAssertTrue(Pronunciation.isOnlineEligible("well-known"))
        XCTAssertFalse(Pronunciation.isOnlineEligible("look up"), "短语和句子不发给在线接口")
        XCTAssertFalse(Pronunciation.isOnlineEligible("你好"))
        XCTAssertFalse(Pronunciation.isOnlineEligible(""))
        let f = Pronunciation.cacheFile(word: "Don't", accent: .uk, dir: URL(fileURLWithPath: "/c"))
        XCTAssertEqual(f.path, "/c/don_t.uk.mp3")
    }

    func testEventLogFormatAndAppend() throws {
        XCTAssertEqual(EventLog.format(time: "T", event: "query", fields: ["mode": "word", "latency_ms": 3, "note": "a b\nc"]),
                       "T query mode=word latency_ms=3 note=\"a b c\"")
        let url = dir.appendingPathComponent("logs/events.log")
        let log = EventLog(url: url)
        log.log("one", ["k": 1])
        log.log("two")
        log.flush()
        let lines = try String(contentsOf: url, encoding: .utf8).split(separator: "\n")
        XCTAssertEqual(lines.count, 2)
        XCTAssertTrue(lines[0].hasSuffix(" one k=1"))
        XCTAssertTrue(lines[1].hasSuffix(" two"))
    }
}
