import SwiftData
import SwiftUI

/// 错题本：按试卷分组。重做时做对的题标为已掌握，默认不显示。
struct WrongBookView: View {
    @Environment(\.modelContext) private var ctx
    @Query(sort: \WrongItem.number) private var items: [WrongItem]
    @Query(sort: \ExamPaper.createdAt, order: .reverse) private var papers: [ExamPaper]
    @State private var showMastered = false
    @State private var taking: ExamAttempt?
    @State private var takingPaper: ExamPaper?

    private var visible: [WrongItem] {
        items.filter { showMastered || !$0.mastered }.filter { showMastered || $0.wrongCount > 0 }
    }

    struct PaperGroup: Identifiable {
        let paper: ExamPaper
        let items: [WrongItem]
        var id: UUID { paper.id }
    }

    var body: some View {
        let groups = papers.compactMap { p -> PaperGroup? in
            let ws = visible.filter { $0.paperId == p.id }
            return ws.isEmpty ? nil : PaperGroup(paper: p, items: ws)
        }
        List {
            if groups.isEmpty {
                ContentUnavailableView("没有错题", systemImage: "checkmark.seal",
                                       description: Text("交卷后做错和未作答的题收入这里。重做做对后标为已掌握。"))
            }
            ForEach(groups) { g in
                let p = g.paper
                let ws = g.items
                Section {
                    ForEach(ws) { w in
                        NavigationLink {
                            QuestionExplainView(paper: p, number: w.number, correct: w.correctAnswer, chosen: w.lastAnswer)
                        } label: {
                            HStack {
                                ResultRow(number: w.number, chosen: w.lastAnswer, correct: w.correctAnswer)
                                if w.wrongCount > 1 {
                                    Text("错 \(w.wrongCount) 次").font(.caption).foregroundStyle(.secondary)
                                }
                                if w.explanation != nil {
                                    Image(systemName: "text.bubble").foregroundStyle(.secondary)
                                        .accessibilityLabel("已有解析")
                                }
                            }
                        }
                        .swipeActions {
                            Button(w.mastered ? "移回错题" : "标为已掌握") {
                                w.mastered.toggle()
                                try? ctx.save()
                            }
                            .tint(w.mastered ? .orange : .green)
                        }
                    }
                } header: {
                    HStack {
                        Text(p.title).lineLimit(1)
                        Spacer()
                        let open = ws.filter { !$0.mastered }.map(\.number)
                        if !open.isEmpty {
                            Button("重做 \(open.count) 题") { redo(p, open) }
                                .font(.caption)
                                .textCase(nil)
                        }
                    }
                }
            }
        }
        .navigationTitle("错题本")
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Toggle("显示已掌握", isOn: $showMastered)
                    .toggleStyle(.button)
            }
        }
        .fullScreenCover(item: $taking) { a in
            if let p = takingPaper {
                ExamTakingView(paper: p, attempt: a)
            }
        }
    }

    private func redo(_ p: ExamPaper, _ numbers: [Int]) {
        if let u = ExamService.unfinished(p.id, in: ctx) { ctx.delete(u) }
        let a = ExamAttempt(paperId: p.id, only: numbers)
        ctx.insert(a)
        try? ctx.save()
        takingPaper = p
        taking = a
    }
}
