import Foundation
import SwiftData

/// 本次学习中的一项。
struct SessionItem: Hashable, Sendable {
    let word: String
    let bookId: String?
    let isNew: Bool
}

struct DayCount: Identifiable, Hashable, Sendable {
    let day: Date
    let count: Int
    var id: Date { day }
}

/// 今日概况。
struct TodaySummary: Sendable {
    var due: Int = 0
    var newRemaining: Int = 0
    var newLearnedToday: Int = 0
    var reviewedToday: Int = 0
    var streak: Int = 0
    var notebookNew: Int = 0
}

/// 背单词相关的数据库操作。全部在主线程，用界面的 ModelContext。
@MainActor
enum StudyService {
    static func startOfDay(_ now: Date) -> Date { Calendar.current.startOfDay(for: now) }
    static func startOfTomorrow(_ now: Date) -> Date {
        Calendar.current.date(byAdding: .day, value: 1, to: startOfDay(now))!
    }

    // MARK: - 卡片

    static func card(_ word: String, in ctx: ModelContext) -> WordCard? {
        let key = word.lowercased()
        var d = FetchDescriptor<WordCard>(predicate: #Predicate { $0.key == key })
        d.fetchLimit = 1
        return try? ctx.fetch(d).first
    }

    @discardableResult
    static func ensureCard(_ word: String, bookId: String?, in ctx: ModelContext) -> WordCard {
        if let c = card(word, in: ctx) { return c }
        let c = WordCard(word: word, sourceBookId: bookId)
        ctx.insert(c)
        return c
    }

    static func setNotebook(_ word: String, _ on: Bool, in ctx: ModelContext) {
        if on {
            let c = ensureCard(word, bookId: nil, in: ctx)
            c.inNotebook = true
            c.notebookAddedAt = .now
        } else if let c = card(word, in: ctx) {
            c.inNotebook = false
            c.notebookAddedAt = nil
            if c.introducedAt == nil && c.sourceBookId == nil { ctx.delete(c) }
        }
        try? ctx.save()
    }

    static func allKeys(in ctx: ModelContext) -> Set<String> {
        var d = FetchDescriptor<WordCard>()
        d.propertiesToFetch = [\.key]
        return Set(((try? ctx.fetch(d)) ?? []).map(\.key))
    }

    static func introducedKeys(in ctx: ModelContext) -> Set<String> {
        var d = FetchDescriptor<WordCard>(predicate: #Predicate { $0.introducedAt != nil })
        d.propertiesToFetch = [\.key]
        return Set(((try? ctx.fetch(d)) ?? []).map(\.key))
    }

    // MARK: - 今日

    static func dueCards(now: Date, in ctx: ModelContext) -> [WordCard] {
        let tomorrow = startOfTomorrow(now)
        let d = FetchDescriptor<WordCard>(
            predicate: #Predicate { $0.stateRaw != 0 && !$0.suspended && $0.due < tomorrow },
            sortBy: [SortDescriptor(\.due)])
        return (try? ctx.fetch(d)) ?? []
    }

    static func notebookNewCards(in ctx: ModelContext) -> [WordCard] {
        let d = FetchDescriptor<WordCard>(
            predicate: #Predicate { $0.inNotebook && $0.stateRaw == 0 && !$0.suspended },
            sortBy: [SortDescriptor(\.createdAt)])
        return (try? ctx.fetch(d)) ?? []
    }

    /// 每本词书今天已经引入了几个新词。
    static func newIntroducedToday(now: Date, in ctx: ModelContext) -> [String: Int] {
        let start = startOfDay(now)
        let past = Date.distantPast
        let d = FetchDescriptor<WordCard>(predicate: #Predicate { card in
            (card.introducedAt ?? past) >= start
        })
        var out: [String: Int] = [:]
        for c in (try? ctx.fetch(d)) ?? [] {
            out[c.sourceBookId ?? "", default: 0] += 1
        }
        return out
    }

    static func activePlans(in ctx: ModelContext) -> [StudyPlan] {
        let d = FetchDescriptor<StudyPlan>(
            predicate: #Predicate { !$0.isPaused },
            sortBy: [SortDescriptor(\.sortIndex), SortDescriptor(\.addedAt)])
        return (try? ctx.fetch(d)) ?? []
    }

    static func orderedWords(for plan: StudyPlan) -> [String] {
        let words = DictionaryStore.shared.allWords(inBook: plan.bookId)
        guard plan.orderRaw == 1 else { return words }
        var rng = SeededRandom(seed: UInt64(truncatingIfNeeded: plan.bookId.hashValueStable))
        return words.shuffled(using: &rng)
    }

    static func summary(now: Date = .now, in ctx: ModelContext) -> TodaySummary {
        var s = TodaySummary()
        let reviewLimit = Prefs.current.integer(forKey: Prefs.reviewLimit)
        let due = dueCards(now: now, in: ctx).count
        s.due = reviewLimit > 0 ? min(due, reviewLimit) : due
        let today = newIntroducedToday(now: now, in: ctx)
        s.newLearnedToday = today.values.reduce(0, +)
        s.notebookNew = notebookNewCards(in: ctx).count
        var remaining = 0
        for p in activePlans(in: ctx) {
            remaining += max(0, p.dailyNew - (today[p.bookId] ?? 0))
        }
        s.newRemaining = remaining
        let start = startOfDay(now)
        let rd = FetchDescriptor<ReviewRecord>(predicate: #Predicate { $0.reviewedAt >= start })
        s.reviewedToday = (try? ctx.fetchCount(rd)) ?? 0
        s.streak = streak(now: now, in: ctx)
        return s
    }

    static func streak(now: Date, in ctx: ModelContext) -> Int {
        let from = Calendar.current.date(byAdding: .day, value: -400, to: startOfDay(now))!
        var d = FetchDescriptor<ReviewRecord>(predicate: #Predicate { $0.reviewedAt >= from })
        d.propertiesToFetch = [\.reviewedAt]
        let days = Set(((try? ctx.fetch(d)) ?? []).map { Calendar.current.startOfDay(for: $0.reviewedAt) })
        return StudyStats.streak(days: days, today: now)
    }

    /// 未来 n 天每天到期的词数（第 0 天含已过期的）。
    static func forecast(days n: Int, now: Date = .now, in ctx: ModelContext) -> [DayCount] {
        let start = startOfDay(now)
        let end = Calendar.current.date(byAdding: .day, value: n, to: start)!
        var d = FetchDescriptor<WordCard>(predicate: #Predicate { $0.stateRaw != 0 && !$0.suspended && $0.due < end })
        d.propertiesToFetch = [\.due]
        var counts = Array(repeating: 0, count: n)
        for c in (try? ctx.fetch(d)) ?? [] {
            let i = Calendar.current.dateComponents([.day], from: start, to: Calendar.current.startOfDay(for: c.due)).day ?? 0
            counts[min(max(i, 0), n - 1)] += 1
        }
        return (0..<n).map { DayCount(day: Calendar.current.date(byAdding: .day, value: $0, to: start)!, count: counts[$0]) }
    }

    // MARK: - 排一次学习

    static func buildSession(now: Date = .now, in ctx: ModelContext) -> [SessionItem] {
        let reviewLimit = Prefs.current.integer(forKey: Prefs.reviewLimit)
        var due = dueCards(now: now, in: ctx)
        if reviewLimit > 0 { due = Array(due.prefix(reviewLimit)) }
        let reviews = due.map(\.word)

        var news: [SessionItem] = notebookNewCards(in: ctx).map { SessionItem(word: $0.word, bookId: nil, isNew: true) }
        let today = newIntroducedToday(now: now, in: ctx)
        let known = allKeys(in: ctx)
        let books = activePlans(in: ctx).map { p in
            (id: p.bookId, remaining: max(0, p.dailyNew - (today[p.bookId] ?? 0)), words: orderedWords(for: p))
        }
        news += StudyQueue.pickNew(books: books, known: known).map { SessionItem(word: $0.word, bookId: $0.bookId, isNew: true) }

        let reviewItems = Dictionary(uniqueKeysWithValues: due.map { ($0.word, SessionItem(word: $0.word, bookId: $0.sourceBookId, isNew: false)) })
        let newItems = Dictionary(news.map { ($0.word, $0) }, uniquingKeysWith: { a, _ in a })
        return StudyQueue.interleave(reviews: reviews, news: news.map(\.word)).compactMap { reviewItems[$0] ?? newItems[$0] }
    }

    /// 单词所在词书的拼写设置。
    static func spellingEnabled(for item: SessionItem, in ctx: ModelContext) -> Bool {
        let global = Prefs.current.bool(forKey: Prefs.spellingDefault)
        guard let id = item.bookId else { return global }
        var d = FetchDescriptor<StudyPlan>(predicate: #Predicate { $0.bookId == id })
        d.fetchLimit = 1
        guard let plan = try? ctx.fetch(d).first else { return global }
        return plan.spelling.resolved(global: global)
    }
}

/// 稳定的字符串哈希（Swift 自带的 hashValue 每次启动都不同）。
extension String {
    var hashValueStable: UInt64 {
        var h: UInt64 = 0xcbf29ce484222325
        for b in utf8 { h = (h ^ UInt64(b)) &* 0x100000001b3 }
        return h
    }
}

struct SeededRandom: RandomNumberGenerator {
    private var state: UInt64
    init(seed: UInt64) { state = seed == 0 ? 0x9E3779B97F4A7C15 : seed }
    mutating func next() -> UInt64 {
        state &+= 0x9E3779B97F4A7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
        z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
        return z ^ (z >> 31)
    }
}
