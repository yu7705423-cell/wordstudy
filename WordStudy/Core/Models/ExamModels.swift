import Foundation
import SwiftData

/// 一份试卷。
@Model
final class ExamPaper {
    @Attribute(.unique) var id: UUID
    var title: String
    var createdAt: Date
    /// 原卷文件（FileStore 里的文件名）：PDF 一个，图片可以多张。
    var paperFilesRaw: String
    var paperIsPDF: Bool
    /// 识别出的试卷文字，段落用空行分隔。
    var paperText: String
    /// 答案文字（识别或粘贴的原文），用来重新解析。
    var answerText: String
    /// 答案表：[题号: 答案字母] 的 JSON。
    var keyJSON: String
    var questionCount: Int
    /// 关联的听力音频。
    var audioId: UUID?

    init(title: String, paperFiles: [String], paperIsPDF: Bool, paperText: String, answerText: String,
         key: [Int: String], questionCount: Int) {
        self.id = UUID()
        self.title = title
        self.createdAt = .now
        self.paperFilesRaw = paperFiles.joined(separator: "\n")
        self.paperIsPDF = paperIsPDF
        self.paperText = paperText
        self.answerText = answerText
        self.keyJSON = AnswerKey.encode(key)
        self.questionCount = questionCount
        self.audioId = nil
    }

    var paperFiles: [String] { paperFilesRaw.split(separator: "\n").map(String.init) }

    var key: [Int: String] {
        get { AnswerKey.decode(keyJSON) }
        set { keyJSON = AnswerKey.encode(newValue) }
    }
}

/// 一次作答。没交卷的也存着，下次接着做。
@Model
final class ExamAttempt {
    @Attribute(.unique) var id: UUID
    var paperId: UUID
    var startedAt: Date
    var finishedAt: Date?
    /// [题号: 作答] 的 JSON
    var answersJSON: String
    /// 只做这几题（重做错题时）；为空表示整卷。
    var onlyRaw: String
    var correct: Int
    var total: Int
    /// 累计用时（秒），中途退出再进来接着计。
    var elapsed: Double

    init(paperId: UUID, only: [Int] = []) {
        self.id = UUID()
        self.paperId = paperId
        self.startedAt = .now
        self.finishedAt = nil
        self.answersJSON = "{}"
        self.onlyRaw = only.map(String.init).joined(separator: ",")
        self.correct = 0
        self.total = 0
        self.elapsed = 0
    }

    var answers: [Int: String] {
        get { AnswerKey.decode(answersJSON) }
        set { answersJSON = AnswerKey.encode(newValue) }
    }

    var only: [Int] { onlyRaw.split(separator: ",").compactMap { Int($0) } }
}

/// 错题本里的一题。
@Model
final class WrongItem {
    @Attribute(.unique) var id: UUID
    var paperId: UUID
    var number: Int
    var correctAnswer: String
    var lastAnswer: String
    var wrongCount: Int
    var addedAt: Date
    var updatedAt: Date
    /// AI 解析，没有为 nil。
    var explanation: String?
    var mastered: Bool

    init(paperId: UUID, number: Int, correctAnswer: String, lastAnswer: String) {
        self.id = UUID()
        self.paperId = paperId
        self.number = number
        self.correctAnswer = correctAnswer
        self.lastAnswer = lastAnswer
        self.wrongCount = 1
        self.addedAt = .now
        self.updatedAt = .now
        self.explanation = nil
        self.mastered = false
    }
}
