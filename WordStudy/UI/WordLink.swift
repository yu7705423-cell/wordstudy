import Foundation
import SwiftUI

struct WordRef: Identifiable, Hashable {
    let word: String
    var id: String { word }
}

/// 把文字里的单词做成可点的链接。
enum WordLink {
    static let scheme = "wordstudy"

    static func url(_ word: String) -> URL? {
        var c = URLComponents()
        c.scheme = scheme
        c.host = "word"
        c.queryItems = [URLQueryItem(name: "w", value: word)]
        return c.url
    }

    static func word(from url: URL) -> String? {
        guard url.scheme == scheme, url.host == "word" else { return nil }
        return URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "w" }?.value
    }

    /// 句子：目标词（含变形）加粗、可点。
    static func attributed(_ sentence: String, targets: [String]) -> AttributedString {
        var out = AttributedString()
        for t in ArticleGenerator.tokenize(sentence, targets: targets) {
            var a = AttributedString(t.text)
            if t.target != nil {
                a.inlinePresentationIntent = .stronglyEmphasized
                a.link = url(t.text)
            }
            out += a
        }
        return out
    }

    /// 单词列表：每个词可点，用顿号隔开。
    static func list(_ words: [String]) -> AttributedString {
        var out = AttributedString()
        for (i, w) in words.enumerated() {
            if i > 0 { out += AttributedString("  ") }
            var a = AttributedString(w)
            a.link = url(w)
            out += a
        }
        return out
    }
}

extension WordLink {
    /// 单词的「基本形」：词典能还原的用原形，否则用小写原词。选词、生词本标记都按它算。
    static func baseForm(_ token: String) -> String {
        let w = DictionaryStore.normalize(token).lowercased()
        if let lemma = DictionaryStore.shared.lemmaOf(w) { return lemma.lowercased() }
        return w
    }

    /// 整段文字：每个英文单词都可点。
    /// - targets: 加粗的目标词（含变形）
    /// - marked: 加下划线的基本形（生词本里的词）
    /// - selected: 底色标出的基本形（选词模式下选中的词）
    /// 调用方给 Text 加 .tint(.primary)，链接就和正文同色。
    static func paragraph(_ text: String, targets: [String] = [], marked: Set<String> = [],
                          selected: Set<String> = []) -> AttributedString {
        var out = AttributedString()
        for t in ArticleGenerator.tokenize(text, targets: targets) {
            var a = AttributedString(t.text)
            if t.text.unicodeScalars.contains(where: { $0.isASCII && CharacterSet.letters.contains($0) }) {
                a.link = url(t.text)
                let base = baseForm(t.text)
                if t.target != nil { a.inlinePresentationIntent = .stronglyEmphasized }
                if marked.contains(base) { a.swiftUI.underlineStyle = Text.LineStyle(pattern: .solid) }
                if selected.contains(base) { a.swiftUI.backgroundColor = Color.yellow.opacity(0.45) }
            }
            out += a
        }
        return out
    }
}
