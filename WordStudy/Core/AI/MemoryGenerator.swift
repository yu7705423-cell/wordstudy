import Foundation

/// AI 辅助记忆的两种写法。
enum MemoryMode: Int, CaseIterable, Identifiable, Sendable {
    /// 全英文，每句附中文翻译。
    case bilingual = 0
    /// 中文为主，目标单词用英文，例如「我今天有点 tired」。
    case mixed = 1

    var id: Int { rawValue }
    var title: String {
        switch self {
        case .bilingual: "英文 + 中文对照"
        case .mixed: "中英夹杂"
        }
    }
}

/// 生成结果：每个词一段小对话，加一篇用上全部单词的短文。
struct MemoryContent: Codable, Hashable, Sendable {
    struct Line: Codable, Hashable, Sendable {
        var speaker: String
        var text: String
        var zh: String
    }
    struct Dialogue: Codable, Hashable, Sendable {
        var word: String
        var lines: [Line]
    }

    var dialogues: [Dialogue]
    var story: ArticleContent
}

enum MemoryGenerator {
    /// 一次请求放多少个单词，默认值。超过就拆成几批，每批一次请求。
    static let defaultBatchSize = 15
    static let defaultLines = 4

    static func messages(words: [String], mode: MemoryMode, lines: Int, senses: [String: String] = [:]) -> [ChatMessage] {
        let list = words.map { w in senses[w].map { "- \(w) (\($0))" } ?? "- \(w)" }.joined(separator: "\n")
        let n = max(2, lines)
        let storyLen = max(100, min(words.count * 18, 700))
        let system = """
        You help Chinese learners memorise English words. \
        Reply with a single JSON object and nothing else: no Markdown, no code fences, no commentary.
        """
        let style: String
        switch mode {
        case .bilingual:
            style = """
            Write everything in English. Put a natural Chinese translation of each line or sentence in "zh".
            """
        case .mixed:
            style = """
            Write in Chinese, but say each target word in English inside the Chinese sentence, the way bilingual speakers \
            mix languages (for example: 我今天有点 tired，不想出门。). Only the target words are in English; \
            everything else is Chinese. Leave "zh" as an empty string.
            """
        }
        let senseRule = senses.isEmpty ? "" : """

        Where a target word is followed by a part of speech and a Chinese gloss, use it in exactly that sense.
        """
        let user = """
        Target words (\(words.count)):
        \(list)

        1. For each target word, in the order given, write a short everyday dialogue of \(n) lines between two people, A and B, that uses the word naturally. Keep the other words simple.
        2. Then write one short story of about \(storyLen) words that uses all the target words.
        \(style)\(senseRule)

        JSON format:
        {"dialogues": [{"word": "target word", "lines": [{"speaker": "A", "text": "...", "zh": "..."}]}], \
        "story": {"title": "...", "title_zh": "...", "paragraphs": [{"sentences": [{"en": "...", "zh": "..."}]}]}}

        In "story", "en" holds the sentence as written (in the mixed style it is the mixed Chinese-English sentence).
        """
        return [.system(system), .user(user)]
    }

    static func parse(_ reply: String) throws -> MemoryContent {
        var s = reply.trimmingCharacters(in: .whitespacesAndNewlines)
        if let a = s.firstIndex(of: "{"), let b = s.lastIndex(of: "}"), a < b {
            s = String(s[a...b])
        }
        struct Raw: Decodable {
            struct L: Decodable { let speaker: String?; let text: String?; let zh: String? }
            struct D: Decodable { let word: String?; let lines: [L]? }
            struct S: Decodable { let en: String?; let zh: String? }
            struct P: Decodable { let sentences: [S]? }
            struct St: Decodable { let title: String?; let title_zh: String?; let paragraphs: [P]? }
            let dialogues: [D]?
            let story: St?
        }
        guard let raw = try? JSONDecoder().decode(Raw.self, from: Data(s.utf8)) else { throw LLMError.parse(reply) }
        func clean(_ x: String?) -> String { (x ?? "").trimmingCharacters(in: .whitespacesAndNewlines) }
        let dialogues: [MemoryContent.Dialogue] = (raw.dialogues ?? []).compactMap { d in
            let lines = (d.lines ?? []).compactMap { l -> MemoryContent.Line? in
                let t = clean(l.text)
                return t.isEmpty ? nil : .init(speaker: clean(l.speaker), text: t, zh: clean(l.zh))
            }
            return lines.isEmpty ? nil : .init(word: clean(d.word), lines: lines)
        }
        let paragraphs = (raw.story?.paragraphs ?? []).map { p in
            ArticleContent.Paragraph(sentences: (p.sentences ?? []).compactMap { s in
                let en = clean(s.en)
                return en.isEmpty ? nil : .init(en: en, zh: clean(s.zh))
            })
        }.filter { !$0.sentences.isEmpty }
        guard !dialogues.isEmpty || !paragraphs.isEmpty else { throw LLMError.parse(reply) }
        return MemoryContent(dialogues: dialogues,
                             story: ArticleContent(title: clean(raw.story?.title), titleZh: clean(raw.story?.title_zh),
                                                   paragraphs: paragraphs))
    }

    /// 把几批结果并成一份：对话依次接上，短文各成一段。
    static func merge(_ parts: [MemoryContent]) -> MemoryContent {
        guard parts.count > 1 else { return parts.first ?? MemoryContent(dialogues: [], story: .init(title: "", titleZh: "", paragraphs: [])) }
        let first = parts[0].story
        return MemoryContent(
            dialogues: parts.flatMap(\.dialogues),
            story: ArticleContent(title: first.title, titleZh: first.titleZh, paragraphs: parts.flatMap(\.story.paragraphs)))
    }
}
