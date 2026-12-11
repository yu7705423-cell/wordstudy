import Foundation

/// 内置词书的基本信息。
struct BookInfo: Identifiable, Hashable, Sendable {
    let id: String
    let name: String
    let group: String
    let order: Int
    let count: Int
}

struct SearchHit: Identifiable, Hashable, Sendable {
    let word: String
    let meaning: String
    var id: String { word }
}

/// 词典里的一个词条。来自 ECDICT（释义、词形）与 KyleBing 词书（音标、词组、例句）。
struct DictEntry: Identifiable, Hashable, Sendable {
    struct Sense: Hashable, Sendable {
        let pos: String
        let text: String
    }
    struct Pair: Hashable, Sendable {
        let en: String
        let zh: String
    }
    struct Form: Hashable, Sendable {
        let label: String
        let word: String
    }

    var id: String { word.lowercased() }
    let word: String
    let phoneticUS: String
    let phoneticUK: String
    let phonetic: String
    /// 中文释义，每行一条。词书里有的优先用词书的（更简洁），没有就用 ECDICT 的。
    let senses: [Sense]
    /// ECDICT 的完整中文释义（每行一条）。
    let translationLines: [String]
    /// 英文释义（每行一条）。
    let definitionLines: [String]
    let phrases: [Pair]
    let sentences: [Pair]
    let forms: [Form]
    /// 若本词是变形，原形是什么。
    let lemma: String?
    let examTags: [String]
    let collins: Int
    let oxford: Bool

    /// 卡片上显示的一行音标：优先美音。
    var displayPhonetic: String {
        let p = !phoneticUS.isEmpty ? phoneticUS : (!phonetic.isEmpty ? phonetic : phoneticUK)
        return p.isEmpty ? "" : "/\(p)/"
    }

    /// 一行简短中文释义，用在列表里。
    var shortMeaning: String {
        if !senses.isEmpty {
            return senses.map { $0.pos.isEmpty ? $0.text : "\($0.pos). \($0.text)" }.joined(separator: "；")
        }
        return translationLines.first ?? ""
    }
}

enum ExchangeParser {
    static let labels: [(String, String)] = [
        ("p", "过去式"), ("d", "过去分词"), ("i", "现在分词"), ("3", "第三人称单数"),
        ("r", "比较级"), ("t", "最高级"), ("s", "复数"),
    ]

    static func parse(_ raw: String) -> [String: String] {
        var out: [String: String] = [:]
        for part in raw.split(separator: "/") {
            let kv = part.split(separator: ":", maxSplits: 1).map(String.init)
            if kv.count == 2, !kv[1].isEmpty, out[kv[0]] == nil {
                out[kv[0]] = kv[1]
            }
        }
        return out
    }

    static func forms(_ raw: String) -> [DictEntry.Form] {
        let map = parse(raw)
        return labels.compactMap { key, label in
            map[key].map { DictEntry.Form(label: label, word: $0) }
        }
    }
}

enum ExamTag {
    static let names: [String: String] = [
        "zk": "中考", "gk": "高考", "cet4": "四级", "cet6": "六级", "ky": "考研",
        "ielts": "雅思", "toefl": "托福", "gre": "GRE",
    ]
    static let order = ["zk", "gk", "cet4", "cet6", "ky", "ielts", "toefl", "gre"]

    static func display(_ raw: String) -> [String] {
        let set = Set(raw.split(separator: " ").map(String.init))
        return order.filter(set.contains).compactMap { names[$0] }
    }
}
