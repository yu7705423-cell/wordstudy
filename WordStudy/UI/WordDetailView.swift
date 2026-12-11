import SwiftData
import SwiftUI

/// 朗读按钮。
struct SpeakButton: View {
    let text: String
    var accent: String? = nil
    var compact = false

    var body: some View {
        Button {
            SpeechService.shared.speak(text, accent: accent)
        } label: {
            Image(systemName: "speaker.wave.2")
                .imageScale(compact ? .small : .medium)
        }
        .buttonStyle(.borderless)
        .accessibilityLabel("朗读")
    }
}

/// 单词的完整释义。用在学习卡片的答案页、查词结果、点词弹出的释义卡。
/// 本身不带 List，由调用方放进 List 或 ScrollView 的 Section 里。
struct WordDetailSections: View {
    let entry: DictEntry
    var showHeader = true
    var onSelectWord: ((String) -> Void)? = nil

    var body: some View {
        if showHeader {
            Section {
                WordHeader(entry: entry)
            }
        }

        if !entry.senses.isEmpty {
            Section("释义") {
                ForEach(Array(entry.senses.enumerated()), id: \.offset) { _, s in
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        if !s.pos.isEmpty {
                            Text(s.pos + ".")
                                .font(.subheadline.italic())
                                .foregroundStyle(.secondary)
                        }
                        Text(s.text)
                    }
                }
            }
        }

        if !entry.sentences.isEmpty {
            Section("例句") {
                ForEach(Array(entry.sentences.enumerated()), id: \.offset) { _, p in
                    PairRow(pair: p)
                }
            }
        }

        if !entry.phrases.isEmpty {
            Section("词组") {
                ForEach(Array(entry.phrases.enumerated()), id: \.offset) { _, p in
                    HStack(alignment: .firstTextBaseline) {
                        Text(p.en).font(.body.weight(.medium))
                        Spacer(minLength: 12)
                        Text(p.zh).foregroundStyle(.secondary).multilineTextAlignment(.trailing)
                    }
                }
            }
        }

        if !entry.forms.isEmpty || entry.lemma != nil {
            Section("词形") {
                if let lemma = entry.lemma, lemma.lowercased() != entry.word.lowercased() {
                    formRow(label: "原形", word: lemma)
                }
                ForEach(entry.forms, id: \.self) { f in
                    formRow(label: f.label, word: f.word)
                }
            }
        }

        if !entry.definitionLines.isEmpty {
            Section("英文释义") {
                ForEach(Array(entry.definitionLines.enumerated()), id: \.offset) { _, line in
                    Text(line).font(.callout)
                }
            }
        }

        if entry.senses.map(\.text) != entry.translationLines, !entry.translationLines.isEmpty, !entry.senses.isEmpty,
           entry.senses.contains(where: { !$0.pos.isEmpty }) {
            Section("更多释义") {
                ForEach(Array(entry.translationLines.enumerated()), id: \.offset) { _, line in
                    Text(line).font(.callout)
                }
            }
        }
    }

    @ViewBuilder
    private func formRow(label: String, word: String) -> some View {
        if let onSelectWord {
            Button {
                onSelectWord(word)
            } label: {
                LabeledContent(label, value: word)
            }
        } else {
            LabeledContent(label, value: word)
        }
    }
}

struct WordHeader: View {
    let entry: DictEntry

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(entry.word)
                .font(.largeTitle.weight(.semibold))
                .textSelection(.enabled)
            HStack(spacing: 16) {
                if !entry.phoneticUS.isEmpty {
                    phonetic("美", entry.phoneticUS, "en-US")
                }
                if !entry.phoneticUK.isEmpty {
                    phonetic("英", entry.phoneticUK, "en-GB")
                }
                if entry.phoneticUS.isEmpty && entry.phoneticUK.isEmpty {
                    if !entry.phonetic.isEmpty {
                        Text("/\(entry.phonetic)/").foregroundStyle(.secondary)
                    }
                    SpeakButton(text: entry.word)
                }
            }
            if !entry.examTags.isEmpty || entry.collins > 0 || entry.oxford {
                HStack(spacing: 6) {
                    ForEach(entry.examTags, id: \.self) { TagLabel(text: $0) }
                    if entry.oxford { TagLabel(text: "牛津3000") }
                    if entry.collins > 0 { TagLabel(text: "柯林斯\(entry.collins)星") }
                }
            }
        }
        .padding(.vertical, 4)
    }

    private func phonetic(_ label: String, _ p: String, _ accent: String) -> some View {
        Button {
            SpeechService.shared.speak(entry.word, accent: accent)
        } label: {
            HStack(spacing: 4) {
                Text(label).font(.caption).foregroundStyle(.secondary)
                Text("/\(p)/").foregroundStyle(.secondary)
                Image(systemName: "speaker.wave.2").imageScale(.small)
            }
        }
        .buttonStyle(.borderless)
    }
}

struct TagLabel: View {
    let text: String
    var body: some View {
        Text(text)
            .font(.caption2)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(.quaternary, in: Capsule())
    }
}

struct PairRow: View {
    let pair: DictEntry.Pair
    var body: some View {
        HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 4) {
                Text(pair.en)
                if !pair.zh.isEmpty {
                    Text(pair.zh).font(.subheadline).foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 8)
            SpeakButton(text: pair.en, compact: true)
        }
    }
}

/// 加入 / 移出生词本的按钮，读写卡片上的 inNotebook。
struct NotebookToggle: View {
    let word: String
    @Environment(\.modelContext) private var ctx
    @Query private var cards: [WordCard]

    init(word: String) {
        self.word = word
        let key = word.lowercased()
        _cards = Query(filter: #Predicate<WordCard> { $0.key == key })
    }

    private var inNotebook: Bool { cards.first?.inNotebook ?? false }

    var body: some View {
        Button {
            StudyService.setNotebook(word, !inNotebook, in: ctx)
        } label: {
            Label(inNotebook ? "已在生词本" : "加入生词本",
                  systemImage: inNotebook ? "bookmark.fill" : "bookmark")
        }
    }
}

/// 查一个词并显示完整释义的页面（查词结果、点词弹出共用）。
struct WordLookupPage: View {
    let word: String

    var body: some View {
        let entries = DictionaryStore.shared.lookup(word)
        List {
            if entries.isEmpty {
                ContentUnavailableView("词典中没有该词", systemImage: "character.book.closed",
                                       description: Text(word))
            }
            ForEach(Array(entries.enumerated()), id: \.offset) { i, e in
                if i > 0 {
                    Section {
                        Text("原形").font(.footnote).foregroundStyle(.secondary)
                    }
                }
                WordDetailSections(entry: e)
            }
        }
        .navigationTitle(word)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if let first = entries.last ?? entries.first {
                ToolbarItem(placement: .primaryAction) {
                    NotebookToggle(word: first.word)
                }
            }
        }
    }
}
