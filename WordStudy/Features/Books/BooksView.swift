import SwiftData
import SwiftUI

struct BooksView: View {
    @Query private var plans: [StudyPlan]
    private let books = DictionaryStore.shared.books()
    @State private var query = ""
    @State private var hits: [SearchHit] = []

    struct BookGroup: Identifiable {
        let name: String
        let books: [BookInfo]
        var id: String { name }
    }

    private var groups: [BookGroup] {
        var order: [String] = []
        var map: [String: [BookInfo]] = [:]
        for b in books {
            if map[b.group] == nil { order.append(b.group) }
            map[b.group, default: []].append(b)
        }
        return order.map { BookGroup(name: $0, books: map[$0]!) }
    }

    var body: some View {
        List {
                if !query.isEmpty {
                    if hits.isEmpty {
                        ContentUnavailableView.search(text: query)
                    }
                    ForEach(hits) { r in
                        NavigationLink(value: r.word) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(r.word)
                                Text(r.meaning).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                            }
                        }
                    }
                } else {
                    bookList
                }
            }
            .navigationTitle("词书")
            .navigationDestination(for: String.self) { WordLookupPage(word: $0) }
            .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "查词：单词或变形")
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
            .onChange(of: query) { _, q in hits = LookupView.search(q) }
    }

    @ViewBuilder
    private var bookList: some View {
        if !DictionaryStore.shared.isAvailable {
            ContentUnavailableView("词典未打包", systemImage: "exclamationmark.triangle",
                                   description: Text("App 中缺少词典文件，请重新安装。"))
        }
        ForEach(groups) { group in
            Section(group.name) {
                ForEach(group.books) { b in
                    NavigationLink {
                        BookDetailView(book: b)
                    } label: {
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(b.name)
                                Text("\(b.count) 词").font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            if plans.contains(where: { $0.bookId == b.id }) {
                                Text("学习中").font(.caption).foregroundStyle(.tint)
                            }
                        }
                    }
                }
            }
        }
    }
}

struct BookDetailView: View {
    let book: BookInfo
    @Environment(\.modelContext) private var ctx
    @Query private var plans: [StudyPlan]
    @Query private var allPlans: [StudyPlan]
    @State private var words: [String] = []
    @State private var known: Set<String> = []

    init(book: BookInfo) {
        self.book = book
        let id = book.id
        _plans = Query(filter: #Predicate<StudyPlan> { $0.bookId == id })
    }

    private var plan: StudyPlan? { plans.first }

    var body: some View {
        List {
            Section {
                LabeledContent("单词数", value: "\(book.count)")
                LabeledContent("已学", value: "\(learned)")
                if let plan {
                    NavigationLink("学习计划") { PlanSettingsView(plan: plan) }
                } else {
                    Button("加入学习") { add() }
                }
            }
            Section("单词") {
                ForEach(words, id: \.self) { w in
                    NavigationLink {
                        WordLookupPage(word: w)
                    } label: {
                        BookWordRow(word: w, learned: known.contains(w.lowercased()))
                    }
                }
            }
        }
        .navigationTitle(book.name)
        .task {
            words = DictionaryStore.shared.allWords(inBook: book.id)
            known = StudyService.introducedKeys(in: ctx)
        }
    }

    private var learned: Int {
        words.reduce(0) { $0 + (known.contains($1.lowercased()) ? 1 : 0) }
    }

    private func add() {
        let p = StudyPlan(bookId: book.id, name: book.name, sortIndex: allPlans.count)
        ctx.insert(p)
        try? ctx.save()
    }
}

struct BookWordRow: View {
    let word: String
    let learned: Bool

    var body: some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(word)
                Text(DictionaryStore.shared.shortMeaning(word))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer()
            if learned {
                Image(systemName: "checkmark").foregroundStyle(.secondary).imageScale(.small)
            }
        }
    }
}

struct PlanSettingsView: View {
    @Bindable var plan: StudyPlan
    @Environment(\.modelContext) private var ctx
    @Environment(\.dismiss) private var dismiss
    @AppStorage(Prefs.spellingDefault) private var spellingGlobal = false
    @State private var confirmRemove = false

    var body: some View {
        Form {
            Section {
                Stepper(value: $plan.dailyNew, in: 0...1000, step: 5) {
                    LabeledContent("每日新词", value: "\(plan.dailyNew) 个")
                }
                Picker("新词顺序", selection: $plan.orderRaw) {
                    Text("词书顺序").tag(0)
                    Text("随机").tag(1)
                }
            }
            Section {
                Picker("拼写", selection: $plan.spellingRaw) {
                    ForEach(SpellingSetting.allCases) { s in
                        Text(s == .followGlobal ? "跟随全局（\(spellingGlobal ? "开启" : "关闭")）" : s.title).tag(s.rawValue)
                    }
                }
            } footer: {
                Text("开启后，本词书的单词先根据释义与发音拼写，拼错记为「忘记」。")
            }
            Section {
                Toggle("暂停", isOn: $plan.isPaused)
            } footer: {
                Text("暂停后不再安排新词，已学单词照常复习。")
            }
            Section {
                Button("移出学习", role: .destructive) { confirmRemove = true }
            } footer: {
                Text("移出后不再安排新词。已学单词的记忆记录保留，照常复习。")
            }
        }
        .navigationTitle(plan.name)
        .onDisappear { try? ctx.save() }
        .confirmationDialog("移出「\(plan.name)」？", isPresented: $confirmRemove, titleVisibility: .visible) {
            Button("移出学习", role: .destructive) {
                ctx.delete(plan)
                try? ctx.save()
                dismiss()
            }
        }
    }
}
