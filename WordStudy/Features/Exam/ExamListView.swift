import SwiftData
import SwiftUI

/// 「刷题」页：试卷列表。
struct ExamListView: View {
    @Environment(\.modelContext) private var ctx
    @Query(sort: \ExamPaper.createdAt, order: .reverse) private var papers: [ExamPaper]
    @Query(filter: #Predicate<ExamAttempt> { $0.finishedAt != nil }, sort: \ExamAttempt.startedAt, order: .reverse)
    private var attempts: [ExamAttempt]
    @Query(filter: #Predicate<WrongItem> { !$0.mastered }) private var wrongs: [WrongItem]
    @State private var showImport = false
    @State private var deleting: ExamPaper?

    var body: some View {
        NavigationStack {
            List {
                if papers.isEmpty {
                    ContentUnavailableView {
                        Label("尚无试卷", systemImage: "checklist")
                    } description: {
                        Text("导入试卷与答案后，在答题卡上作答，交卷自动判分，错题收入错题本。")
                    } actions: {
                        Button("导入试卷") { showImport = true }
                            .buttonStyle(.borderedProminent)
                    }
                } else {
                    Section {
                        NavigationLink {
                            WrongBookView()
                        } label: {
                            LabeledContent("错题本", value: "\(wrongs.count) 题")
                        }
                    }
                    Section("试卷") {
                        ForEach(papers) { p in
                            NavigationLink {
                                ExamDetailView(paper: p)
                            } label: {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(p.title).lineLimit(2)
                                    Text(subtitle(p)).font(.caption).foregroundStyle(.secondary)
                                }
                            }
                            .swipeActions {
                                Button("删除", role: .destructive) { deleting = p }
                            }
                        }
                    }
                }
            }
            .navigationTitle("刷题")
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Button { showImport = true } label: { Image(systemName: "plus") }
                        .accessibilityLabel("导入试卷")
                }
            }
            .sheet(isPresented: $showImport) { ExamImportView() }
            .confirmationDialog("删除试卷", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
                                presenting: deleting) { p in
                Button("删除", role: .destructive) { ExamService.deletePaper(p, in: ctx) }
            } message: { _ in
                Text("试卷、作答记录与这份试卷的错题一并删除，不能恢复。")
            }
        }
    }

    private func subtitle(_ p: ExamPaper) -> String {
        var s = "\(p.questionCount) 题"
        if let last = attempts.first(where: { $0.paperId == p.id }), last.total > 0 {
            s += " · 上次 \(last.correct)/\(last.total)"
        }
        return s
    }
}

/// 一份试卷的详情：开始、继续、重做错题、核对答案、作答记录。
struct ExamDetailView: View {
    @Bindable var paper: ExamPaper
    @Environment(\.modelContext) private var ctx
    @Query private var attempts: [ExamAttempt]
    @State private var taking: ExamAttempt?
    @State private var editing: DraftPaper?
    @State private var showOriginal = false
    @State private var wrongCount = 0

    init(paper: ExamPaper) {
        self.paper = paper
        let pid = paper.id
        _attempts = Query(filter: #Predicate<ExamAttempt> { $0.paperId == pid },
                          sort: \ExamAttempt.startedAt, order: .reverse)
    }

    private var unfinished: ExamAttempt? { attempts.first { $0.finishedAt == nil } }
    private var finished: [ExamAttempt] { attempts.filter { $0.finishedAt != nil } }

    var body: some View {
        List {
            Section {
                LabeledContent("题目数", value: "\(paper.questionCount)")
                LabeledContent("已有答案", value: "\(paper.key.count) 题")
                if paper.audioId != nil {
                    LabeledContent("听力音频", value: "已关联")
                }
            } footer: {
                if paper.key.isEmpty {
                    Text("这份试卷没有答案，交卷后不判分。可以在「核对答案」中填写。")
                }
            }
            Section {
                if let u = unfinished {
                    Button("继续作答（已答 \(u.answers.count) 题）") { taking = u }
                    Button("重新开始") { start(only: []) }
                } else {
                    Button("开始作答") { start(only: []) }
                }
                if wrongCount > 0 {
                    Button("只做错题（\(wrongCount) 题）") {
                        start(only: ExamService.wrongNumbers(paper.id, in: ctx))
                    }
                }
                if !paper.paperFiles.isEmpty {
                    Button("查看原卷") { showOriginal = true }
                }
                Button("核对答案") {
                    editing = DraftPaper(title: paper.title, paperText: paper.paperText, answerText: paper.answerText,
                                         key: paper.key, count: paper.questionCount)
                }
            }
            if !finished.isEmpty {
                Section("作答记录") {
                    ForEach(finished) { a in
                        NavigationLink {
                            ExamResultView(paper: paper, attempt: a)
                        } label: {
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(a.finishedAt ?? a.startedAt, format: .dateTime.month().day().hour().minute())
                                    Text(a.only.isEmpty ? "整卷 · 用时 \(TimeText.format(a.elapsed))"
                                                        : "错题 \(a.only.count) 题 · 用时 \(TimeText.format(a.elapsed))")
                                        .font(.caption).foregroundStyle(.secondary)
                                }
                                Spacer()
                                if a.total > 0 {
                                    Text("\(a.correct)/\(a.total)").font(.body.monospacedDigit())
                                }
                            }
                        }
                    }
                    .onDelete { idx in
                        for i in idx { ctx.delete(finished[i]) }
                        try? ctx.save()
                    }
                }
            }
        }
        .navigationTitle(paper.title)
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { wrongCount = ExamService.wrongNumbers(paper.id, in: ctx).count }
        .fullScreenCover(item: $taking, onDismiss: {
            wrongCount = ExamService.wrongNumbers(paper.id, in: ctx).count
        }) { a in
            ExamTakingView(paper: paper, attempt: a)
        }
        .sheet(isPresented: $showOriginal) {
            NavigationStack {
                PaperFilesView(paper: paper)
                    .navigationTitle("原卷")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) { Button("完成") { showOriginal = false } }
                    }
            }
        }
        .sheet(item: $editing) { d in
            NavigationStack {
                AnswerKeyEditor(draft: d, saveTitle: "保存") { final in
                    paper.title = final.title
                    paper.key = final.key.filter { !$0.value.isEmpty }
                    paper.questionCount = final.count
                    try? ctx.save()
                    editing = nil
                }
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("取消") { editing = nil } }
                }
            }
        }
    }

    private func start(only: [Int]) {
        // 一份试卷只留一份未交卷的作答
        if let u = unfinished { ctx.delete(u) }
        let a = ExamAttempt(paperId: paper.id, only: only)
        ctx.insert(a)
        try? ctx.save()
        taking = a
    }
}

/// 原卷：PDF 或几张图片。
struct PaperFilesView: View {
    let paper: ExamPaper

    var body: some View {
        let urls = paper.paperFiles.map { FileStore.url($0) }
        if paper.paperIsPDF, let u = urls.first {
            PDFKitView(url: u)
        } else {
            ImagePagesView(urls: urls)
        }
    }
}
