import UIKit
import SwiftUI

/// 读一篇对照文章。目标词加粗，点一下查释义。
struct ArticleReaderView: View {
    let record: ArticleRecord

    @AppStorage(Prefs.articleShowZh) private var showZh = true
    @State private var lookup: WordRef?
    @State private var speech = SpeechService.shared

    private var content: ArticleContent? { record.content }

    var body: some View {
        ScrollView {
            if let content {
                VStack(alignment: .leading, spacing: 20) {
                    header(content)
                    ForEach(Array(content.paragraphs.enumerated()), id: \.offset) { _, p in
                        paragraph(p)
                    }
                    footer(content)
                }
                .padding()
                .frame(maxWidth: 700, alignment: .leading)
                .frame(maxWidth: .infinity)
            } else {
                ContentUnavailableView("文章内容无法读取", systemImage: "doc.questionmark")
            }
        }
        .environment(\.openURL, OpenURLAction { url in
            if let w = WordLink.word(from: url) {
                lookup = WordRef(word: w)
                return .handled
            }
            return .systemAction
        })
        .navigationTitle("文章")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                Button {
                    showZh.toggle()
                } label: {
                    Image(systemName: showZh ? "character.bubble.fill" : "character.bubble")
                }
                .accessibilityLabel(showZh ? "隐藏翻译" : "显示翻译")

                Button {
                    if speech.isSpeaking {
                        speech.stop()
                    } else if let content {
                        speech.speak(content.plainText)
                    }
                } label: {
                    Image(systemName: speech.isSpeaking ? "stop.circle" : "play.circle")
                }
                .accessibilityLabel(speech.isSpeaking ? "停止朗读" : "朗读全文")
            }
        }
        .sheet(item: $lookup) { ref in
            NavigationStack {
                WordLookupPage(word: ref.word)
            }
            .presentationDetents([.medium, .large])
        }
        .onDisappear { speech.stop() }
    }

    private func header(_ c: ArticleContent) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            if !c.title.isEmpty {
                Text(c.title).font(.title2.weight(.semibold))
            }
            if showZh && !c.titleZh.isEmpty {
                Text(c.titleZh).font(.subheadline).foregroundStyle(.secondary)
            }
        }
    }

    private func paragraph(_ p: ArticleContent.Paragraph) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(Array(p.sentences.enumerated()), id: \.offset) { _, s in
                VStack(alignment: .leading, spacing: 3) {
                    Text(WordLink.attributed(s.en, targets: record.words))
                        .font(.body)
                        .lineSpacing(3)
                    if showZh && !s.zh.isEmpty {
                        Text(s.zh)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                }
                .contextMenu {
                    Button {
                        speech.speak(s.en)
                    } label: {
                        Label("朗读这一句", systemImage: "speaker.wave.2")
                    }
                    Button {
                        UIPasteboard.general.string = s.en + (s.zh.isEmpty ? "" : "\n" + s.zh)
                    } label: {
                        Label("复制", systemImage: "doc.on.doc")
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func footer(_ c: ArticleContent) -> some View {
        let missing = ArticleGenerator.missing(record.words, in: c)
        VStack(alignment: .leading, spacing: 8) {
            Divider()
            Text("本篇单词（\(record.words.count)）").font(.footnote).foregroundStyle(.secondary)
            let senses = record.senses
            if senses.isEmpty {
                Text(WordLink.list(record.words))
                    .font(.subheadline)
            } else {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(record.words, id: \.self) { w in
                        HStack(alignment: .firstTextBaseline) {
                            Text(WordLink.list([w])).font(.subheadline.weight(.medium))
                            if let s = senses[w] {
                                Text(s).font(.subheadline).foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            }
            if !missing.isEmpty {
                Text("文章中未出现：\(missing.joined(separator: "、"))")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            Text("\(record.presetName) · \(record.model)")
                .font(.caption2)
                .foregroundStyle(.tertiary)
        }
    }
}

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
