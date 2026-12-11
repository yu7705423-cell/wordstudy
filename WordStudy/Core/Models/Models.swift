import Foundation
import SwiftData

/// 一个单词的记忆状态。全局按单词唯一：同一个词出现在几本词书里，只有一份记忆。
/// 用单词文本（小写）关联词典，不用词典行号，词典升级不会错位。
@Model
final class WordCard {
    @Attribute(.unique) var key: String
    var word: String

    // FSRS 状态
    var due: Date
    var stability: Double
    var difficulty: Double
    var elapsedDays: Double
    var scheduledDays: Double
    var learningSteps: Int
    var reps: Int
    var lapses: Int
    var stateRaw: Int
    var lastReview: Date?

    /// 是否已开始学（new 状态的卡也可能是「加进生词本但还没学」）。
    var introducedAt: Date?
    var createdAt: Date
    /// 第一次从哪本词书引入。生词本加进来的为 nil。
    var sourceBookId: String?

    var inNotebook: Bool
    var notebookAddedAt: Date?
    /// 用户标记为「已掌握，不再出现」。
    var suspended: Bool

    init(word: String, sourceBookId: String? = nil, now: Date = .now) {
        self.key = word.lowercased()
        self.word = word
        self.due = now
        self.stability = 0
        self.difficulty = 0
        self.elapsedDays = 0
        self.scheduledDays = 0
        self.learningSteps = 0
        self.reps = 0
        self.lapses = 0
        self.stateRaw = 0
        self.lastReview = nil
        self.introducedAt = nil
        self.createdAt = now
        self.sourceBookId = sourceBookId
        self.inNotebook = false
        self.notebookAddedAt = nil
        self.suspended = false
    }
}

/// 每次复习一条记录，以后可以用来重新训练 FSRS 参数。
@Model
final class ReviewRecord {
    var key: String
    var rating: Int
    /// 复习之前卡片所处的状态（0 新 1 学习中 2 复习 3 重新学习）。
    var stateBefore: Int
    var reviewedAt: Date
    var elapsedDays: Double
    var scheduledDays: Double
    var stability: Double
    var difficulty: Double
    var spelled: Bool
    var durationMs: Int

    init(key: String, rating: Int, stateBefore: Int, reviewedAt: Date, elapsedDays: Double,
         scheduledDays: Double, stability: Double, difficulty: Double, spelled: Bool, durationMs: Int) {
        self.key = key
        self.rating = rating
        self.stateBefore = stateBefore
        self.reviewedAt = reviewedAt
        self.elapsedDays = elapsedDays
        self.scheduledDays = scheduledDays
        self.stability = stability
        self.difficulty = difficulty
        self.spelled = spelled
        self.durationMs = durationMs
    }
}

/// 正在学的一本词书。
@Model
final class StudyPlan {
    @Attribute(.unique) var bookId: String
    var name: String
    var addedAt: Date
    var dailyNew: Int
    /// 拼写：0 跟随全局，1 开，2 关。
    var spellingRaw: Int
    /// 新词按什么顺序出：0 词书顺序，1 随机。
    var orderRaw: Int
    var isPaused: Bool
    var sortIndex: Int

    init(bookId: String, name: String, dailyNew: Int = 20, sortIndex: Int = 0) {
        self.bookId = bookId
        self.name = name
        self.addedAt = .now
        self.dailyNew = dailyNew
        self.spellingRaw = 0
        self.orderRaw = 0
        self.isPaused = false
        self.sortIndex = sortIndex
    }

    var spelling: SpellingSetting {
        get { SpellingSetting(rawValue: spellingRaw) ?? .followGlobal }
        set { spellingRaw = newValue.rawValue }
    }
}

enum SpellingSetting: Int, CaseIterable, Identifiable {
    case followGlobal = 0, on = 1, off = 2
    var id: Int { rawValue }
    var title: String {
        switch self {
        case .followGlobal: "跟随全局"
        case .on: "开启"
        case .off: "关闭"
        }
    }

    func resolved(global: Bool) -> Bool {
        switch self {
        case .followGlobal: global
        case .on: true
        case .off: false
        }
    }
}

enum AppSchema {
    static let models: [any PersistentModel.Type] = [WordCard.self, ReviewRecord.self, StudyPlan.self, AIPreset.self, ArticleRecord.self,
                                                    ReadingDocument.self, MemoryRecord.self, AudioItem.self,
                                         ExamPaper.self, ExamAttempt.self, WrongItem.self]
}
