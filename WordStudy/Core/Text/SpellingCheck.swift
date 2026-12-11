import Foundation

/// 拼写判定与逐字母差异。纯逻辑，可单测。
enum SpellingCheck {
    enum Mark: Equatable, Sendable {
        case same(Character)
        case missing(Character)   // 正确答案里有，输入里漏了
        case extra(Character)     // 输入里多出来的
    }

    /// 判定是否拼对：忽略首尾空白与大小写，弯引号当直引号。
    static func isCorrect(input: String, answer: String) -> Bool {
        normalize(input) == normalize(answer)
    }

    static func normalize(_ s: String) -> String {
        s.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "\u{2019}", with: "'")
            .lowercased()
    }

    /// 以正确答案为准，标出输入里漏掉和多出的字母（最长公共子序列）。
    static func diff(input: String, answer: String) -> [Mark] {
        let a = Array(normalize(input)), b = Array(answer.trimmingCharacters(in: .whitespacesAndNewlines))
        let bl = b.map { Character($0.lowercased()) }
        let n = a.count, m = b.count
        var dp = Array(repeating: Array(repeating: 0, count: m + 1), count: n + 1)
        if n > 0 && m > 0 {
            for i in stride(from: n - 1, through: 0, by: -1) {
                for j in stride(from: m - 1, through: 0, by: -1) {
                    dp[i][j] = a[i] == bl[j] ? dp[i + 1][j + 1] + 1 : max(dp[i + 1][j], dp[i][j + 1])
                }
            }
        }
        var i = 0, j = 0
        var out: [Mark] = []
        while i < n || j < m {
            if i < n && j < m && a[i] == bl[j] {
                out.append(.same(b[j])); i += 1; j += 1
            } else if j < m && (i >= n || dp[i][j + 1] >= dp[i + 1][j]) {
                out.append(.missing(b[j])); j += 1
            } else {
                out.append(.extra(a[i])); i += 1
            }
        }
        return out
    }
}
