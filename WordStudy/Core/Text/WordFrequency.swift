import Foundation

/// 词频统计：把一段英文拆成单词，按原形合并计数。纯逻辑，查原形的函数从外面传进来，方便单测。
enum WordFrequency {
    struct Item: Identifiable, Hashable, Sendable {
        /// 统计用的词（合并变形时是原形，全小写）。
        let word: String
        var count: Int
        /// 文中实际出现的写法与次数。
        var forms: [String: Int]
        /// 第一次出现的位置（第几个词），按出现顺序排序用。
        let first: Int
        var id: String { word }

        /// 「studies×3、studied×2」：只有一种写法且就是原形时为空。
        var formsText: String {
            if forms.count == 1, forms[word] != nil { return "" }
            return forms.sorted { $0.value != $1.value ? $0.value > $1.value : $0.key < $1.key }
                .map { "\($0.key)×\($0.value)" }.joined(separator: "、")
        }
    }

    struct Result: Sendable {
        var items: [Item]
        /// 一共多少个词（含重复）。
        var totalTokens: Int
    }

    private static let tokenPattern = try! NSRegularExpression(pattern: "[A-Za-z]+(?:'[A-Za-z]+)?")

    /// 拆词：只取英文字母串，连字符拆开，缩写还原成主干（don't → do，it's → it），单个字母丢掉。
    static func tokens(_ text: String) -> [String] {
        let t = text.replacingOccurrences(of: "\u{2019}", with: "'").replacingOccurrences(of: "\u{2018}", with: "'")
        let ns = t as NSString
        var out: [String] = []
        for m in tokenPattern.matches(in: t, range: NSRange(location: 0, length: ns.length)) {
            let w = stem(ns.substring(with: m.range).lowercased())
            if w.count >= 2 { out.append(w) }
        }
        return out
    }

    static func stem(_ w: String) -> String {
        guard let apo = w.firstIndex(of: "'") else { return w }
        let head = String(w[..<apo])
        if w.hasSuffix("n't") {
            switch w {
            case "won't": return "will"
            case "can't": return "can"
            case "shan't": return "shall"
            case "ain't": return "be"
            default: return String(w.dropLast(3))
            }
        }
        return head
    }

    /// 统计。`lemma` 返回变形的原形（查不到返回 nil）；`merge` 为 false 时每种写法各算各的。
    static func count(_ paragraphs: [String], merge: Bool, lemma: (String) -> String?) -> Result {
        var map: [String: Item] = [:]
        var lemmaMemo: [String: String] = [:]
        var index = 0
        for p in paragraphs {
            for tok in tokens(p) {
                let key: String
                if merge {
                    if let m = lemmaMemo[tok] {
                        key = m
                    } else {
                        let l = lemma(tok)?.lowercased() ?? tok
                        lemmaMemo[tok] = l
                        key = l
                    }
                } else {
                    key = tok
                }
                if var item = map[key] {
                    item.count += 1
                    item.forms[tok, default: 0] += 1
                    map[key] = item
                } else {
                    map[key] = Item(word: key, count: 1, forms: [tok: 1], first: index)
                }
                index += 1
            }
        }
        return Result(items: Array(map.values), totalTokens: index)
    }

    enum Order: Int, CaseIterable, Identifiable, Sendable {
        case count, appearance, alphabet
        var id: Int { rawValue }
        var title: String {
            switch self {
            case .count: "按次数"
            case .appearance: "按出现顺序"
            case .alphabet: "按字母"
            }
        }
    }

    static func sorted(_ items: [Item], by order: Order) -> [Item] {
        switch order {
        case .count: items.sorted { $0.count != $1.count ? $0.count > $1.count : $0.first < $1.first }
        case .appearance: items.sorted { $0.first < $1.first }
        case .alphabet: items.sorted { $0.word < $1.word }
        }
    }

    /// 常见虚词：冠词、代词、介词、连词、助动词等。默认不显示，它们占了次数榜的前几十位却不用背。
    static let functionWords: Set<String> = Set("""
    a an the and or but nor so yet for if then than because as while when where whether although though \
    unless until since after before once \
    of to in on at by with from into onto upon about above below over under up down off out through between \
    among against during without within along across behind beyond around near toward towards via per \
    be is am are was were been being do does did done doing have has had having \
    will would shall should can could may might must ought \
    not no yes \
    he she it they we you me him her us them my your his its our their mine yours hers ours theirs \
    myself yourself himself herself itself ourselves yourselves themselves \
    this that these those there here who whom whose which what \
    some any all each every both either neither such own same other another \
    very too also just only even still ever more most much many few less least \
    oh ok mr mrs ms dr st etc ie eg vs
    """.split(whereSeparator: { $0 == " " || $0 == "\n" }).map(String.init))

    /// 导出成 CSV（带 BOM，Excel 直接打开不乱码）。
    static func csv(_ rows: [(item: Item, meaning: String, tags: String)]) -> String {
        func cell(_ s: String) -> String {
            s.contains(where: { $0 == "," || $0 == "\"" || $0 == "\n" })
                ? "\"" + s.replacingOccurrences(of: "\"", with: "\"\"") + "\"" : s
        }
        var lines = ["单词,次数,文中写法,释义,考试"]
        for r in rows {
            lines.append([r.item.word, String(r.item.count), r.item.formsText,
                          r.meaning.replacingOccurrences(of: "\n", with: " "), r.tags].map(cell).joined(separator: ","))
        }
        return "\u{FEFF}" + lines.joined(separator: "\r\n") + "\r\n"
    }
}
