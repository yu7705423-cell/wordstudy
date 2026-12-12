import SwiftData
import SwiftUI

/// 一篇文章的词频：每个词出现几次、中文释义、考试标签。可以多选加入生词本或交给 AI 辅助记忆，也可以导出表格。
struct WordFrequencyView: View {
    let title: String
    let paragraphs: [String]

    struct Row: Identifiable, Hashable, Sendable {
        let item: WordFrequency.Item
        let meaning: String
        let tags: [String]
        var inDict: Bool { !meaning.isEmpty }
        var id: String { item.id }
    }

    @Environment(\.modelContext) private var ctx
    @Query(filter: #Predicate<WordCard> { $0.inNotebook }) private var notebook: [WordCard]

    @AppStorage("freq.merge") private var merge = true
    @AppStorage("freq.hideFunction") private var hideFunction = true
    @AppStorage("freq.showUnknown") private var showUnknown = false
    @AppStorage("freq.hideNotebook") private var hideNotebook = false
    @AppStorage("freq.order") private var orderRaw = WordFrequency.Order.count.rawValue
    @AppStorage("freq.minCount") private var minCount = 1
    @State private var examTag = ""

    @State private var rows: [Row] = []
    @State private var totalTokens = 0
    @State private var loading = true
    @State private var query = ""
    @State private var selecting = false
    @State private var selected = Set<String>()
    @State private var lookup: WordRef?
    @State private var memoryWords: WordList?
    @State private var toast: String?
    @State private var exportURL: URL?

    private static let tagOrder = ["zk", "gk", "cet4", "cet6", "ky", "ielts", "toefl", "gre"]

    private var order: WordFrequency.Order { WordFrequency.Order(rawValue: orderRaw) ?? .count }
    private var notebookKeys: Set<String> { Set(notebook.map(\.key)) }

    private var visible: [Row] {
        let nb = hideNotebook ? notebookKeys : []
        let q = query.trimmingCharacters(in: .whitespaces).lowercased()
        let filtered = rows.filter { r in
            if r.item.count < minCount { return false }
            if hideFunction && WordFrequency.functionWords.contains(r.item.word) { return false }
            if !showUnknown && !r.inDict { return false }
            if !examTag.isEmpty && !r.tags.contains(examTag) { return false }
            if nb.contains(r.item.word) { return false }
            if !q.isEmpty && !r.item.word.hasPrefix(q) && !r.meaning.contains(q) { return false }
            return true
        }
        let byWord = Dictionary(filtered.map { ($0.item.word, $0) }, uniquingKeysWith: { a, _ in a })
        return WordFrequency.sorted(filtered.map(\.item), by: order).compactMap { byWord[$0.word] }
    }

    var body: some View {
        let shown = visible
        List {
            Section {
                HStack {
                    stat(totalTokens, "总词数")
                    Divider()
                    stat(rows.count, merge ? "不同的词（按原形）" : "不同的写法")
                    Divider()
                    stat(shown.count, "当前显示")
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 4)
            } footer: {
                Text(filterSummary)
            }
            if loading {
                HStack { ProgressView(); Text("正在统计").foregroundStyle(.secondary) }
            } else if shown.isEmpty {
                Text("没有符合条件的词。").foregroundStyle(.secondary)
            }
            Section {
                ForEach(shown) { r in
                    row(r)
                }
            }
        }
        .navigationTitle("词频")
        .navigationBarTitleDisplayMode(.inline)
        .searchable(text: $query, prompt: "筛选单词或释义")
        .textInputAutocapitalization(.never)
        .autocorrectionDisabled()
        .toolbar { toolbar(shown) }
        .safeAreaInset(edge: .bottom) {
            if selecting { selectionBar }
        }
        .overlay(alignment: .top) {
            if let toast {
                Text(toast)
                    .font(.footnote)
                    .padding(.horizontal, 12).padding(.vertical, 6)
                    .background(.regularMaterial, in: Capsule())
                    .padding(.top, 8)
            }
        }
        .sheet(item: $lookup) { ref in
            NavigationStack { WordLookupPage(word: ref.word) }
                .presentationDetents([.medium, .large])
        }
        .sheet(item: $memoryWords) { list in
            NavigationStack { MemoryView(words: list.words, sourceTitle: title) }
        }
        .sheet(item: Binding(get: { exportURL.map { ExportFile(url: $0) } }, set: { if $0 == nil { exportURL = nil } })) { f in
            ShareSheet(url: f.url)
        }
        .task(id: merge) { await compute() }
    }

    private func stat(_ n: Int, _ label: String) -> some View {
        VStack(spacing: 2) {
            Text("\(n)").font(.title3.weight(.semibold).monospacedDigit())
            Text(label).font(.caption2).foregroundStyle(.secondary).multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
    }

    private var filterSummary: String {
        var parts: [String] = [order.title]
        if merge { parts.append("变形合并到原形") }
        if hideFunction { parts.append("不含常见虚词") }
        if !showUnknown { parts.append("不含词典未收录的词（人名、地名等）") }
        if hideNotebook { parts.append("不含生词本中的词") }
        if minCount > 1 { parts.append("至少出现 \(minCount) 次") }
        if !examTag.isEmpty { parts.append("只看\(ExamTag.names[examTag] ?? examTag)词汇") }
        return parts.joined(separator: "，") + "。筛选条件在右上角菜单中修改。"
    }

    @ViewBuilder
    private func row(_ r: Row) -> some View {
        let isSel = selected.contains(r.item.word)
        Button {
            if selecting {
                if isSel { selected.remove(r.item.word) } else { selected.insert(r.item.word) }
            } else {
                lookup = WordRef(word: r.item.word)
            }
        } label: {
            HStack(alignment: .top, spacing: 10) {
                if selecting {
                    Image(systemName: isSel ? "checkmark.circle.fill" : "circle")
                        .foregroundStyle(isSel ? Color.accentColor : .secondary)
                        .padding(.top, 2)
                }
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text(r.item.word).font(.body.weight(.medium))
                        if notebookKeys.contains(r.item.word) {
                            Image(systemName: "bookmark.fill").font(.caption2).foregroundStyle(.tint)
                                .accessibilityLabel("在生词本中")
                        }
                        ForEach(r.tags.prefix(3), id: \.self) { t in
                            TagLabel(text: ExamTag.names[t] ?? t)
                        }
                    }
                    Text(r.meaning.isEmpty ? "词典未收录" : r.meaning)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                    if !r.item.formsText.isEmpty {
                        Text(r.item.formsText).font(.caption).foregroundStyle(.tertiary).lineLimit(1)
                    }
                }
                Spacer(minLength: 8)
                Text("\(r.item.count)")
                    .font(.body.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .accessibilityLabel("出现 \(r.item.count) 次")
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    @ToolbarContentBuilder
    private func toolbar(_ shown: [Row]) -> some ToolbarContent {
        ToolbarItemGroup(placement: .primaryAction) {
            Button {
                selecting.toggle()
                if !selecting { selected = [] }
            } label: {
                Image(systemName: selecting ? "checkmark.circle.fill" : "checkmark.circle")
            }
            .accessibilityLabel(selecting ? "结束选择" : "选择")

            Menu {
                Picker("排序", selection: $orderRaw) {
                    ForEach(WordFrequency.Order.allCases) { Text($0.title).tag($0.rawValue) }
                }
                Picker("考试词汇", selection: $examTag) {
                    Text("全部").tag("")
                    ForEach(Self.tagOrder, id: \.self) { Text(ExamTag.names[$0] ?? $0).tag($0) }
                }
                Picker("最少出现次数", selection: $minCount) {
                    ForEach([1, 2, 3, 5, 10], id: \.self) { Text("至少 \($0) 次").tag($0) }
                }
                Section {
                    Toggle("变形合并到原形", isOn: $merge)
                    Toggle("隐藏常见虚词", isOn: $hideFunction)
                    Toggle("显示词典未收录的词", isOn: $showUnknown)
                    Toggle("隐藏生词本中的词", isOn: $hideNotebook)
                }
                Section {
                    Button {
                        exportURL = writeCSV(shown)
                    } label: {
                        Label("导出当前列表（CSV 表格）", systemImage: "square.and.arrow.up")
                    }
                    .disabled(shown.isEmpty)
                }
            } label: {
                Image(systemName: "line.3.horizontal.decrease.circle")
            }
            .accessibilityLabel("筛选与导出")
        }
    }

    private var selectionBar: some View {
        VStack(spacing: 8) {
            HStack {
                Text(selected.isEmpty ? "点按单词选中" : "已选 \(selected.count) 个")
                    .font(.footnote).foregroundStyle(.secondary)
                Spacer()
                Button(selected.count == visible.count && !selected.isEmpty ? "全不选" : "全选当前列表") {
                    let all = Set(visible.map(\.item.word))
                    selected = selected == all ? [] : all
                }
                .font(.footnote)
            }
            HStack {
                Button("加入生词本") { addToNotebook() }
                    .buttonStyle(.bordered)
                    .disabled(selected.isEmpty)
                Button("AI 辅助记忆") { memoryWords = WordList(words: orderedSelection()) }
                    .buttonStyle(.borderedProminent)
                    .disabled(selected.isEmpty)
            }
            .frame(maxWidth: .infinity)
        }
        .padding()
        .background(.bar)
    }

    /// 选中的词按当前列表的顺序排。
    private func orderedSelection() -> [String] {
        visible.map(\.item.word).filter { selected.contains($0) }
    }

    private func addToNotebook() {
        let words = orderedSelection()
        for w in words { StudyService.setNotebook(w, true, in: ctx) }
        try? ctx.save()
        selected = []
        show("已加入生词本：\(words.count) 个")
    }

    private func show(_ text: String) {
        withAnimation { toast = text }
        Task {
            try? await Task.sleep(for: .seconds(2))
            withAnimation { if toast == text { toast = nil } }
        }
    }

    private func compute() async {
        loading = true
        let ps = paragraphs, m = merge
        let result = await Task.detached(priority: .userInitiated) { () -> ([Row], Int) in
            let store = DictionaryStore.shared
            let r = WordFrequency.count(ps, merge: m) { store.lemmaOf($0) }
            let rows = r.items.map { item -> Row in
                // 不合并时，变形本身查不到就查原形的释义
                let e = store.entry(item.word) ?? store.lemmaOf(item.word).flatMap { store.entry($0) }
                return Row(item: item, meaning: e?.shortMeaning ?? "", tags: e?.examTags ?? [])
            }
            return (rows, r.totalTokens)
        }.value
        rows = result.0
        totalTokens = result.1
        selected = []
        loading = false
    }

    private func writeCSV(_ shown: [Row]) -> URL? {
        let csv = WordFrequency.csv(shown.map { (item: $0.item, meaning: $0.meaning,
                                                 tags: $0.tags.compactMap { ExamTag.names[$0] }.joined(separator: " ")) })
        let safe = title.replacingOccurrences(of: "/", with: "-").prefix(40)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("词频-\(safe).csv")
        do {
            try csv.write(to: url, atomically: true, encoding: .utf8)
            return url
        } catch {
            show("导出失败：\(error.localizedDescription)")
            return nil
        }
    }
}

struct ExportFile: Identifiable {
    let url: URL
    var id: URL { url }
}

/// 系统分享面板（存到「文件」、发微信、用 Numbers / Excel 打开）。
struct ShareSheet: UIViewControllerRepresentable {
    let url: URL
    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: [url], applicationActivities: nil)
    }
    func updateUIViewController(_ vc: UIActivityViewController, context: Context) {}
}
