import Foundation

/// 从词条里拆出一个个义项，并挑一个给文章用。
enum SensePicker {
    struct Candidate: Hashable, Sendable {
        let pos: String
        let meaning: String
        var display: String { pos.isEmpty ? meaning : "\(pos). \(meaning)" }
    }

    /// 义项按词典顺序排（越靠前越常用）。词书释义在前，ECDICT 的补充义项在后。
    static func candidates(_ e: DictEntry) -> [Candidate] {
        candidateGroups(e).primary + candidateGroups(e).extra
    }

    /// primary：词书释义拆出的义项；extra：ECDICT 补充的、词书里没有的义项（往往更偏）。
    static func candidateGroups(_ e: DictEntry) -> (primary: [Candidate], extra: [Candidate]) {
        var out: [Candidate] = []
        var seen = Set<String>()
        func add(pos: String, text: String) {
            for part in text.split(whereSeparator: { "；;，,".contains($0) }) {
                let m = part.trimmingCharacters(in: .whitespacesAndNewlines)
                guard usable(m), !seen.contains(m) else { continue }
                seen.insert(m)
                out.append(Candidate(pos: pos, meaning: m))
            }
        }
        for s in e.senses {
            let (p, t) = s.pos.isEmpty ? splitPos(s.text) : (s.pos, s.text)
            add(pos: p, text: t)
        }
        let primaryCount = out.count
        for line in e.translationLines {
            let (p, t) = splitPos(line)
            add(pos: p, text: t)
        }
        return (Array(out[..<primaryCount]), Array(out[primaryCount...]))
    }

    /// 不计入「共用汉字」的虚字。
    private static let functionChars: Set<Character> = Set("的地得使把将之了一被于在为是有")

    private static func coreChars(_ m: String) -> Set<Character> {
        Set(m.filter { c in
            c.unicodeScalars.allSatisfy { (0x4E00...0x9FFF).contains($0.value) } && !functionChars.contains(c)
        })
    }

    /// 和最常用义项意思不同的义项：与它共用任何一个实词汉字的都算近义，排除。
    static func uncommonCandidates(_ e: DictEntry) -> [Candidate] {
        let g = candidateGroups(e)
        guard let first = (g.primary + g.extra).first else { return [] }
        let core = coreChars(first.meaning)
        func far(_ c: Candidate) -> Bool { c != first && coreChars(c.meaning).isDisjoint(with: core) }
        let p = g.primary.filter(far)
        return p.isEmpty ? g.extra.filter(far) : p
    }

    /// 「vt. 放弃, 抛弃」拆成 ("vt", "放弃, 抛弃")。
    static func splitPos(_ line: String) -> (String, String) {
        let s = line.trimmingCharacters(in: .whitespaces)
        guard let dot = s.firstIndex(of: "."), s.distance(from: s.startIndex, to: dot) <= 6 else { return ("", s) }
        let head = s[s.startIndex..<dot]
        guard !head.isEmpty, head.allSatisfy({ $0.isASCII && ($0.isLetter || $0 == "&") }) else { return ("", s) }
        return (String(head), String(s[s.index(after: dot)...]).trimmingCharacters(in: .whitespaces))
    }

    private static func usable(_ m: String) -> Bool {
        if m.isEmpty || m.count > 24 { return false }
        if m.contains("[") || m.contains("]") || m.contains("【") || m.contains("】") { return false }
        for bad in ["人名", "地名", "姓氏", "网络", "缩写", "过去式", "过去分词", "现在分词", "复数", "第三人称"] where m.contains(bad) { return false }
        // 至少带一个汉字，纯英文或符号的不算释义
        return m.unicodeScalars.contains { (0x4E00...0x9FFF).contains($0.value) }
    }

    /// uncommon 为 true 时从「和最常用义项意思不同」的义项里随机挑；挑不出来就用最常用的那个。
    static func pick<R: RandomNumberGenerator>(_ e: DictEntry, uncommon: Bool, using rng: inout R) -> Candidate? {
        guard let first = candidates(e).first else { return nil }
        guard uncommon else { return first }
        return uncommonCandidates(e).randomElement(using: &rng) ?? first
    }

    /// 给一组单词各挑一个义项。返回 [单词: "n. 弹簧"]，词典里没有的词不在结果里。
    static func assign(_ words: [String], uncommon: Bool) -> [String: String] {
        var rng = SystemRandomNumberGenerator()
        var out: [String: String] = [:]
        for w in words {
            if let e = DictionaryStore.shared.entry(w), let c = pick(e, uncommon: uncommon, using: &rng) {
                out[w] = c.display
            }
        }
        return out
    }
}
