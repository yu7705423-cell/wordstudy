import SwiftData
import SwiftUI

struct LookupView: View {
    @State private var text = ""
    @State private var results: [SearchHit] = []

    var body: some View {
        NavigationStack {
            List {
                ForEach(results) { r in
                    NavigationLink(value: r.word) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(r.word)
                            Text(r.meaning).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                        }
                    }
                }
            }
            .overlay {
                if text.isEmpty {
                    ContentUnavailableView("查词", systemImage: "magnifyingglass",
                                           description: Text("输入单词或单词的变形，例如 studied。"))
                } else if results.isEmpty {
                    ContentUnavailableView.search(text: text)
                }
            }
            .navigationTitle("查词")
            .navigationDestination(for: String.self) { WordLookupPage(word: $0) }
            .searchable(text: $text, placement: .navigationBarDrawer(displayMode: .always), prompt: "单词")
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
            .onChange(of: text) { _, new in
                results = Self.search(new)
            }
        }
    }

    static func search(_ q: String) -> [SearchHit] {
        let store = DictionaryStore.shared
        var out = store.search(prefix: q)
        // 输入的是变形（went）时，把原形放在最前面
        if let lemma = store.lemmaOf(DictionaryStore.normalize(q)),
           !out.contains(where: { $0.word.lowercased() == lemma.lowercased() }) {
            out.insert(SearchHit(word: lemma, meaning: store.shortMeaning(lemma)), at: 0)
        }
        return out
    }
}

struct NotebookView: View {
    @Environment(\.modelContext) private var ctx
    @Query(filter: #Predicate<WordCard> { $0.inNotebook },
           sort: [SortDescriptor(\WordCard.notebookAddedAt, order: .reverse)])
    private var cards: [WordCard]
    @State private var adding = false
    @State private var newWord = ""
    @State private var selection = Set<String>()
    @State private var editMode: EditMode = .inactive
    @State private var memoryWords: WordList?

    var body: some View {
        List(selection: $selection) {
            if cards.isEmpty {
                ContentUnavailableView {
                    Label("生词本为空", systemImage: "bookmark")
                } description: {
                    Text("查词或学习时加入的单词显示在这里，并按记忆曲线安排复习。")
                } actions: {
                    Button("添加单词") { adding = true }
                }
            }
            ForEach(cards, id: \.key) { c in
                NavigationLink {
                    WordLookupPage(word: c.word)
                } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(c.word)
                        Text(DictionaryStore.shared.shortMeaning(c.word))
                            .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    }
                }
            }
            .onDelete { idx in
                for i in idx { StudyService.setNotebook(cards[i].word, false, in: ctx) }
            }
        }
        .navigationTitle("生词本")
        .environment(\.editMode, $editMode)
        .sheet(item: $memoryWords) { list in
            NavigationStack { MemoryView(words: list.words, sourceTitle: "生词本") }
        }
        .toolbar {
            if !cards.isEmpty {
                ToolbarItem(placement: .topBarLeading) {
                    Button(editMode.isEditing ? "完成" : "选择") {
                        withAnimation { editMode = editMode.isEditing ? .inactive : .active }
                        if !editMode.isEditing { selection = [] }
                    }
                }
            }
            if editMode.isEditing {
                ToolbarItemGroup(placement: .bottomBar) {
                    Button(selection.count == cards.count ? "取消全选" : "全选") {
                        selection = selection.count == cards.count ? [] : Set(cards.map(\.key))
                    }
                    Spacer()
                    Button("AI 辅助记忆（\(selection.count)）") {
                        memoryWords = WordList(words: cards.filter { selection.contains($0.key) }.map(\.word))
                    }
                    .disabled(selection.isEmpty)
                }
            }
            ToolbarItem(placement: .primaryAction) {
                Button {
                    adding = true
                } label: {
                    Image(systemName: "plus")
                }
                .accessibilityLabel("添加单词")
            }
        }
        .alert("添加单词", isPresented: $adding) {
            TextField("单词", text: $newWord)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
            Button("取消", role: .cancel) { newWord = "" }
            Button("添加") {
                let w = DictionaryStore.normalize(newWord)
                if !w.isEmpty {
                    let word = DictionaryStore.shared.entry(w)?.word ?? w
                    StudyService.setNotebook(word, true, in: ctx)
                }
                newWord = ""
            }
        }
    }
}
