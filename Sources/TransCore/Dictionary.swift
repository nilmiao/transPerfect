import Foundation
import SQLite3

private let SQLITE_TRANSIENT = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

/// 一条词典记录，字段沿用 ECDICT（开源英汉词典数据）。
public struct Entry: Equatable, Sendable {
    public var word: String
    public var phonetic: String
    public var translation: String
    public var tag: String
    public var collins: Int
    public var oxford: Bool
    public var bnc: Int
    public var frq: Int
    public var exchange: String

    public init(word: String, phonetic: String = "", translation: String = "", tag: String = "",
                collins: Int = 0, oxford: Bool = false, bnc: Int = 0, frq: Int = 0, exchange: String = "") {
        self.word = word; self.phonetic = phonetic; self.translation = translation; self.tag = tag
        self.collins = collins; self.oxford = oxford; self.bnc = bnc; self.frq = frq; self.exchange = exchange
    }

    /// 释义按行拆开，每行形如 `n. 名词释义`。
    public var translationLines: [String] {
        translation.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }

    private static let formLabels: [(String, String)] = [
        ("p", "过去式"), ("d", "过去分词"), ("i", "现在分词"), ("3", "第三人称单数"),
        ("s", "复数"), ("r", "比较级"), ("t", "最高级"),
    ]

    private var exchangeMap: [String: String] {
        var m: [String: String] = [:]
        for part in exchange.split(separator: "/") {
            let kv = part.split(separator: ":", maxSplits: 1)
            if kv.count == 2 { m[String(kv[0])] = String(kv[1]) }
        }
        return m
    }

    /// 词形变化，按固定顺序输出。
    public var forms: [(label: String, value: String)] {
        let m = exchangeMap
        return Entry.formLabels.compactMap { key, label in m[key].map { (label, $0) } }
    }

    /// 本词是某个词的变形时，返回原形。
    public var lemma: String? { exchangeMap["0"] }

    private static let tagNames: [(String, String)] = [
        ("zk", "中考"), ("gk", "高考"), ("cet4", "四级"), ("cet6", "六级"),
        ("ky", "考研"), ("toefl", "托福"), ("ielts", "雅思"), ("gre", "GRE"),
    ]

    public var tagLabels: [String] {
        let set = Set(tag.split(separator: " ").map(String.init))
        return Entry.tagNames.filter { set.contains($0.0) }.map(\.1)
    }
}

public enum DictionaryError: Error, CustomStringConvertible {
    case open(String), sql(String), badHeader([String])
    public var description: String {
        switch self {
        case .open(let m): return "打不开词库：\(m)"
        case .sql(let m): return "词库读写失败：\(m)"
        case .badHeader(let h): return "CSV 表头缺少 word 或 translation 列：\(h.prefix(8))"
        }
    }
}

/// 逐行解析 CSV，支持引号、转义引号和字段内换行。
public enum CSV {
    public static func parse(_ data: Data, row: ([String]) -> Void) {
        data.withUnsafeBytes { (raw: UnsafeRawBufferPointer) in
            let p = raw.bindMemory(to: UInt8.self)
            let n = p.count
            var fields: [String] = []
            var field: [UInt8] = []
            var inQuotes = false
            var i = 0
            func endField() {
                fields.append(String(decoding: field, as: UTF8.self))
                field.removeAll(keepingCapacity: true)
            }
            while i < n {
                let c = p[i]
                if inQuotes {
                    if c == 34 {
                        if i + 1 < n && p[i + 1] == 34 { field.append(34); i += 1 } else { inQuotes = false }
                    } else {
                        field.append(c)
                    }
                } else {
                    switch c {
                    case 34: inQuotes = true
                    case 44: endField()
                    case 13: break
                    case 10:
                        endField()
                        row(fields)
                        fields.removeAll(keepingCapacity: true)
                    default: field.append(c)
                    }
                }
                i += 1
            }
            if !field.isEmpty || !fields.isEmpty {
                endField()
                row(fields)
            }
        }
    }
}

/// 本地 SQLite 词库，只读查询。
public final class DictionaryStore {
    private var db: OpaquePointer?
    private var lookupStmt: OpaquePointer?

    public init(path: String) throws {
        guard sqlite3_open_v2(path, &db, SQLITE_OPEN_READONLY, nil) == SQLITE_OK else {
            let msg = db.map { String(cString: sqlite3_errmsg($0)) } ?? "unknown"
            sqlite3_close(db)
            throw DictionaryError.open(msg)
        }
        // 大小写完全一致的优先，其次取词频靠前的（frq 为 0 表示无词频，排最后）
        let sql = """
        SELECT word, phonetic, translation, tag, collins, oxford, bnc, frq, exchange FROM entries
        WHERE word = ?1 COLLATE NOCASE
        ORDER BY (word = ?1) DESC, (frq = 0), frq LIMIT 1
        """
        guard sqlite3_prepare_v2(db, sql, -1, &lookupStmt, nil) == SQLITE_OK else {
            let msg = String(cString: sqlite3_errmsg(db))
            sqlite3_close(db)
            throw DictionaryError.sql(msg)
        }
    }

    deinit {
        sqlite3_finalize(lookupStmt)
        sqlite3_close(db)
    }

    public func lookup(_ word: String) -> Entry? {
        guard let s = lookupStmt else { return nil }
        sqlite3_reset(s)
        sqlite3_bind_text(s, 1, word, -1, SQLITE_TRANSIENT)
        guard sqlite3_step(s) == SQLITE_ROW else { return nil }
        func text(_ i: Int32) -> String { sqlite3_column_text(s, i).map { String(cString: $0) } ?? "" }
        return Entry(word: text(0), phonetic: text(1), translation: text(2), tag: text(3),
                     collins: Int(sqlite3_column_int(s, 4)), oxford: sqlite3_column_int(s, 5) != 0,
                     bnc: Int(sqlite3_column_int(s, 6)), frq: Int(sqlite3_column_int(s, 7)), exchange: text(8))
    }

    public var count: Int {
        var s: OpaquePointer?
        defer { sqlite3_finalize(s) }
        guard sqlite3_prepare_v2(db, "SELECT count(*) FROM entries", -1, &s, nil) == SQLITE_OK,
              sqlite3_step(s) == SQLITE_ROW else { return 0 }
        return Int(sqlite3_column_int64(s, 0))
    }

    /// 把 ECDICT 的 CSV 导入成 SQLite。只保留有中文释义的行。先写临时文件，成功后再替换，返回导入条数。
    @discardableResult
    public static func importCSV(data: Data, to path: String) throws -> Int {
        let tmp = path + ".importing"
        try? FileManager.default.removeItem(atPath: tmp)
        try FileManager.default.createDirectory(atPath: (path as NSString).deletingLastPathComponent,
                                                withIntermediateDirectories: true)
        var db: OpaquePointer?
        guard sqlite3_open(tmp, &db) == SQLITE_OK else { throw DictionaryError.open(tmp) }
        var closed = false
        defer {
            if !closed { sqlite3_close(db) }
            try? FileManager.default.removeItem(atPath: tmp)
        }
        func exec(_ sql: String) throws {
            guard sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK else {
                throw DictionaryError.sql(String(cString: sqlite3_errmsg(db)))
            }
        }
        try exec("PRAGMA journal_mode=OFF; PRAGMA synchronous=OFF;")
        try exec("""
        CREATE TABLE entries(word TEXT NOT NULL, phonetic TEXT, translation TEXT, tag TEXT,
          collins INTEGER, oxford INTEGER, bnc INTEGER, frq INTEGER, exchange TEXT);
        BEGIN;
        """)
        var ins: OpaquePointer?
        guard sqlite3_prepare_v2(db, "INSERT INTO entries VALUES(?,?,?,?,?,?,?,?,?)", -1, &ins, nil) == SQLITE_OK else {
            throw DictionaryError.sql(String(cString: sqlite3_errmsg(db)))
        }

        let wanted = ["word", "phonetic", "translation", "tag", "collins", "oxford", "bnc", "frq", "exchange"]
        var index: [Int?] = []
        var header: [String]?
        var imported = 0
        var failure: DictionaryError?
        CSV.parse(data) { row in
            if failure != nil { return }
            guard header != nil else {
                header = row
                index = wanted.map { row.firstIndex(of: $0) }
                if index[0] == nil || index[2] == nil { failure = .badHeader(row) }
                return
            }
            func col(_ k: Int) -> String {
                guard let i = index[k], i < row.count else { return "" }
                return row[i]
            }
            let word = col(0).trimmingCharacters(in: .whitespaces)
            let translation = col(2).replacingOccurrences(of: "\\n", with: "\n").replacingOccurrences(of: "\\r", with: "")
            if word.isEmpty || translation.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return }
            sqlite3_reset(ins)
            sqlite3_bind_text(ins, 1, word, -1, SQLITE_TRANSIENT)
            sqlite3_bind_text(ins, 2, col(1), -1, SQLITE_TRANSIENT)
            sqlite3_bind_text(ins, 3, translation, -1, SQLITE_TRANSIENT)
            sqlite3_bind_text(ins, 4, col(3), -1, SQLITE_TRANSIENT)
            sqlite3_bind_int(ins, 5, Int32(col(4)) ?? 0)
            sqlite3_bind_int(ins, 6, Int32(col(5)) ?? 0)
            sqlite3_bind_int(ins, 7, Int32(col(6)) ?? 0)
            sqlite3_bind_int(ins, 8, Int32(col(7)) ?? 0)
            sqlite3_bind_text(ins, 9, col(8), -1, SQLITE_TRANSIENT)
            if sqlite3_step(ins) == SQLITE_DONE { imported += 1 } else {
                failure = .sql(String(cString: sqlite3_errmsg(db)))
            }
        }
        sqlite3_finalize(ins)
        if let failure { throw failure }
        if header == nil { throw DictionaryError.badHeader([]) }
        try exec("COMMIT; CREATE INDEX idx_word ON entries(word COLLATE NOCASE);")
        sqlite3_close(db)
        closed = true
        if FileManager.default.fileExists(atPath: path) {
            _ = try FileManager.default.replaceItemAt(URL(fileURLWithPath: path), withItemAt: URL(fileURLWithPath: tmp))
        } else {
            try FileManager.default.moveItem(atPath: tmp, toPath: path)
        }
        return imported
    }
}
