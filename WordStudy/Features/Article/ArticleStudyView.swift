import SwiftData
import SwiftUI

/// 文章模式：先用今日的单词生成一篇（或几篇）对照文章，读完再背单词。
struct ArticleStudyView: View {
    let items: [SessionItem]

    @Environment(\.modelContext) private var ctx
    @Environment(\.dismiss) private var dismiss
    @Query private var todays: [ArticleRecord]
    @Query(sort: \AIPreset.createdAt) private var presets: [AIPreset]

    @AppStorage(Prefs.articleScope) private var scope = 0
    @AppStorage(Prefs.articleBatch) private var batchSize = ArticleGenerator.defaultBatchSize
    @AppStorage(Prefs.articleUncommon) private var uncommon = true

    @State private var path: [UUID] = []
    @State private var task: Task<Void, Never>?
    @State private var progress: (done: Int, total: Int)?
    @State private var errorText: String?
    @State private var session: StudySession?

    init(items: [SessionItem]) {
        self.items = items
        let day = ArticleRecord.dayKey()
        _todays = Query(filter: #Predicate<ArticleRecord> { $0.dayKey == day }, sort: \ArticleRecord.createdAt)
    }

    private var newWords: [String] { items.filter(\.isNew).map(\.word) }
    private var allWords: [String] { items.map(\.word) }
    private var scopeWords: [String] { scope == 0 ? newWords : allWords }

    /// 今天的文章已经覆盖的词。
    private var covered: Set<String> {
        var s = Set<String>()
        for r in todays { for w in r.words { s.insert(w.lowercased()) } }
        return s
    }

    private var pending: [String] { scopeWords.filter { !covered.contains($0.lowercased()) } }
    private var plannedBatches: [[String]] { ArticleGenerator.batches(pending, size: batchSize) }
    private var preset: AIPreset? { AIPresetStore.active(presets) }

    var body: some View {
        NavigationStack(path: $path) {
            List {
                if !todays.isEmpty { articlesSection }
                generateSection
                if let errorText {
                    Section {
                        Text(errorText).font(.footnote).foregroundStyle(.red).textSelection(.enabled)
                        Button("重新生成") { generate() }
                    } header: {
                        Text("生成失败")
                    }
                }
            }
            .navigationTitle("文章模式")
            .navigationBarTitleDisplayMode(.inline)
            .navigationDestination(for: UUID.self) { id in
                if let r = todays.first(where: { $0.id == id }) {
                    ArticleReaderView(record: r)
                }
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") {
                        task?.cancel()
                        dismiss()
                    }
                }
            }
            .safeAreaInset(edge: .bottom) { startBar }
            .fullScreenCover(item: $session, onDismiss: { dismiss() }) { s in
                StudySessionView(session: s)
            }
        }
    }

    private var articlesSection: some View {
        Section("今日文章") {
            ForEach(todays) { r in
                NavigationLink(value: r.id) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(r.title.isEmpty ? "未命名" : r.title)
                        if !r.titleZh.isEmpty {
                            Text(r.titleZh).font(.caption).foregroundStyle(.secondary)
                        }
                        Text("\(r.words.count) 个单词").font(.caption2).foregroundStyle(.secondary)
                    }
                }
            }
            .onDelete { idx in
                for i in idx { ctx.delete(todays[i]) }
                try? ctx.save()
            }
        }
    }

    private var generateSection: some View {
        Section {
            Picker("单词范围", selection: $scope) {
                Text("今日新词（\(newWords.count)）").tag(0)
                Text("新词与复习词（\(allWords.count)）").tag(1)
            }
            Picker("释义", selection: $uncommon) {
                Text("随机不常见").tag(true)
                Text("常见").tag(false)
            }
            Stepper(value: $batchSize, in: 5...200, step: 5) {
                LabeledContent("每篇最多", value: "\(batchSize) 个单词")
            }
            if let preset {
                LabeledContent("接口", value: "\(preset.name) · \(preset.model)")
            } else {
                NavigationLink("配置 AI 接口") { AIPresetsView() }
            }

            if let progress {
                HStack {
                    ProgressView()
                    Text("正在生成第 \(min(progress.done + 1, progress.total)) / \(progress.total) 篇")
                        .padding(.leading, 8)
                    Spacer()
                    Button("取消", role: .cancel) { task?.cancel() }
                }
            } else {
                Button("生成文章") { generate() }
                    .disabled(pending.isEmpty || preset == nil)
            }
        } header: {
            Text("生成")
        } footer: {
            if pending.isEmpty {
                Text(scopeWords.isEmpty ? "今日没有需要生成文章的单词。" : "所选单词均已有今日文章。")
            } else {
                Text("待生成 \(pending.count) 个单词，共 \(plannedBatches.count) 篇，调用接口 \(plannedBatches.count) 次。失败时不会自动重试。"
                     + (uncommon ? "\n「随机不常见」：每个词从与最常用释义意思不同的释义中随机选一个，文章按该释义使用；只有一种意思的词用最常用释义。" : ""))
            }
        }
    }

    private var startBar: some View {
        Button {
            startStudy()
        } label: {
            Text("开始背单词（\(items.count)）").frame(maxWidth: .infinity)
        }
        .buttonStyle(.borderedProminent)
        .controlSize(.large)
        .disabled(items.isEmpty || progress != nil)
        .padding()
        .background(.bar)
    }

    private func generate() {
        guard let preset, progress == nil else { return }
        let batches = plannedBatches
        guard !batches.isEmpty else { return }
        let config = preset.config
        let presetName = preset.name
        let useUncommon = uncommon
        errorText = nil
        progress = (0, batches.count)
        task = Task {
            var firstId: UUID?
            for (i, words) in batches.enumerated() {
                if Task.isCancelled { break }
                do {
                    let senses = SensePicker.assign(words, uncommon: useUncommon)
                    let reply = try await LLMClient.chat(ArticleGenerator.messages(words: words, senses: senses), config: config)
                    let content = try ArticleGenerator.parse(reply)
                    let r = ArticleRecord(dayKey: ArticleRecord.dayKey(), words: words, content: content,
                                          presetName: presetName, model: config.model, senses: senses)
                    ctx.insert(r)
                    try? ctx.save()
                    if firstId == nil { firstId = r.id }
                    progress = (i + 1, batches.count)
                } catch is CancellationError {
                    break
                } catch {
                    errorText = error.localizedDescription
                    break
                }
            }
            progress = nil
            task = nil
            if let firstId { path = [firstId] }
        }
    }

    private func startStudy() {
        var context: [String: [ArticleContent.Sentence]] = [:]
        var senses: [String: String] = [:]
        let words = allWords
        for r in todays {
            for (w, s) in r.senses { senses[w.lowercased()] = s }
            guard let c = r.content else { continue }
            for (k, v) in ArticleGenerator.sentences(for: words, in: c) {
                context[k, default: []].append(contentsOf: v)
            }
        }
        session = StudySession(items: items, context: ctx, contextSentences: context, contextSenses: senses)
    }
}

enum AIPresetStore {
    /// 当前使用的预设：标为当前的那一套；没有就取第一套填全了的。
    static func active(_ presets: [AIPreset]) -> AIPreset? {
        presets.first(where: { $0.isActive && $0.isComplete }) ?? presets.first(where: \.isComplete)
    }
}
