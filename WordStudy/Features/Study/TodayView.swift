import Charts
import SwiftData
import SwiftUI

struct TodayView: View {
    @Environment(\.modelContext) private var ctx
    @Query(sort: [SortDescriptor(\StudyPlan.sortIndex), SortDescriptor(\StudyPlan.addedAt)])
    private var plans: [StudyPlan]

    @State private var summary = TodaySummary()
    @State private var forecast: [DayCount] = []
    @State private var progress: [String: Int] = [:]
    @State private var session: StudySession?
    @State private var articleItems: ArticleItems?
    @AppStorage(Prefs.studyMode) private var mode = 0

    private var total: Int { summary.due + summary.newRemaining + summary.notebookNew }

    var body: some View {
        NavigationStack {
            List {
                todaySection
                plansSection
                statsSection
            }
            .navigationTitle("今日")
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    NavigationLink {
                        BooksView()
                    } label: {
                        Label("词书与查词", systemImage: "books.vertical")
                    }
                }
            }
            .onAppear(perform: refresh)
            .fullScreenCover(item: $session, onDismiss: refresh) { s in
                StudySessionView(session: s)
            }
            .fullScreenCover(item: $articleItems, onDismiss: refresh) { a in
                ArticleStudyView(items: a.items)
            }
        }
    }

    private var todaySection: some View {
        Section {
            HStack {
                countView(summary.due, "待复习")
                Divider()
                countView(summary.newRemaining, "新词")
                if summary.notebookNew > 0 {
                    Divider()
                    countView(summary.notebookNew, "生词本")
                }
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 8)

            Picker("学习方式", selection: $mode) {
                Text("常规").tag(0)
                Text("文章").tag(1)
            }
            .pickerStyle(.segmented)

            Button {
                start()
            } label: {
                Text(total > 0 ? "开始学习" : "今日任务已完成")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .disabled(total == 0)
            .listRowInsets(EdgeInsets(top: 8, leading: 16, bottom: 8, trailing: 16))
        } footer: {
            if plans.isEmpty {
                Text("尚未选择词书。点右上角的词书图标，添加一本后，每天按计划安排新词。")
            } else if mode == 1 {
                Text("文章模式：先由 AI 把今日的单词写成一篇中英对照的文章，读完再背单词。生成文章需要调用 AI 接口。")
            }
        }
    }

    private func countView(_ n: Int, _ label: String) -> some View {
        VStack(spacing: 4) {
            Text("\(n)").font(.title.weight(.semibold).monospacedDigit())
            Text(label).font(.footnote).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
    }

    @ViewBuilder
    private var plansSection: some View {
        if !plans.isEmpty {
            Section("正在学") {
                ForEach(plans) { p in
                    NavigationLink {
                        PlanSettingsView(plan: p)
                    } label: {
                        PlanRow(plan: p, learned: progress[p.bookId] ?? 0)
                    }
                }
            }
        }
    }

    private var statsSection: some View {
        Section("统计") {
            LabeledContent("今日复习", value: "\(summary.reviewedToday) 次")
            LabeledContent("今日新学", value: "\(summary.newLearnedToday) 个")
            LabeledContent("连续学习", value: "\(summary.streak) 天")
            if !forecast.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    Text("未来 7 天到期").font(.subheadline).foregroundStyle(.secondary)
                    Chart(forecast) { item in
                        BarMark(
                            x: .value("日期", item.day, unit: .day),
                            y: .value("单词数", item.count)
                        )
                        .annotation(position: .top) {
                            if item.count > 0 {
                                Text("\(item.count)").font(.caption2).foregroundStyle(.secondary)
                            }
                        }
                    }
                    .chartXAxis {
                        AxisMarks(values: .stride(by: .day)) { _ in
                            AxisValueLabel(format: .dateTime.weekday(.narrow))
                        }
                    }
                    .frame(height: 140)
                }
                .padding(.vertical, 4)
            }
        }
    }

    private func refresh() {
        summary = StudyService.summary(in: ctx)
        forecast = StudyService.forecast(days: 7, in: ctx)
        let known = StudyService.introducedKeys(in: ctx)
        var p: [String: Int] = [:]
        for plan in plans {
            p[plan.bookId] = DictionaryStore.shared.allWords(inBook: plan.bookId)
                .reduce(0) { $0 + (known.contains($1.lowercased()) ? 1 : 0) }
        }
        progress = p
    }

    private func start() {
        let items = StudyService.buildSession(in: ctx)
        guard !items.isEmpty else { return }
        if mode == 1 {
            articleItems = ArticleItems(items: items)
        } else {
            session = StudySession(items: items, context: ctx)
        }
    }
}

struct ArticleItems: Identifiable {
    let id = UUID()
    let items: [SessionItem]
}

extension StudySession: Identifiable {
    nonisolated var id: ObjectIdentifier { ObjectIdentifier(self) }
}

struct PlanRow: View {
    let plan: StudyPlan
    let learned: Int

    var body: some View {
        let total = DictionaryStore.shared.book(id: plan.bookId)?.count ?? 0
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(plan.name).font(.headline)
                if plan.isPaused {
                    Text("已暂停").font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Text("每日 \(plan.dailyNew) 个").font(.footnote).foregroundStyle(.secondary)
            }
            ProgressView(value: Double(learned), total: Double(max(total, 1)))
            Text("已学 \(learned) / \(total)").font(.caption).foregroundStyle(.secondary)
        }
        .padding(.vertical, 2)
    }
}
