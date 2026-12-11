import SwiftData
import SwiftUI

/// 作答：上面是试卷，下面是答题卡。中途退出会保存作答与用时。
struct ExamTakingView: View {
    let paper: ExamPaper
    @Bindable var attempt: ExamAttempt
    @Environment(\.modelContext) private var ctx
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase

    enum PaperMode: Int { case original, text }
    @State private var paperMode: PaperMode = .original
    @State private var sheetExpanded = false
    @State private var answers: [Int: String] = [:]
    @State private var sessionStart = Date.now
    @State private var confirmSubmit = false
    @State private var confirmLeave = false
    @State private var result: ExamAttempt?
    @State private var lookup: WordRef?
    @State private var audio: AudioItem?

    private var key: [Int: String] { paper.key }
    private var numbers: [Int] { ExamService.numbers(of: paper, attempt: attempt) }
    private var unanswered: Int { numbers.filter { (answers[$0] ?? "").isEmpty }.count }

    var body: some View {
        NavigationStack {
            GeometryReader { geo in
                VStack(spacing: 0) {
                    if !sheetExpanded {
                        paperArea
                            .frame(height: geo.size.height * 0.52)
                        Divider()
                    }
                    if let audio {
                        ExamAudioBar(item: audio)
                        Divider()
                    }
                    answerSheet
                }
            }
            .navigationTitle(attempt.only.isEmpty ? paper.title : "错题重做")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { toolbar }
            .navigationDestination(item: $result) { a in
                ExamResultView(paper: paper, attempt: a)
                    .navigationBarBackButtonHidden()
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) { Button("完成") { dismiss() } }
                    }
            }
            .sheet(item: $lookup) { ref in
                NavigationStack { WordLookupPage(word: ref.word) }
                    .presentationDetents([.medium, .large])
            }
            .confirmationDialog("交卷", isPresented: $confirmSubmit) {
                Button("交卷") { submit() }
            } message: {
                Text(unanswered > 0 ? "还有 \(unanswered) 题未作答，未作答的题按错题计。" : "交卷后判分，错题收入错题本。")
            }
            .confirmationDialog("退出作答", isPresented: $confirmLeave) {
                Button("保存并退出") { saveProgress(); dismiss() }
            } message: {
                Text("作答与用时已保存，下次从试卷页继续。")
            }
        }
        .onAppear {
            answers = attempt.answers
            sessionStart = .now
            if paper.paperFiles.isEmpty { paperMode = .text }
            if let aid = paper.audioId {
                var d = FetchDescriptor<AudioItem>(predicate: #Predicate { $0.id == aid })
                d.fetchLimit = 1
                audio = try? ctx.fetch(d).first
            }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase != .active { saveProgress() }
        }
    }

    // MARK: - 试卷

    @ViewBuilder
    private var paperArea: some View {
        VStack(spacing: 0) {
            if !paper.paperFiles.isEmpty && !paper.paperText.isEmpty {
                Picker("显示", selection: $paperMode) {
                    Text("原卷").tag(PaperMode.original)
                    Text("文字（可查词）").tag(PaperMode.text)
                }
                .pickerStyle(.segmented)
                .padding(.horizontal)
                .padding(.vertical, 6)
            }
            switch paperMode {
            case .original:
                PaperFilesView(paper: paper)
            case .text:
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 12) {
                        ForEach(Array(paper.paperText.components(separatedBy: "\n\n").enumerated()), id: \.offset) { _, p in
                            Text(WordLink.paragraph(p))
                                .font(.body)
                                .tint(.primary)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                    .padding()
                }
                .environment(\.openURL, OpenURLAction { url in
                    guard let w = WordLink.word(from: url) else { return .systemAction }
                    lookup = WordRef(word: w)
                    return .handled
                })
            }
        }
    }

    // MARK: - 答题卡

    private var answerSheet: some View {
        ScrollView {
            LazyVStack(spacing: 0) {
                if numbers.isEmpty {
                    Text("没有题目。请在试卷页的「核对答案」中设置题目数。")
                        .font(.footnote).foregroundStyle(.secondary)
                        .padding()
                }
                ForEach(numbers, id: \.self) { n in
                    AnswerRow(number: n, options: AnswerKey.options(for: n, key: key),
                              multiple: (key[n]?.count ?? 1) > 1,
                              value: answers[n] ?? "") { v in
                        answers[n] = v.isEmpty ? nil : v
                        attempt.answers = answers
                    }
                    Divider().padding(.leading, 56)
                }
            }
        }
        .background(Color(.secondarySystemBackground))
    }

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        ToolbarItem(placement: .cancellationAction) {
            Button("退出") {
                if answers.isEmpty {
                    saveProgress()
                    dismiss()
                } else {
                    confirmLeave = true
                }
            }
        }
        ToolbarItem(placement: .principal) {
            TimelineView(.periodic(from: .now, by: 1)) { tl in
                VStack(spacing: 0) {
                    Text(attempt.only.isEmpty ? paper.title : "错题重做").font(.subheadline.weight(.semibold)).lineLimit(1)
                    Text("\(TimeText.format(attempt.elapsed + tl.date.timeIntervalSince(sessionStart))) · 已答 \(numbers.count - unanswered)/\(numbers.count)")
                        .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                }
            }
        }
        ToolbarItemGroup(placement: .primaryAction) {
            Button {
                withAnimation { sheetExpanded.toggle() }
            } label: {
                Image(systemName: sheetExpanded ? "rectangle.split.1x2" : "rectangle.expand.vertical")
            }
            .accessibilityLabel(sheetExpanded ? "显示试卷" : "答题卡全屏")
            Button("交卷") { confirmSubmit = true }
        }
    }

    private func saveProgress() {
        guard attempt.finishedAt == nil else { return }
        attempt.answers = answers
        attempt.elapsed += Date.now.timeIntervalSince(sessionStart)
        sessionStart = .now
        try? ctx.save()
    }

    private func submit() {
        saveProgress()
        ExamService.submit(attempt, paper: paper, in: ctx)
        result = attempt
    }
}

/// 答题卡上的一题。
struct AnswerRow: View {
    let number: Int
    let options: [String]
    let multiple: Bool
    let value: String
    let onChange: (String) -> Void

    var body: some View {
        HStack(alignment: .center, spacing: 8) {
            Text("\(number)")
                .font(.body.monospacedDigit())
                .frame(width: 40, alignment: .trailing)
                .foregroundStyle(value.isEmpty ? .secondary : .primary)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(options, id: \.self) { o in
                        let on = value.contains(o)
                        Button {
                            tap(o)
                        } label: {
                            Text(o)
                                .font(.body.weight(.medium))
                                .frame(width: 36, height: 36)
                                .background(on ? Color.accentColor : Color(.systemBackground), in: Circle())
                                .foregroundStyle(on ? Color.white : Color.primary)
                                .overlay(Circle().stroke(Color(.separator)))
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("第 \(number) 题 \(o)")
                        .accessibilityAddTraits(on ? .isSelected : [])
                    }
                }
                .padding(.vertical, 6)
            }
            if multiple {
                Text("多选").font(.caption2).foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 8)
    }

    private func tap(_ o: String) {
        if multiple {
            var set = Set(value.map(String.init))
            if set.contains(o) { set.remove(o) } else { set.insert(o) }
            onChange(set.sorted().joined())
        } else {
            onChange(value == o ? "" : o)
        }
    }
}

/// 作答页里的听力播放条。
struct ExamAudioBar: View {
    let item: AudioItem
    @State private var player = AudioPlayer.shared

    private var isCurrent: Bool { player.itemId == item.id }

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "headphones").foregroundStyle(.secondary)
            Text(isCurrent ? "\(TimeText.format(player.currentTime)) / \(TimeText.format(player.duration))" : item.title)
                .font(.caption.monospacedDigit())
                .lineLimit(1)
            Spacer()
            if isCurrent {
                Button { player.skip(-5) } label: { Image(systemName: "gobackward.5") }
                    .accessibilityLabel("后退 5 秒")
            }
            Button {
                if isCurrent {
                    player.togglePlay()
                } else {
                    player.load(id: item.id, url: FileStore.url(item.fileName), title: item.title,
                                startAt: item.position, rate: item.rate)
                    player.play()
                }
            } label: {
                Image(systemName: isCurrent && player.isPlaying ? "pause.fill" : "play.fill").imageScale(.large)
            }
            .accessibilityLabel(isCurrent && player.isPlaying ? "暂停" : "播放")
            if isCurrent {
                Button { player.skip(5) } label: { Image(systemName: "goforward.5") }
                    .accessibilityLabel("前进 5 秒")
            }
        }
        .buttonStyle(.borderless)
        .padding(.horizontal)
        .padding(.vertical, 8)
        .background(.bar)
    }
}
