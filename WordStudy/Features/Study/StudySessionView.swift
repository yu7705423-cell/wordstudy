import SwiftData
import SwiftUI

struct StudySessionView: View {
    @State var session: StudySession
    @Environment(\.dismiss) private var dismiss
    @FocusState private var spellingFocused: Bool
    @State private var memoryWords: WordList?

    var body: some View {
        NavigationStack {
            content
                .navigationBarTitleDisplayMode(.inline)
                .toolbar { toolbar }
        }
        .interactiveDismissDisabled()
        .sheet(item: $memoryWords) { list in
            NavigationStack { MemoryView(words: list.words, sourceTitle: "背单词") }
        }
    }

    @ViewBuilder
    private var content: some View {
        switch session.phase {
        case .front:
            frontView
        case .spelling:
            spellingView
        case .revealed:
            revealedView
        case .finished:
            finishedView
        }
    }

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        ToolbarItem(placement: .cancellationAction) {
            Button("结束") { dismiss() }
        }
        ToolbarItem(placement: .principal) {
            if session.phase != .finished {
                Text("剩余 \(session.remaining)")
                    .font(.subheadline.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
        }
        ToolbarItemGroup(placement: .primaryAction) {
            Button {
                session.undo()
            } label: {
                Image(systemName: "arrow.uturn.backward")
            }
            .disabled(!session.canUndo)
            .accessibilityLabel("撤销上一次评分")

            Menu {
                Picker("拼写", selection: spellingBinding) {
                    Text("按词书设置").tag(Int?.none)
                    Text("本次全部拼写").tag(Int?.some(1))
                    Text("本次不拼写").tag(Int?.some(0))
                }
            } label: {
                Image(systemName: "character.cursor.ibeam")
            }
            .accessibilityLabel("拼写设置")
        }
    }

    private var spellingBinding: Binding<Int?> {
        Binding {
            session.spellingOverride.map { $0 ? 1 : 0 }
        } set: {
            session.spellingOverride = $0.map { $0 == 1 }
        }
    }

    // MARK: - 正面

    private var frontView: some View {
        VStack(spacing: 16) {
            Spacer()
            if let item = session.current {
                Text(item.word)
                    .font(.system(size: 44, weight: .semibold))
                    .minimumScaleFactor(0.4)
                    .lineLimit(2)
                    .multilineTextAlignment(.center)
                if let e = session.entry, !e.displayPhonetic.isEmpty {
                    Text(e.displayPhonetic).foregroundStyle(.secondary)
                }
                SpeakButton(text: item.word)
                    .font(.title2)
                if item.isNew {
                    Text("新词").font(.caption).foregroundStyle(.secondary)
                }
            }
            Spacer()
            Button {
                session.reveal()
            } label: {
                Text("显示答案").frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
        }
        .padding()
    }

    // MARK: - 拼写

    private var spellingView: some View {
        Form {
            Section {
                VStack(alignment: .leading, spacing: 8) {
                    if let e = session.entry {
                        ForEach(Array(e.senses.prefix(4).enumerated()), id: \.offset) { _, s in
                            Text(s.pos.isEmpty ? s.text : "\(s.pos). \(s.text)")
                        }
                    }
                    if let item = session.current {
                        HStack {
                            if let e = session.entry, !e.displayPhonetic.isEmpty {
                                Text(e.displayPhonetic).foregroundStyle(.secondary)
                            }
                            SpeakButton(text: item.word)
                            Spacer()
                            Text("\(item.word.count) 个字母").font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
                .padding(.vertical, 4)
            } header: {
                Text("根据释义与发音拼写单词")
            }

            Section {
                TextField("输入单词", text: $session.spellingInput)
                    .font(.title3)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .focused($spellingFocused)
                    .submitLabel(.done)
                    .onSubmit(submit)
            }

            Section {
                Button("提交", action: submit)
                    .disabled(session.spellingInput.trimmingCharacters(in: .whitespaces).isEmpty)
                Button("不会", role: .destructive) { session.giveUpSpelling() }
            }
        }
        .onAppear { spellingFocused = true }
    }

    private func submit() {
        guard !session.spellingInput.trimmingCharacters(in: .whitespaces).isEmpty else { return }
        session.submitSpelling()
    }

    // MARK: - 答案

    private var revealedView: some View {
        List {
            if let correct = session.spellingCorrect, let item = session.current {
                Section("拼写") {
                    if correct {
                        Label("拼写正确", systemImage: "checkmark.circle")
                    } else {
                        if !session.spellingInput.isEmpty {
                            SpellingDiffText(input: session.spellingInput, answer: item.word)
                        }
                        Label("拼写错误，本次记为「忘记」", systemImage: "xmark.circle")
                            .foregroundStyle(.red)
                    }
                }
            }
            if let item = session.current, let lines = session.contextSentences[item.word.lowercased()], !lines.isEmpty {
                Section {
                    ForEach(Array(lines.enumerated()), id: \.offset) { _, s in
                        PairRow(pair: DictEntry.Pair(en: s.en, zh: s.zh))
                    }
                } header: {
                    Text("文章中的句子")
                } footer: {
                    if let sense = session.contextSenses[item.word.lowercased()] {
                        Text("文章中的释义：\(sense)")
                    }
                }
            }
            if let e = session.entry {
                WordDetailSections(entry: e)
            } else if let item = session.current {
                Section {
                    Text(item.word).font(.largeTitle.weight(.semibold))
                    Text("词典中没有该词的释义").foregroundStyle(.secondary)
                }
            }
        }
        .safeAreaInset(edge: .bottom) {
            gradeBar
        }
    }

    private var gradeBar: some View {
        VStack(spacing: 8) {
            if session.spellingCorrect == false {
                Button {
                    session.answer(.again)
                } label: {
                    Text("继续").frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
            } else {
                HStack(spacing: 8) {
                    ForEach(Grade.allCases) { g in
                        Button {
                            session.answer(g)
                        } label: {
                            VStack(spacing: 2) {
                                Text(g.title).font(.headline)
                                if let due = session.previews[g] {
                                    Text(IntervalText.describe(from: .now, to: due))
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                }
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 4)
                        }
                        .buttonStyle(.bordered)
                        .tint(g == .again ? .red : (g == .hard ? .orange : (g == .good ? .green : .blue)))
                    }
                }
            }
        }
        .padding(.horizontal)
        .padding(.vertical, 8)
        .background(.bar)
    }

    // MARK: - 结束

    private var finishedView: some View {
        VStack(spacing: 20) {
            ContentUnavailableView {
                Label("本次学习完成", systemImage: "checkmark.seal")
            } description: {
                Text("新学 \(session.newCount) 个，复习 \(session.reviewedCount) 次，其中忘记 \(session.againCount) 次。")
            }
            VStack(spacing: 12) {
                if !session.studiedWords.isEmpty {
                    Button {
                        memoryWords = WordList(words: session.studiedWords)
                    } label: {
                        Text("用本次单词生成 AI 辅助记忆").frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.large)
                }
                Button {
                    dismiss()
                } label: {
                    Text("完成").frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
            }
            .padding()
        }
    }
}

/// 拼写差异：漏掉的字母标红加下划线，多出的字母划掉。
struct SpellingDiffText: View {
    let input: String
    let answer: String

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            LabeledContent("你的输入") {
                Text(input).strikethrough(color: .red).foregroundStyle(.secondary)
            }
            LabeledContent("对照") {
                Text(attributed)
            }
        }
        .font(.title3.monospaced())
    }

    private var attributed: AttributedString {
        var out = AttributedString()
        for m in SpellingCheck.diff(input: input, answer: answer) {
            switch m {
            case .same(let c):
                out += AttributedString(String(c))
            case .missing(let c):
                var a = AttributedString(String(c))
                a.swiftUI.foregroundColor = Color.red
                a.swiftUI.underlineStyle = Text.LineStyle(pattern: .solid)
                out += a
            case .extra(let c):
                var a = AttributedString(String(c))
                a.swiftUI.foregroundColor = Color.secondary
                a.swiftUI.strikethroughStyle = Text.LineStyle(pattern: .solid)
                out += a
            }
        }
        return out
    }
}
