import SwiftData
import SwiftUI

/// AI 辅助记忆：一组单词 → 逐词小对话 + 一篇短文。
struct MemoryView: View {
    let words: [String]
    var sourceTitle = ""

    @Environment(\.modelContext) private var ctx
    @Environment(\.dismiss) private var dismiss
    @Query(sort: \AIPreset.createdAt) private var presets: [AIPreset]

    @AppStorage(Prefs.memoryMode) private var modeRaw = 0
    @AppStorage(Prefs.memoryLines) private var lines = MemoryGenerator.defaultLines
    @AppStorage(Prefs.memoryBatch) private var batchSize = MemoryGenerator.defaultBatchSize
    @AppStorage(Prefs.memoryUncommon) private var uncommon = false

    @State private var task: Task<Void, Never>?
    @State private var progress: (done: Int, total: Int)?
    @State private var errorText: String?
    @State private var result: MemoryRecord?

    private var preset: AIPreset? { AIPresetStore.active(presets) }
    private var batches: [[String]] { ArticleGenerator.batches(words, size: batchSize) }
    private var mode: MemoryMode { MemoryMode(rawValue: modeRaw) ?? .bilingual }

    var body: some View {
        Form {
            Section("单词（\(words.count)）") {
                Text(words.joined(separator: ", "))
                    .font(.subheadline)
            }
            Section {
                Picker("写法", selection: $modeRaw) {
                    ForEach(MemoryMode.allCases) { Text($0.title).tag($0.rawValue) }
                }
                Stepper(value: $lines, in: 2...12) {
                    LabeledContent("每段对话", value: "\(lines) 句")
                }
                Picker("释义", selection: $uncommon) {
                    Text("常见").tag(false)
                    Text("随机不常见").tag(true)
                }
                Stepper(value: $batchSize, in: 5...100, step: 5) {
                    LabeledContent("每次请求最多", value: "\(batchSize) 个单词")
                }
            } footer: {
                Text(mode == .mixed
                     ? "中英夹杂：中文为主，目标单词用英文，例如「我今天有点 tired」。"
                     : "英文 + 中文对照：全英文，每句附中文翻译。")
            }
            Section {
                if let preset {
                    LabeledContent("接口", value: "\(preset.name) · \(preset.model)")
                } else {
                    NavigationLink("配置 AI 接口") { AIPresetsView() }
                }
                if let progress {
                    HStack {
                        ProgressView()
                        Text("正在生成第 \(min(progress.done + 1, progress.total)) / \(progress.total) 批").padding(.leading, 8)
                        Spacer()
                        Button("取消") { task?.cancel() }
                    }
                } else {
                    Button("生成") { generate() }
                        .disabled(words.isEmpty || preset == nil)
                }
            } footer: {
                Text("共 \(batches.count) 次请求。失败时不会自动重试。")
            }
            if let errorText {
                Section("生成失败") {
                    Text(errorText).font(.footnote).foregroundStyle(.red).textSelection(.enabled)
                }
            }
        }
        .navigationTitle("AI 辅助记忆")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("关闭") {
                    task?.cancel()
                    dismiss()
                }
            }
        }
        .navigationDestination(item: $result) { r in
            MemoryResultView(record: r)
        }
    }

    private func generate() {
        guard let preset, progress == nil else { return }
        let config = preset.config
        let presetName = preset.name
        let all = words, parts = batches, chosenMode = mode, n = lines, useUncommon = uncommon, title = sourceTitle
        errorText = nil
        progress = (0, parts.count)
        task = Task {
            var contents: [MemoryContent] = []
            for (i, ws) in parts.enumerated() {
                if Task.isCancelled { break }
                do {
                    let senses = useUncommon ? SensePicker.assign(ws, uncommon: true) : [:]
                    let reply = try await LLMClient.chat(
                        MemoryGenerator.messages(words: ws, mode: chosenMode, lines: n, senses: senses), config: config)
                    contents.append(try MemoryGenerator.parse(reply))
                    progress = (i + 1, parts.count)
                } catch is CancellationError {
                    break
                } catch {
                    errorText = error.localizedDescription
                    break
                }
            }
            // 已经成功的批次照样保存，失败的那批由用户决定是否再发
            if !contents.isEmpty {
                let done = Array(parts.prefix(contents.count).joined())
                let r = MemoryRecord(words: done.isEmpty ? all : done, mode: chosenMode, content: MemoryGenerator.merge(contents),
                                     sourceTitle: title, presetName: presetName, model: config.model)
                ctx.insert(r)
                try? ctx.save()
                result = r
            }
            progress = nil
            task = nil
        }
    }
}

/// 显示一次 AI 辅助记忆的结果。
struct MemoryResultView: View {
    let record: MemoryRecord

    @AppStorage(Prefs.articleShowZh) private var showZh = true
    @State private var lookup: WordRef?
    @State private var speech = SpeechService.shared

    var body: some View {
        ScrollView {
            if let c = record.content {
                VStack(alignment: .leading, spacing: 24) {
                    if !c.dialogues.isEmpty {
                        Text("逐词对话").font(.headline)
                        ForEach(Array(c.dialogues.enumerated()), id: \.offset) { _, d in
                            dialogue(d)
                        }
                    }
                    if !c.story.paragraphs.isEmpty {
                        Divider()
                        story(c.story)
                    }
                }
                .padding()
                .frame(maxWidth: 700, alignment: .leading)
                .frame(maxWidth: .infinity)
            } else {
                ContentUnavailableView("内容无法读取", systemImage: "doc.questionmark")
            }
        }
        .environment(\.openURL, OpenURLAction { url in
            guard let w = WordLink.word(from: url) else { return .systemAction }
            lookup = WordRef(word: w)
            return .handled
        })
        .navigationTitle(record.mode.title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if record.mode == .bilingual {
                ToolbarItem(placement: .primaryAction) {
                    Button {
                        showZh.toggle()
                    } label: {
                        Image(systemName: showZh ? "character.bubble.fill" : "character.bubble")
                    }
                    .accessibilityLabel(showZh ? "隐藏翻译" : "显示翻译")
                }
            }
        }
        .sheet(item: $lookup) { ref in
            NavigationStack { WordLookupPage(word: ref.word) }
                .presentationDetents([.medium, .large])
        }
        .onDisappear { speech.stop() }
    }

    private func dialogue(_ d: MemoryContent.Dialogue) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(WordLink.list([d.word])).font(.title3.weight(.semibold))
                if let m = DictionaryStore.shared.entry(d.word)?.shortMeaning, !m.isEmpty {
                    Text(m).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer()
                Button {
                    speech.speak(d.lines.map(\.text).joined(separator: "\n"))
                } label: {
                    Image(systemName: "speaker.wave.2")
                }
                .buttonStyle(.borderless)
                .accessibilityLabel("朗读这段对话")
            }
            ForEach(Array(d.lines.enumerated()), id: \.offset) { _, l in
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(l.speaker.isEmpty ? "·" : l.speaker)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .frame(width: 18, alignment: .leading)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(WordLink.attributed(l.text, targets: record.words))
                        if showZh && record.mode == .bilingual && !l.zh.isEmpty {
                            Text(l.zh).font(.subheadline).foregroundStyle(.secondary)
                        }
                    }
                }
            }
        }
        .padding()
        .background(.background.secondary, in: RoundedRectangle(cornerRadius: 12))
    }

    private func story(_ s: ArticleContent) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(s.title.isEmpty ? "短文" : s.title).font(.title3.weight(.semibold))
                    if showZh && !s.titleZh.isEmpty {
                        Text(s.titleZh).font(.subheadline).foregroundStyle(.secondary)
                    }
                }
                Spacer()
                Button {
                    if speech.isSpeaking { speech.stop() } else { speech.speak(s.plainText) }
                } label: {
                    Image(systemName: speech.isSpeaking ? "stop.circle" : "play.circle").imageScale(.large)
                }
                .buttonStyle(.borderless)
                .accessibilityLabel(speech.isSpeaking ? "停止朗读" : "朗读短文")
            }
            ForEach(Array(s.paragraphs.enumerated()), id: \.offset) { _, p in
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(Array(p.sentences.enumerated()), id: \.offset) { _, sentence in
                        VStack(alignment: .leading, spacing: 2) {
                            Text(WordLink.attributed(sentence.en, targets: record.words)).lineSpacing(3)
                            if showZh && record.mode == .bilingual && !sentence.zh.isEmpty {
                                Text(sentence.zh).font(.subheadline).foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            }
        }
    }
}

/// 生成过的全部 AI 辅助记忆。
struct MemoryHistoryView: View {
    @Environment(\.modelContext) private var ctx
    @Query(sort: \MemoryRecord.createdAt, order: .reverse) private var records: [MemoryRecord]

    var body: some View {
        List {
            if records.isEmpty {
                ContentUnavailableView("尚无记录", systemImage: "sparkles",
                                       description: Text("在阅读页选词、生词本多选或学习结束页生成后，结果保存在这里。"))
            }
            ForEach(records) { r in
                NavigationLink {
                    MemoryResultView(record: r)
                } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(r.words.prefix(6).joined(separator: ", ") + (r.words.count > 6 ? " 等 \(r.words.count) 个" : ""))
                            .lineLimit(1)
                        Text([r.mode.title, r.sourceTitle, r.createdAt.formatted(date: .abbreviated, time: .shortened)]
                            .filter { !$0.isEmpty }.joined(separator: " · "))
                            .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    }
                }
            }
            .onDelete { idx in
                for i in idx { ctx.delete(records[i]) }
                try? ctx.save()
            }
        }
        .navigationTitle("AI 辅助记忆")
    }
}
