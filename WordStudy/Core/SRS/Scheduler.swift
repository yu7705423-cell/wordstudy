import Foundation
import FSRS

/// 四档自评。和 FSRS 的 Rating 一一对应。
enum Grade: Int, CaseIterable, Identifiable, Sendable {
    case again = 1, hard = 2, good = 3, easy = 4
    var id: Int { rawValue }

    var title: String {
        switch self {
        case .again: "忘记"
        case .hard: "困难"
        case .good: "良好"
        case .easy: "简单"
        }
    }

    var fsrs: Rating {
        switch self {
        case .again: .again
        case .hard: .hard
        case .good: .good
        case .easy: .easy
        }
    }
}

/// FSRS 封装。界面只和这里打交道，不直接碰 FSRS 库。
struct Scheduler {
    let fsrs: FSRS

    init(retention: Double) {
        let r = min(max(retention, 0.7), 0.99)
        fsrs = FSRS(parameters: FSRSParameters(
            requestRetention: r,
            maximumInterval: 36500,
            w: FSRSDefaults.defaultWv6,
            enableFuzz: true,
            enableShortTerm: true,
            learningSteps: ["1m", "10m"],
            relearningSteps: ["10m"]
        ))
    }

    static func card(from c: WordCard) -> Card {
        Card(due: c.due, stability: c.stability, difficulty: c.difficulty, elapsedDays: c.elapsedDays,
             scheduledDays: c.scheduledDays, learningSteps: c.learningSteps, reps: c.reps, lapses: c.lapses,
             state: CardState(rawValue: c.stateRaw) ?? .new, lastReview: c.lastReview)
    }

    static func apply(_ card: Card, to c: WordCard) {
        c.due = card.due
        c.stability = card.stability
        c.difficulty = card.difficulty
        c.elapsedDays = card.elapsedDays
        c.scheduledDays = card.scheduledDays
        c.learningSteps = card.learningSteps
        c.reps = card.reps
        c.lapses = card.lapses
        c.stateRaw = card.state.rawValue
        c.lastReview = card.lastReview
    }

    /// 四档各自的下次时间，用来在按钮上显示「10 分钟」「3 天」。
    func preview(_ c: WordCard, now: Date = .now) -> [Grade: Date] {
        guard let p = try? fsrs.repeat(card: Self.card(from: c), now: now) else { return [:] }
        var out: [Grade: Date] = [:]
        for g in Grade.allCases {
            if let item = p[g.fsrs] { out[g] = item.card.due }
        }
        return out
    }

    /// 评分并写回卡片，返回复习记录（未插入数据库）。
    func review(_ c: WordCard, grade: Grade, now: Date = .now, spelled: Bool, durationMs: Int) -> ReviewRecord? {
        let before = c.stateRaw
        guard let result = try? fsrs.next(card: Self.card(from: c), now: now, grade: grade.fsrs) else { return nil }
        Self.apply(result.card, to: c)
        if c.introducedAt == nil { c.introducedAt = now }
        return ReviewRecord(
            key: c.key, rating: grade.rawValue, stateBefore: before, reviewedAt: now,
            elapsedDays: result.log.elapsedDays, scheduledDays: result.log.scheduledDays,
            stability: result.card.stability, difficulty: result.card.difficulty,
            spelled: spelled, durationMs: durationMs)
    }

    func retrievability(_ c: WordCard, now: Date = .now) -> Double {
        fsrs.getRetrievability(card: Self.card(from: c), now: now).number
    }
}

/// 把间隔写成「1 分钟」「3 天」「2 个月」。
enum IntervalText {
    static func describe(from now: Date, to due: Date) -> String {
        let s = max(0, due.timeIntervalSince(now))
        let minute = 60.0, hour = 3600.0, day = 86400.0
        if s < hour { return "\(max(1, Int((s / minute).rounded()))) 分钟" }
        if s < day { return "\(Int((s / hour).rounded())) 小时" }
        let d = s / day
        if d < 30 { return "\(Int(d.rounded())) 天" }
        if d < 365 { return "\(Int((d / 30).rounded())) 个月" }
        return String(format: "%.1f 年", d / 365)
    }
}
