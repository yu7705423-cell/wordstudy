import Foundation

/// 答案表：解析、比对、判分。纯逻辑，可单测。
enum AnswerKey {
    // MARK: - 存取

    static func encode(_ key: [Int: String]) -> String {
        let dict = Dictionary(uniqueKeysWithValues: key.map { (String($0.key), $0.value) })
        return (try? String(data: JSONEncoder().encode(dict), encoding: .utf8)) ?? "{}"
    }

    static func decode(_ json: String) -> [Int: String] {
        guard let dict = try? JSONDecoder().decode([String: String].self, from: Data(json.utf8)) else { return [:] }
        var out: [Int: String] = [:]
        for (k, v) in dict { if let n = Int(k) { out[n] = v } }
        return out
    }

    // MARK: - 解析

    /// 全角转半角，统一几种标点。
    static func normalize(_ s: String) -> String {
        var out = ""
        for u in s.unicodeScalars {
            switch u.value {
            case 0xFF01...0xFF5E: out.unicodeScalars.append(Unicode.Scalar(u.value - 0xFEE0)!)  // 全角 ASCII
            case 0x3000: out.append(" ")
            case 0x3001, 0xFF64: out.append(",")   // 、
            case 0x3002: out.append(".")           // 。
            case 0x2014, 0x2013, 0x2212, 0xFF5E, 0x301C: out.append("-")  // 各种破折号、波浪线
            default: out.unicodeScalars.append(u)
            }
        }
        return out
    }

    /// 答案常见写法：
    /// - 区间：「1-5 ABCDA」「1~5: A B C D A」「6—10 BDACB」
    /// - 单题：「1. A」「1.A」「1、B」「(1) C」「1) D」「1:A」「21. ABD」（多选）
    static func parse(_ raw: String) -> [Int: String] {
        var text = normalize(raw)
        var key: [Int: String] = [:]

        // 区间写法先处理，处理过的地方抹掉，免得被单题规则再认一遍
        let rangePattern = #"(?<![\d])(\d{1,3})\s*[-~至到]\s*(\d{1,3})\s*[:.)]?\s*((?:[A-G][\s,]*){2,})"#
        if let re = try? NSRegularExpression(pattern: rangePattern) {
            let ns = text as NSString
            var cleared = text
            for m in re.matches(in: text, range: NSRange(location: 0, length: ns.length)).reversed() {
                guard let a = Int(ns.substring(with: m.range(at: 1))), let b = Int(ns.substring(with: m.range(at: 2))),
                      b > a, b - a < 60 else { continue }
                let letters = ns.substring(with: m.range(at: 3)).filter { ("A"..."G").contains($0) }
                guard letters.count == b - a + 1 else { continue }
                for (i, c) in letters.enumerated() where key[a + i] == nil {
                    key[a + i] = String(c)
                }
                if let r = Range(m.range, in: cleared) {
                    cleared.replaceSubrange(r, with: String(repeating: " ", count: cleared[r].count))
                }
            }
            text = cleared
        }

        // 单题：题号后面跟分隔符（或空格），再跟大写字母，字母后面不能紧跟别的字母
        // 单个字母放宽到 O（四六级选词填空有 15 个选项），多个字母（多选题）只认 A–G
        let singlePattern = #"(?<![\d.])\(?(\d{1,3})\)?\s*[.,:)\-]?\s*([A-O](?![A-Za-z])|[A-G]{2,4}(?![A-Za-z]))"#
        if let re = try? NSRegularExpression(pattern: singlePattern) {
            let ns = text as NSString
            for m in re.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
                guard let n = Int(ns.substring(with: m.range(at: 1))), n > 0, n < 1000 else { continue }
                let ans = ns.substring(with: m.range(at: 2))
                if key[n] == nil { key[n] = canonical(ans) }
            }
        }
        return key
    }

    /// 试卷末尾自带答案时，取「参考答案 / 答案 / Answer Key」最后一次出现之后的部分。
    static func trailingKeySection(_ text: String) -> String? {
        let markers = ["参考答案", "答案与解析", "答案解析", "答案", "Answer Key", "ANSWER KEY", "Answers", "KEYS", "Key"]
        // 取结尾最靠后的那个标记；结尾相同（「参考答案」与「答案」）时取开头更靠前的，即更长的那个
        var best: Range<String.Index>?
        for m in markers {
            guard let r = text.range(of: m, options: .backwards) else { continue }
            if let b = best {
                if r.upperBound > b.upperBound || (r.upperBound == b.upperBound && r.lowerBound < b.lowerBound) { best = r }
            } else {
                best = r
            }
        }
        guard let start = best?.lowerBound else { return nil }
        // 只认后半部分出现的标记，前面出现的多半是题目里的字
        let ratio = Double(text.distance(from: text.startIndex, to: start)) / Double(max(1, text.count))
        return ratio > 0.4 ? String(text[start...]) : nil
    }

    /// 题号不连续的地方：1...max 里缺的题号。
    static func gaps(_ key: [Int: String], count: Int) -> [Int] {
        guard count > 0 else { return [] }
        return (1...count).filter { key[$0] == nil }
    }

    // MARK: - 判分

    /// 多选题顺序无关：去空格、转大写、排序。
    static func canonical(_ s: String) -> String {
        String(s.uppercased().filter { ("A"..."Z").contains($0) }.sorted())
    }

    static func isCorrect(_ answer: String?, key: String) -> Bool {
        guard let answer, !answer.isEmpty, !key.isEmpty else { return false }
        return canonical(answer) == canonical(key)
    }

    struct Grade: Equatable {
        var correct: [Int] = []
        var wrong: [Int] = []
        var blank: [Int] = []
        /// 没有答案、无法判分的题。
        var noKey: [Int] = []
        var scored: Int { correct.count + wrong.count + blank.count }
    }

    static func grade(answers: [Int: String], key: [Int: String], numbers: [Int]) -> Grade {
        var g = Grade()
        for n in numbers.sorted() {
            guard let k = key[n], !k.isEmpty else { g.noKey.append(n); continue }
            guard let a = answers[n], !a.isEmpty else { g.blank.append(n); continue }
            if isCorrect(a, key: k) { g.correct.append(n) } else { g.wrong.append(n) }
        }
        return g
    }

    /// 答题卡上第 n 题显示哪些选项：默认 A–D；前后 7 题内的答案用到更后面的字母（选词填空），就延长到那里。
    /// 只看本题自己的答案会泄露答案，所以看一段。
    static func options(for n: Int, key: [Int: String]) -> [String] {
        var last: Character = "D"
        for i in (n - 7)...(n + 7) {
            if let m = key[i]?.max(), m > last { last = m }
        }
        return "ABCDEFGHIJKLMNO".filter { $0 <= last }.map(String.init)
    }
}
