import Foundation
import Observation
import SwiftData

/// 一次学习的状态机。
@MainActor
@Observable
final class StudySession {
    enum Phase: Equatable {
        case front        // 看单词回想
        case spelling     // 拼写输入
        case revealed     // 看答案、自评
        case finished
    }

    private(set) var queue: [SessionItem]
    private(set) var position = 0
    private(set) var phase: Phase = .front
    private(set) var entry: DictEntry?
    private(set) var card: WordCard?
    private(set) var previews: [Grade: Date] = [:]

    var spellingInput = ""
    /// 拼写结果：nil 表示本题没有拼写，或还没提交。
    private(set) var spellingCorrect: Bool?
    /// 本次学习临时切换拼写。nil 表示按词书设置。
    var spellingOverride: Bool? {
        didSet { if phase == .front || phase == .spelling { loadCurrent() } }
    }

    /// 文章模式下，每个词在文章里出现的句子（键为小写单词）。
    let contextSentences: [String: [ArticleContent.Sentence]]
    /// 文章模式下，文章给这个词指定的释义（键为小写单词）。
    let contextSenses: [String: String]

    private(set) var reviewedCount = 0
    private(set) var newCount = 0
    private(set) var againCount = 0

    private let ctx: ModelContext
    private var scheduler: Scheduler
    private var itemStartedAt = Date()
    private var cardIsTransient = false
    private var undoStack: [Snapshot] = []

    var current: SessionItem? { position < queue.count ? queue[position] : nil }

    /// 本次已经评过分的单词（去重，按出现顺序）。
    var studiedWords: [String] {
        var seen = Set<String>()
        return queue.prefix(position).map(\.word).filter { seen.insert($0.lowercased()).inserted }
    }
    var remaining: Int { max(0, queue.count - position) }
    var canUndo: Bool { !undoStack.isEmpty }
    var spellingActive: Bool {
        guard let item = current else { return false }
        return spellingOverride ?? StudyService.spellingEnabled(for: item, in: ctx)
    }

    init(items: [SessionItem], context: ModelContext,
         contextSentences: [String: [ArticleContent.Sentence]] = [:], contextSenses: [String: String] = [:]) {
        queue = items
        self.contextSentences = contextSentences
        self.contextSenses = contextSenses
        ctx = context
        scheduler = Scheduler(retention: Prefs.current.double(forKey: Prefs.retention))
        loadCurrent()
    }

    // MARK: - 流程

    private func loadCurrent() {
        guard let item = current else {
            phase = .finished
            card = nil
            entry = nil
            return
        }
        if let c = StudyService.card(item.word, in: ctx) {
            card = c
            cardIsTransient = false
        } else {
            card = WordCard(word: item.word, sourceBookId: item.bookId)
            cardIsTransient = true
        }
        entry = DictionaryStore.shared.entry(item.word)
        spellingInput = ""
        spellingCorrect = nil
        itemStartedAt = .now
        phase = spellingActive ? .spelling : .front
        previews = card.map { scheduler.preview($0) } ?? [:]
        if Prefs.current.bool(forKey: Prefs.autoSpeak) {
            SpeechService.shared.speak(item.word)
        }
    }

    func reveal() {
        phase = .revealed
    }

    func submitSpelling() {
        guard let item = current else { return }
        spellingCorrect = SpellingCheck.isCorrect(input: spellingInput, answer: item.word)
        phase = .revealed
        SpeechService.shared.speak(item.word)
    }

    /// 拼写时点「不会」。
    func giveUpSpelling() {
        spellingCorrect = false
        phase = .revealed
    }

    func answer(_ grade: Grade) {
        guard let item = current, let card else { return }
        let now = Date.now
        let snap = Snapshot(card: card, wasTransient: cardIsTransient, item: item)

        if cardIsTransient {
            ctx.insert(card)
            cardIsTransient = false
        }
        let wasNew = card.stateRaw == 0
        let duration = Int(now.timeIntervalSince(itemStartedAt) * 1000)
        guard let record = scheduler.review(card, grade: grade, now: now,
                                            spelled: spellingCorrect != nil, durationMs: duration) else { return }
        ctx.insert(record)
        try? ctx.save()

        var requeued = false
        if card.due.timeIntervalSince(now) < StudyQueue.requeueWithin {
            queue.append(SessionItem(word: item.word, bookId: item.bookId, isNew: false))
            requeued = true
        }
        if wasNew { newCount += 1 } else { reviewedCount += 1 }
        if grade == .again { againCount += 1 }

        undoStack.append(Snapshot(previous: snap, record: record, requeued: requeued, wasNew: wasNew, grade: grade))
        position += 1
        loadCurrent()
    }

    func undo() {
        guard let s = undoStack.popLast() else { return }
        if s.requeued, !queue.isEmpty { queue.removeLast() }
        if let record = s.record { ctx.delete(record) }
        position = max(0, position - 1)
        if let c = StudyService.card(s.item.word, in: ctx) {
            if s.wasTransient {
                ctx.delete(c)
            } else {
                s.restore(into: c)
            }
        }
        try? ctx.save()
        if s.wasNew { newCount -= 1 } else { reviewedCount -= 1 }
        if s.grade == .again { againCount -= 1 }
        loadCurrent()
    }

    // MARK: - 撤销用的快照

    private struct Snapshot {
        let item: SessionItem
        let wasTransient: Bool
        let due: Date, stability: Double, difficulty: Double, elapsedDays: Double, scheduledDays: Double
        let learningSteps: Int, reps: Int, lapses: Int, stateRaw: Int
        let lastReview: Date?, introducedAt: Date?
        var record: ReviewRecord?
        var requeued = false
        var wasNew = false
        var grade: Grade = .good

        init(card c: WordCard, wasTransient: Bool, item: SessionItem) {
            self.item = item
            self.wasTransient = wasTransient
            due = c.due; stability = c.stability; difficulty = c.difficulty
            elapsedDays = c.elapsedDays; scheduledDays = c.scheduledDays
            learningSteps = c.learningSteps; reps = c.reps; lapses = c.lapses; stateRaw = c.stateRaw
            lastReview = c.lastReview; introducedAt = c.introducedAt
        }

        init(previous p: Snapshot, record: ReviewRecord, requeued: Bool, wasNew: Bool, grade: Grade) {
            self = p
            self.record = record
            self.requeued = requeued
            self.wasNew = wasNew
            self.grade = grade
        }

        func restore(into c: WordCard) {
            c.due = due; c.stability = stability; c.difficulty = difficulty
            c.elapsedDays = elapsedDays; c.scheduledDays = scheduledDays
            c.learningSteps = learningSteps; c.reps = reps; c.lapses = lapses; c.stateRaw = stateRaw
            c.lastReview = lastReview; c.introducedAt = introducedAt
        }
    }
}
