import SwiftData
import SwiftUI

/// 交卷结果：得分与逐题对错。
struct ExamResultView: View {
    let paper: ExamPaper
    let attempt: ExamAttempt

    enum Filter: Int { case wrong, all }
    @State private var filter: Filter = .wrong

    private var grade: AnswerKey.Grade {
        AnswerKey.grade(answers: attempt.answers, key: paper.key, numbers: ExamService.numbers(of: paper, attempt: attempt))
    }

    var body: some View {
        let g = grade
        let answers = attempt.answers
        let key = paper.key
        let shown = (filter == .wrong ? g.wrong + g.blank : g.correct + g.wrong + g.blank + g.noKey).sorted()
        List {
            Section {
                VStack(spacing: 6) {
                    if g.scored > 0 {
                        Text("\(g.correct.count) / \(g.scored)")
                            .font(.system(size: 44, weight: .semibold, design: .rounded).monospacedDigit())
                        Text("正确率 \(Int((Double(g.correct.count) / Double(g.scored) * 100).rounded()))%")
                            .foregroundStyle(.secondary)
                    } else {
                        Text("未判分").font(.title2.weight(.semibold))
                        Text("这份试卷没有答案。").foregroundStyle(.secondary)
                    }
                    Text("用时 \(TimeText.format(attempt.elapsed))").font(.footnote).foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 8)
            } footer: {
                if !g.blank.isEmpty || !g.noKey.isEmpty {
                    Text([g.blank.isEmpty ? nil : "未作答 \(g.blank.count) 题",
                          g.noKey.isEmpty ? nil : "无答案、未判分 \(g.noKey.count) 题"]
                        .compactMap { $0 }.joined(separator: "，") + "。")
                }
            }
            Section {
                Picker("显示", selection: $filter) {
                    Text("错题").tag(Filter.wrong)
                    Text("全部").tag(Filter.all)
                }
                .pickerStyle(.segmented)
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets())
            }
            Section {
                if shown.isEmpty {
                    Text(filter == .wrong ? "没有错题。" : "没有题目。").foregroundStyle(.secondary)
                }
                ForEach(shown, id: \.self) { n in
                    NavigationLink {
                        QuestionExplainView(paper: paper, number: n, correct: key[n] ?? "", chosen: answers[n] ?? "")
                    } label: {
                        ResultRow(number: n, chosen: answers[n] ?? "", correct: key[n] ?? "")
                    }
                }
            }
        }
        .navigationTitle("成绩")
        .navigationBarTitleDisplayMode(.inline)
    }
}

struct ResultRow: View {
    let number: Int
    let chosen: String
    let correct: String

    private var state: (String, Color, String) {
        if correct.isEmpty { return ("minus.circle", .secondary, "未判分") }
        if chosen.isEmpty { return ("circle.dashed", .orange, "未作答") }
        if AnswerKey.isCorrect(chosen, key: correct) { return ("checkmark.circle.fill", .green, "正确") }
        return ("xmark.circle.fill", .red, "错误")
    }

    var body: some View {
        let s = state
        HStack {
            Image(systemName: s.0).foregroundStyle(s.1)
                .accessibilityLabel(s.2)
            Text("第 \(number) 题").font(.body.monospacedDigit())
            Spacer()
            Text("作答 \(chosen.isEmpty ? "—" : chosen)").foregroundStyle(.secondary)
            if !correct.isEmpty {
                Text("答案 \(correct)").fontWeight(.medium)
            }
        }
        .font(.subheadline)
    }
}

/// 单题详情与 AI 解析。解析存在错题本那一题上，看过一次不再调接口。
struct QuestionExplainView: View {
    let paper: ExamPaper
    let number: Int
    let correct: String
    let chosen: String

    @Environment(\.modelContext) private var ctx
    @Query private var presets: [AIPreset]
    @State private var explanation: String?
    @State private var working: Task<Void, Never>?
    @State private var errorText: String?
    @State private var lookup: WordRef?

    private var preset: AIPreset? { AIPresetStore.active(presets) }

    var body: some View {
        List {
            Section {
                ResultRow(number: number, chosen: chosen, correct: correct)
            }
            Section {
                if let explanation {
                    Text(WordLink.paragraph(explanation))
                        .tint(.primary)
                        .textSelection(.enabled)
                } else if working != nil {
                    HStack {
                        ProgressView()
                        Text("正在生成解析").foregroundStyle(.secondary)
                        Spacer()
                        Button("取消") { working?.cancel(); working = nil }
                            .buttonStyle(.borderless)
                    }
                } else if let preset, preset.isComplete {
                    Button("生成 AI 解析") { explain(preset) }
                        .disabled(correct.isEmpty)
                } else {
                    NavigationLink("设置 AI 接口") { AIPresetsView() }
                }
                if let errorText {
                    Text(errorText).font(.footnote).foregroundStyle(.red)
                }
            } header: {
                Text("AI 解析")
            } footer: {
                if explanation == nil && working == nil {
                    if correct.isEmpty {
                        Text("这一题没有答案，无法生成解析。")
                    } else {
                        Text("调用 1 次 AI 接口，发送整份试卷的识别文字。识别错误可能影响解析。解析保存在错题本中，再次查看不再调用。")
                    }
                } else if let preset, explanation != nil {
                    Text("由 \(preset.name) 生成。点按单词可查词。")
                }
            }
            if explanation != nil {
                Section {
                    Button("重新生成") {
                        if let preset { explain(preset) }
                    }
                    .disabled(preset?.isComplete != true || working != nil)
                } footer: {
                    Text("再调用 1 次 AI 接口，覆盖当前解析。")
                }
            }
        }
        .navigationTitle("第 \(number) 题")
        .navigationBarTitleDisplayMode(.inline)
        .environment(\.openURL, OpenURLAction { url in
            guard let w = WordLink.word(from: url) else { return .systemAction }
            lookup = WordRef(word: w)
            return .handled
        })
        .sheet(item: $lookup) { ref in
            NavigationStack { WordLookupPage(word: ref.word) }
                .presentationDetents([.medium, .large])
        }
        .onAppear { explanation = item()?.explanation }
        .onDisappear { working?.cancel() }
    }

    private func item() -> WrongItem? {
        let pid = paper.id, n = number
        var d = FetchDescriptor<WrongItem>(predicate: #Predicate { $0.paperId == pid && $0.number == n })
        d.fetchLimit = 1
        return try? ctx.fetch(d).first
    }

    private func explain(_ preset: AIPreset) {
        errorText = nil
        let config = preset.config
        let msgs = ExamExplain.messages(paperText: paper.paperText, number: number, correct: correct, chosen: chosen)
        working = Task {
            do {
                let reply = try await LLMClient.chat(msgs, config: config)
                let text = reply.trimmingCharacters(in: .whitespacesAndNewlines)
                explanation = text
                // 做对的题本来不在错题本里；看了解析就存一份，方便以后回看
                let w = item() ?? {
                    let w = WrongItem(paperId: paper.id, number: number, correctAnswer: correct, lastAnswer: chosen)
                    w.mastered = AnswerKey.isCorrect(chosen, key: correct)
                    w.wrongCount = w.mastered ? 0 : 1
                    ctx.insert(w)
                    return w
                }()
                w.explanation = text
                w.updatedAt = .now
                try? ctx.save()
            } catch is CancellationError {
            } catch {
                errorText = error.localizedDescription
            }
            working = nil
        }
    }
}
