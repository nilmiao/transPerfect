import Foundation
import TransCore

/// 不开界面的命令行入口。
///   --import <ecdict.csv>   把 ECDICT 的 CSV 导入为本地词库
///   --lookup <文本>          打印这段文本会被如何归类、查到什么
///   --selfcheck             打印词库状态，供构建脚本自检
enum CLI {
    static func run(_ args: [String]) -> Int32 {
        switch args[0] {
        case "--import":
            guard args.count >= 2 else { return usage() }
            do {
                let t0 = Date()
                let data = try Data(contentsOf: URL(fileURLWithPath: args[1]), options: .mappedIfSafe)
                let n = try DictionaryStore.importCSV(data: data, to: Paths.dictionaryDB.path)
                print("已导入 \(n) 条到 \(Paths.dictionaryDB.path)，耗时 \(Int(Date().timeIntervalSince(t0) * 1000)) ms")
                return n > 0 ? 0 : 1
            } catch {
                print("导入失败：\(error)")
                return 1
            }
        case "--lookup":
            guard args.count >= 2 else { return usage() }
            let dict = try? DictionaryStore(path: Paths.dictionaryDB.path)
            if dict == nil { print("（词库未安装，单词会按句子处理）") }
            let t0 = Date()
            let r = Resolver(dictionary: dict).resolve(args.dropFirst().joined(separator: " "))
            let us = Int(Date().timeIntervalSince(t0) * 1_000_000)
            switch r {
            case .entry(let e, let queried):
                print("词条：\(e.word)（输入：\(queried)）  /\(e.phonetic)/  \(e.tagLabels.joined(separator: " "))")
                e.translationLines.forEach { print("  \($0)") }
                if !e.forms.isEmpty { print("  " + e.forms.map { "\($0.label) \($0.value)" }.joined(separator: "，")) }
            case .sentence(let s): print("句子：\(s)")
            case .empty: print("空")
            }
            print("归类耗时 \(us) µs")
            return 0
        case "--translate":
            // 不开界面走一遍联网翻译，打印状态码、响应头里的协议线索和译文，排查接口问题用
            guard args.count >= 2 else { return usage() }
            let done = DispatchSemaphore(value: 0)
            var code: Int32 = 1
            let t0 = Date()
            let config = URLSessionConfiguration.ephemeral
            if args.contains("--no-http3") { config.httpAdditionalHeaders = ["Alt-Used": ""] }
            let text = args[1]
            URLSession(configuration: config).dataTask(with: OnlineTranslate.request(text: text)) { data, response, error in
                let http = response as? HTTPURLResponse
                print("status=\(http?.statusCode ?? 0) ms=\(Int(Date().timeIntervalSince(t0) * 1000)) error=\(error?.localizedDescription ?? "none")")
                if let data {
                    if let t = OnlineTranslate.parse(data) { print("译文：\(t)"); code = 0 }
                    else { print("正文前 200 字：\(String(decoding: data.prefix(200), as: UTF8.self))") }
                }
                done.signal()
            }.resume()
            _ = done.wait(timeout: .now() + 15)
            return code
        case "--selfcheck":
            if let dict = try? DictionaryStore(path: Paths.dictionaryDB.path) {
                print("dict=ok entries=\(dict.count)")
            } else {
                print("dict=missing path=\(Paths.dictionaryDB.path)")
            }
            return 0
        default:
            return usage()
        }
    }

    private static func usage() -> Int32 {
        print("用法：TransPerfect [--import <ecdict.csv> | --lookup <文本> | --selfcheck]")
        return 2
    }
}
