import Foundation
import NaturalLanguage

/// 文章内容：按段落、句子存英文与中文对照。
struct ArticleContent: Codable, Hashable, Sendable {
    struct Sentence: Codable, Hashable, Sendable {
        var en: String
        var zh: String
    }
    struct Paragraph: Codable, Hashable, Sendable {
        var sentences: [Sentence]
    }

    var title: String
    var titleZh: String
    var paragraphs: [Paragraph]

    var allSentences: [Sentence] { paragraphs.flatMap(\.sentences) }
    var plainText: String {
        paragraphs.map { $0.sentences.map(\.en).joined(separator: " ") }.joined(separator: "\n\n")
    }
}

/// 把一组单词写成一篇对照文章。提示词、解析、目标词匹配都在这里。
enum ArticleGenerator {
    /// 一篇文章里放多少个单词，默认值。超过就分成几篇、每篇一次请求。
    static let defaultBatchSize = 20

    static func batches(_ words: [String], size: Int) -> [[String]] {
        let n = max(1, size)
        return stride(from: 0, to: words.count, by: n).map { Array(words[$0..<min($0 + n, words.count)]) }
    }

    /// senses：每个词指定要用的释义（词性 + 中文），没有的词不限定。
    static func messages(words: [String], senses: [String: String] = [:]) -> [ChatMessage] {
        let target = max(120, min(words.count * 18, 900))
        let system = """
        You write short reading passages for Chinese learners of English. \
        Reply with a single JSON object and nothing else: no Markdown, no code fences, no commentary.
        """
        let list: String
        let senseRule: String
        if senses.isEmpty {
            list = words.joined(separator: ", ")
            senseRule = "Use the target words with their common meanings."
        } else {
            list = words.map { w in senses[w].map { "- \(w) (\($0))" } ?? "- \(w)" }.joined(separator: "\n")
            senseRule = "Where a target word is followed by a part of speech and a Chinese gloss in parentheses, use the word in exactly that sense and part of speech, even if it is not the most common one. The Chinese translation of that sentence must reflect that sense."
        }
        let user = """
        Target words (\(words.count)):
        \(list)

        Write one coherent English passage (a short story, diary entry or article) of about \(target) words that uses every target word at least once. Inflected forms (plural, past tense, -ing) count. Keep the surrounding vocabulary simple so the target words carry the difficulty. \(senseRule)

        Give a natural Chinese translation for every English sentence.

        JSON format:
        {"title": "English title", "title_zh": "中文标题", "paragraphs": [{"sentences": [{"en": "One English sentence.", "zh": "对应的中文翻译。"}]}]}

        Each item in "sentences" holds exactly one English sentence and its translation.
        """
        return [.system(system), .user(user)]
    }

    /// 从模型回复里取出 JSON：去掉代码块围栏，取第一个 { 到最后一个 }。
    static func parse(_ reply: String) throws -> ArticleContent {
        var s = reply.trimmingCharacters(in: .whitespacesAndNewlines)
        if let a = s.firstIndex(of: "{"), let b = s.lastIndex(of: "}"), a < b {
            s = String(s[a...b])
        }
        struct Raw: Decodable {
            struct P: Decodable { let sentences: [S]? }
            struct S: Decodable { let en: String?; let zh: String? }
            let title: String?
            let title_zh: String?
            let paragraphs: [P]?
        }
        guard let raw = try? JSONDecoder().decode(Raw.self, from: Data(s.utf8)) else {
            throw LLMError.parse(reply)
        }
        let paragraphs = (raw.paragraphs ?? []).map { p in
            ArticleContent.Paragraph(sentences: (p.sentences ?? []).compactMap { s in
                let en = (s.en ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                return en.isEmpty ? nil : .init(en: en, zh: (s.zh ?? "").trimmingCharacters(in: .whitespacesAndNewlines))
            })
        }.filter { !$0.sentences.isEmpty }
        guard !paragraphs.isEmpty else { throw LLMError.parse(reply) }
        return ArticleContent(title: raw.title ?? "", titleZh: raw.title_zh ?? "", paragraphs: paragraphs)
    }

    // MARK: - 目标词匹配

    /// 一个句子切成若干段，标出哪些是目标词（含变形）。
    struct Token: Hashable {
        let text: String
        /// 命中的目标词（原样），不是目标词为 nil。
        let target: String?
    }

    static func tokenize(_ sentence: String, targets: [String]) -> [Token] {
        let keys = Dictionary(targets.map { ($0.lowercased(), $0) }, uniquingKeysWith: { a, _ in a })
        let tokenizer = NLTokenizer(unit: .word)
        tokenizer.string = sentence
        var out: [Token] = []
        var cursor = sentence.startIndex
        tokenizer.enumerateTokens(in: sentence.startIndex..<sentence.endIndex) { range, _ in
            if cursor < range.lowerBound {
                out.append(Token(text: String(sentence[cursor..<range.lowerBound]), target: nil))
            }
            let word = String(sentence[range])
            out.append(Token(text: word, target: match(word, keys: keys)))
            cursor = range.upperBound
            return true
        }
        if cursor < sentence.endIndex {
            out.append(Token(text: String(sentence[cursor...]), target: nil))
        }
        return out
    }

    private static func match(_ word: String, keys: [String: String]) -> String? {
        let w = word.lowercased().replacingOccurrences(of: "\u{2019}", with: "'")
        if let t = keys[w] { return t }
        if let lemma = DictionaryStore.shared.lemmaOf(w), let t = keys[lemma.lowercased()] { return t }
        return nil
    }

    /// 每个目标词在文章里出现的句子。
    static func sentences(for targets: [String], in content: ArticleContent) -> [String: [ArticleContent.Sentence]] {
        var out: [String: [ArticleContent.Sentence]] = [:]
        for s in content.allSentences {
            let hits = Set(tokenize(s.en, targets: targets).compactMap(\.target))
            for h in hits { out[h.lowercased(), default: []].append(s) }
        }
        return out
    }

    /// 文章里没用上的目标词。
    static func missing(_ targets: [String], in content: ArticleContent) -> [String] {
        let used = sentences(for: targets, in: content)
        return targets.filter { used[$0.lowercased()] == nil }
    }
}
