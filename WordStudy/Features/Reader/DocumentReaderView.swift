import PDFKit
import SwiftData
import SwiftUI

/// 阅读一篇导入的文章。点词查义；选词模式下点词是选中，选好的词可以加入生词本或交给 AI 辅助记忆。
struct DocumentReaderView: View {
    let doc: ReadingDocument

    @Environment(\.modelContext) private var ctx
    @Query(filter: #Predicate<WordCard> { $0.inNotebook }) private var notebook: [WordCard]

    @State private var showOriginal = false
    @State private var selecting = false
    @State private var selected: [String] = []
    @State private var lookup: WordRef?
    @State private var memoryWords: WordList?
    @State private var markNotebook = true
    @State private var speech = SpeechService.shared
    @State private var toast: String?

    private var paragraphs: [String] { doc.paragraphs }
    private var notebookKeys: Set<String> { markNotebook ? Set(notebook.map(\.key)) : [] }

    var body: some View {
        Group {
            if showOriginal, let name = doc.fileName {
                OriginalFileView(url: FileStore.url(name), isPDF: doc.kind == .pdf)
            } else {
                textView
            }
        }
        .navigationTitle(doc.title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { toolbar }
        .safeAreaInset(edge: .bottom) {
            if selecting { selectionBar }
        }
        .sheet(item: $lookup) { ref in
            NavigationStack { WordLookupPage(word: ref.word) }
                .presentationDetents([.medium, .large])
        }
        .sheet(item: $memoryWords) { list in
            NavigationStack { MemoryView(words: list.words, sourceTitle: doc.title) }
        }
        .onAppear { doc.openedAt = .now }
        .onDisappear { speech.stop() }
    }

    private var textView: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 16) {
                ForEach(Array(paragraphs.enumerated()), id: \.offset) { _, p in
                    Text(WordLink.paragraph(p, marked: notebookKeys, selected: Set(selected)))
                        .font(.body)
                        .lineSpacing(4)
                        .tint(.primary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contextMenu {
                            Button {
                                speech.speak(p)
                            } label: {
                                Label("朗读这一段", systemImage: "speaker.wave.2")
                            }
                            Button {
                                UIPasteboard.general.string = p
                            } label: {
                                Label("复制这一段", systemImage: "doc.on.doc")
                            }
                        }
                }
            }
            .padding()
            .frame(maxWidth: 700)
            .frame(maxWidth: .infinity)
        }
        .environment(\.openURL, OpenURLAction { url in
            guard let w = WordLink.word(from: url) else { return .systemAction }
            tap(w)
            return .handled
        })
        .overlay(alignment: .top) {
            if let toast {
                Text(toast)
                    .font(.footnote)
                    .padding(.horizontal, 12).padding(.vertical, 6)
                    .background(.regularMaterial, in: Capsule())
                    .padding(.top, 8)
                    .transition(.opacity)
            }
        }
    }

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        ToolbarItemGroup(placement: .primaryAction) {
            Button {
                selecting.toggle()
                if !selecting { selected = [] }
            } label: {
                Image(systemName: selecting ? "checkmark.circle.fill" : "checkmark.circle")
            }
            .accessibilityLabel(selecting ? "结束选词" : "选词")

            Menu {
                if doc.fileName != nil {
                    Toggle(isOn: $showOriginal) {
                        Label("显示原文件", systemImage: "doc.richtext")
                    }
                }
                Toggle(isOn: $markNotebook) {
                    Label("标出生词本中的词", systemImage: "underline")
                }
                Button {
                    if speech.isSpeaking { speech.stop() } else { speech.speak(paragraphs.joined(separator: "\n")) }
                } label: {
                    Label(speech.isSpeaking ? "停止朗读" : "朗读全文", systemImage: "speaker.wave.2")
                }
            } label: {
                Image(systemName: "ellipsis.circle")
            }
        }
    }

    private var selectionBar: some View {
        VStack(spacing: 8) {
            Text(selected.isEmpty ? "点击单词选中，再次点击取消" : "已选 \(selected.count) 个：\(selected.joined(separator: ", "))")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .lineLimit(2)
                .frame(maxWidth: .infinity, alignment: .leading)
            HStack {
                Button("清空") { selected = [] }
                    .disabled(selected.isEmpty)
                Spacer()
                Button("加入生词本") { addToNotebook() }
                    .disabled(selected.isEmpty)
                Button("AI 辅助记忆") { memoryWords = WordList(words: selected) }
                    .buttonStyle(.borderedProminent)
                    .disabled(selected.isEmpty)
            }
        }
        .padding()
        .background(.bar)
    }

    private func tap(_ token: String) {
        if selecting {
            let base = WordLink.baseForm(token)
            let display = DictionaryStore.shared.entry(base)?.word ?? base
            if let i = selected.firstIndex(where: { $0.lowercased() == base }) {
                selected.remove(at: i)
            } else {
                selected.append(display)
            }
        } else {
            lookup = WordRef(word: token)
        }
    }

    private func addToNotebook() {
        for w in selected { StudyService.setNotebook(w, true, in: ctx) }
        show("已加入生词本：\(selected.count) 个")
        selected = []
    }

    private func show(_ s: String) {
        withAnimation { toast = s }
        Task {
            try? await Task.sleep(for: .seconds(2))
            withAnimation { toast = nil }
        }
    }
}

struct WordList: Identifiable {
    let id = UUID()
    let words: [String]
}

/// 原文件：PDF 用 PDFView，图片直接显示。
struct OriginalFileView: View {
    let url: URL
    let isPDF: Bool

    var body: some View {
        if isPDF {
            PDFKitView(url: url)
        } else if let img = UIImage(contentsOfFile: url.path) {
            ScrollView([.horizontal, .vertical]) {
                Image(uiImage: img).resizable().scaledToFit().frame(maxWidth: 1000)
            }
        } else {
            ContentUnavailableView("原文件不存在", systemImage: "doc.questionmark")
        }
    }
}

struct PDFKitView: UIViewRepresentable {
    let url: URL

    func makeUIView(context: Context) -> PDFView {
        let v = PDFView()
        v.autoScales = true
        v.displayMode = .singlePageContinuous
        v.document = PDFDocument(url: url)
        return v
    }

    func updateUIView(_ v: PDFView, context: Context) {}
}
