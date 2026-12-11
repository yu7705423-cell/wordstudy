import Foundation

/// 把 PDF / OCR 取出来的逐行文字整理成段落。纯逻辑，可单测。
enum TextCleaner {
    /// 输入一页或整篇的原始文字，输出段落。
    static func paragraphs(_ raw: String) -> [String] {
        let text = raw
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
            .replacingOccurrences(of: "\u{00AD}", with: "")      // 软连字符
            .replacingOccurrences(of: "\u{00A0}", with: " ")
            .replacingOccurrences(of: "\u{FB01}", with: "fi")
            .replacingOccurrences(of: "\u{FB02}", with: "fl")
        let lines = text.components(separatedBy: "\n").map {
            $0.replacingOccurrences(of: "\t", with: " ").trimmingCharacters(in: .whitespaces)
        }
        let lengths = lines.filter { !$0.isEmpty }.map(\.count).sorted()
        // 一行「写满了」的长度：取长行的中位数，短于它七成的行若以句末标点结尾，视为段末。
        let full = lengths.isEmpty ? 0 : lengths[lengths.count * 3 / 4]

        var paragraphs: [String] = []
        var current = ""
        var lastLine = ""

        func flush() {
            let p = current.trimmingCharacters(in: .whitespaces)
            if !p.isEmpty { paragraphs.append(collapseSpaces(p)) }
            current = ""
            lastLine = ""
        }

        for line in lines {
            if line.isEmpty { flush(); continue }
            if isPageNoise(line) { continue }
            if current.isEmpty {
                current = line
            } else if current.hasSuffix("-"), let f = line.first, f.isLowercase,
                      let prev = current.dropLast().last, prev.isLetter {
                current.removeLast()
                current += line                          // exam-\nple → example
            } else if endsSentence(lastLine) && Double(lastLine.count) < Double(full) * 0.7 && startsSentence(line) {
                flush()
                current = line
            } else {
                current += needsSpace(between: current, and: line) ? " " + line : line
            }
            lastLine = line
        }
        flush()
        return paragraphs
    }

    /// 页码这类整行噪声：「12」「- 12 -」「第 3 页」「Page 3 of 10」「3/10」。
    static func isPageNoise(_ line: String) -> Bool {
        line.range(of: pageNoisePattern, options: [.regularExpression, .caseInsensitive]) != nil
    }

    private static let pageNoisePattern =
        #"^[\s\-–—·•|\[\]()]*(第\s*\d{1,4}\s*页|page\s*\d{1,4}(\s*(/|of)\s*\d{1,4})?|\d{1,4}(\s*/\s*\d{1,4})?)[\s\-–—·•|\[\]()]*$"#

    private static func endsSentence(_ s: String) -> Bool {
        guard let c = s.last else { return false }
        return ".!?:。！？：\"”’)）".contains(c)
    }

    private static func startsSentence(_ s: String) -> Bool {
        guard let c = s.first else { return false }
        return c.isUppercase || c.isNumber || "\"“‘(（".contains(c) || isCJK(c)
    }

    private static func isCJK(_ c: Character) -> Bool {
        c.unicodeScalars.contains { (0x4E00...0x9FFF).contains($0.value) }
    }

    /// 中文与中文之间换行不加空格，其余加空格。
    private static func needsSpace(between a: String, and b: String) -> Bool {
        guard let x = a.last, let y = b.first else { return false }
        return !(isCJK(x) && isCJK(y))
    }

    private static func collapseSpaces(_ s: String) -> String {
        var out = ""
        var lastSpace = false
        for c in s {
            if c == " " {
                if !lastSpace { out.append(c) }
                lastSpace = true
            } else {
                out.append(c)
                lastSpace = false
            }
        }
        return out
    }
}
