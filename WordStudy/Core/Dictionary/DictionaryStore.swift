import Foundation
import SQLite3

/// 只读词典。打开 App 包里的 dict.sqlite（由 scripts/build_dict.py 生成）。
/// 查询都很快，同步调用；内部用锁串行访问同一个连接。
final class DictionaryStore: @unchecked Sendable {
    static let shared: DictionaryStore = {
        guard let url = Bundle.main.url(forResource: "dict", withExtension: "sqlite") else {
            return DictionaryStore(path: nil)
        }
        return DictionaryStore(path: url.path)
    }()

    private var db: OpaquePointer?
    private let lock = NSLock()

    /// 打开失败（包里没有词典）时为 false，界面据此提示。
    var isAvailable: Bool { db != nil }

    init(path: String?) {
        guard let path else { return }
        var handle: OpaquePointer?
        let flags = SQLITE_OPEN_READONLY | SQLITE_OPEN_NOMUTEX
        if sqlite3_open_v2(path, &handle, flags, nil) == SQLITE_OK {
            db = handle
        } else {
            sqlite3_close(handle)
        }
    }

    deinit {
        sqlite3_close(db)
    }

    // MARK: - 词书

    func books() -> [BookInfo] {
        query("SELECT id, name, grp, ord, count FROM book ORDER BY ord", []) { s in
            BookInfo(id: s.text(0), name: s.text(1), group: s.text(2), order: s.int(3), count: s.int(4))
        }
    }

    func book(id: String) -> BookInfo? {
        query("SELECT id, name, grp, ord, count FROM book WHERE id = ?", [id]) { s in
            BookInfo(id: s.text(0), name: s.text(1), group: s.text(2), order: s.int(3), count: s.int(4))
        }.first
    }

    /// 词书里从 offset 开始的若干个词，按词书顺序。
    func words(inBook id: String, offset: Int, limit: Int) -> [String] {
        query("SELECT word FROM book_word WHERE book_id = ? AND ord >= ? ORDER BY ord LIMIT ?",
              [id, offset, limit]) { $0.text(0) }
    }

    func allWords(inBook id: String) -> [String] {
        query("SELECT word FROM book_word WHERE book_id = ? ORDER BY ord", [id]) { $0.text(0) }
    }

    // MARK: - 查词

    /// 精确查一个词（不区分大小写），不做词形还原。
    func entry(_ word: String) -> DictEntry? {
        let w = word.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !w.isEmpty else { return nil }
        return query("""
            SELECT word, phonetic, us, uk, translation, definition, tags, collins, oxford, exchange,
                   book_trans, phrases, sentences
            FROM entry WHERE word = ? LIMIT 1
            """, [w]) { s in
            Self.makeEntry(s, lemma: nil)
        }.first
    }

    /// 查词：先查原词；查不到或原词是变形时，给出原形。
    /// 返回顺序：原词词条（若有），原形词条（若不同且存在）。
    func lookup(_ raw: String) -> [DictEntry] {
        let word = Self.normalize(raw)
        guard !word.isEmpty else { return [] }
        var out: [DictEntry] = []
        let direct = entry(word)
        let lemma = lemmaOf(word)
        if let direct {
            out.append(DictEntry(copy: direct, lemma: lemma))
        }
        if let lemma, lemma.lowercased() != word.lowercased(), let base = entry(lemma) {
            out.append(base)
        }
        if out.isEmpty, word != word.lowercased(), let lower = entry(word.lowercased()) {
            out.append(lower)
        }
        return out
    }

    func lemmaOf(_ word: String) -> String? {
        let key = word.lowercased()
        cacheLock.lock()
        if let hit = lemmaCache[key] { cacheLock.unlock(); return hit }
        cacheLock.unlock()
        let found = query("SELECT lemma FROM inflection WHERE form = ? LIMIT 1", [word]) { $0.text(0) }.first
        cacheLock.lock()
        if lemmaCache.count > 20000 { lemmaCache.removeAll() }
        lemmaCache[key] = .some(found)
        cacheLock.unlock()
        return found
    }

    /// 阅读页每个词都要查一次原形，缓存起来。
    private var lemmaCache: [String: String?] = [:]
    private let cacheLock = NSLock()

    /// 前缀搜索，按词频排序。
    func search(prefix: String, limit: Int = 50) -> [SearchHit] {
        let p = Self.normalize(prefix)
        guard !p.isEmpty else { return [] }
        let escaped = p.replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "%", with: "\\%")
            .replacingOccurrences(of: "_", with: "\\_")
        return query("""
            SELECT word, translation FROM entry WHERE word LIKE ? ESCAPE '\\'
            ORDER BY (word = ? COLLATE NOCASE) DESC, CASE WHEN frq > 0 THEN frq ELSE 999999 END, length(word)
            LIMIT ?
            """, [escaped + "%", p, limit]) { s in
            SearchHit(word: s.text(0), meaning: s.text(1).components(separatedBy: "\n").first ?? "")
        }
    }

    /// 只要简短释义（列表用）。
    func shortMeaning(_ word: String) -> String {
        entry(word)?.shortMeaning ?? ""
    }

    static func normalize(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines.union(.punctuationCharacters))
        return trimmed.replacingOccurrences(of: "\u{2019}", with: "'")
    }

    // MARK: - SQLite

    private static func makeEntry(_ s: Row, lemma: String?) -> DictEntry {
        let bookTrans = decodePairs(s.text(10)).map { DictEntry.Sense(pos: $0.en, text: $0.zh) }
        let translation = lines(s.text(4))
        let exchange = s.text(9)
        let senses = bookTrans.isEmpty
            ? translation.map { DictEntry.Sense(pos: "", text: $0) }
            : bookTrans
        return DictEntry(
            word: s.text(0),
            phoneticUS: s.text(2),
            phoneticUK: s.text(3),
            phonetic: s.text(1),
            senses: senses,
            translationLines: translation,
            definitionLines: lines(s.text(5)),
            phrases: decodePairs(s.text(11)),
            sentences: decodePairs(s.text(12)),
            forms: ExchangeParser.forms(exchange),
            lemma: lemma ?? ExchangeParser.parse(exchange)["0"],
            examTags: ExamTag.display(s.text(6)),
            collins: s.int(7),
            oxford: s.int(8) > 0
        )
    }

    private static func lines(_ s: String) -> [String] {
        s.components(separatedBy: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }

    /// 词书数据里的数组都是 [[a, b], ...] 形式。
    private static func decodePairs(_ json: String) -> [DictEntry.Pair] {
        guard let data = json.data(using: .utf8),
              let arr = try? JSONSerialization.jsonObject(with: data) as? [[String]] else { return [] }
        return arr.compactMap { $0.count >= 2 ? DictEntry.Pair(en: $0[0], zh: $0[1]) : nil }
    }

    struct Row {
        let stmt: OpaquePointer
        func text(_ i: Int32) -> String {
            guard let c = sqlite3_column_text(stmt, i) else { return "" }
            return String(cString: c)
        }
        func int(_ i: Int32) -> Int { Int(sqlite3_column_int64(stmt, i)) }
    }

    private func query<T>(_ sql: String, _ args: [Any], map: (Row) -> T) -> [T] {
        lock.lock()
        defer { lock.unlock() }
        guard let db else { return [] }
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else { return [] }
        defer { sqlite3_finalize(stmt) }
        let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        for (i, a) in args.enumerated() {
            let idx = Int32(i + 1)
            switch a {
            case let v as Int: sqlite3_bind_int64(stmt, idx, Int64(v))
            case let v as String: sqlite3_bind_text(stmt, idx, v, -1, transient)
            default: sqlite3_bind_null(stmt, idx)
            }
        }
        var out: [T] = []
        while sqlite3_step(stmt) == SQLITE_ROW {
            out.append(map(Row(stmt: stmt)))
        }
        return out
    }
}

extension DictEntry {
    init(copy e: DictEntry, lemma: String?) {
        self.init(word: e.word, phoneticUS: e.phoneticUS, phoneticUK: e.phoneticUK, phonetic: e.phonetic,
                  senses: e.senses, translationLines: e.translationLines, definitionLines: e.definitionLines,
                  phrases: e.phrases, sentences: e.sentences, forms: e.forms,
                  lemma: lemma ?? e.lemma, examTags: e.examTags, collins: e.collins, oxford: e.oxford)
    }
}
