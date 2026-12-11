import SwiftData
import SwiftUI

/// 生成过的全部文章。
struct ArticleHistoryView: View {
    @Environment(\.modelContext) private var ctx
    @Query(sort: \ArticleRecord.createdAt, order: .reverse) private var records: [ArticleRecord]

    var body: some View {
        List {
            if records.isEmpty {
                ContentUnavailableView("尚无文章", systemImage: "doc.richtext",
                                       description: Text("在「今日」选择文章模式并生成后，文章保存在这里。"))
            }
            ForEach(records) { r in
                NavigationLink {
                    ArticleReaderView(record: r)
                } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(r.title.isEmpty ? "未命名" : r.title)
                        Text("\(r.dayKey) · \(r.words.count) 个单词")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            .onDelete { idx in
                for i in idx { ctx.delete(records[i]) }
                try? ctx.save()
            }
        }
        .navigationTitle("文章")
    }
}
