import Foundation
import SwiftData

/// 交卷、错题本、AI 解析。
@MainActor
enum ExamService {
    static func paper(_ id: UUID, in ctx: ModelContext) -> ExamPaper? {
        var d = FetchDescriptor<ExamPaper>(predicate: #Predicate { $0.id == id })
        d.fetchLimit = 1
        return try? ctx.fetch(d).first
    }

    /// 这份试卷没交卷的那次作答（接着做）。
    static func unfinished(_ paperId: UUID, in ctx: ModelContext) -> ExamAttempt? {
        var d = FetchDescriptor<ExamAttempt>(
            predicate: #Predicate { $0.paperId == paperId && $0.finishedAt == nil },
            sortBy: [SortDescriptor(\.startedAt, order: .reverse)])
        d.fetchLimit = 1
        return try? ctx.fetch(d).first
    }

    static func numbers(of paper: ExamPaper, attempt: ExamAttempt) -> [Int] {
        let only = attempt.only
        if !only.isEmpty { return only }
        let n = max(paper.questionCount, paper.key.keys.max() ?? 0)
        return n > 0 ? Array(1...n) : []
    }

    /// 交卷：判分、写回作答记录、更新错题本。
    @discardableResult
    static func submit(_ attempt: ExamAttempt, paper: ExamPaper, in ctx: ModelContext) -> AnswerKey.Grade {
        let key = paper.key
        let answers = attempt.answers
        let g = AnswerKey.grade(answers: answers, key: key, numbers: numbers(of: paper, attempt: attempt))
        attempt.correct = g.correct.count
        attempt.total = g.scored
        attempt.finishedAt = .now

        let pid = paper.id
        let existing = (try? ctx.fetch(FetchDescriptor<WrongItem>(predicate: #Predicate { $0.paperId == pid }))) ?? []
        var byNumber = Dictionary(existing.map { ($0.number, $0) }, uniquingKeysWith: { a, _ in a })
        for n in g.wrong + g.blank {
            let mine = answers[n] ?? ""
            if let w = byNumber[n] {
                w.wrongCount += 1
                w.lastAnswer = mine
                w.correctAnswer = key[n] ?? w.correctAnswer
                w.updatedAt = .now
                w.mastered = false
            } else {
                let w = WrongItem(paperId: pid, number: n, correctAnswer: key[n] ?? "", lastAnswer: mine)
                ctx.insert(w)
                byNumber[n] = w
            }
        }
        // 重做时做对了：标为已掌握（留在记录里，错题本默认不显示）
        for n in g.correct {
            if let w = byNumber[n], !w.mastered {
                w.mastered = true
                w.updatedAt = .now
            }
        }
        try? ctx.save()
        return g
    }

    static func wrongNumbers(_ paperId: UUID, in ctx: ModelContext) -> [Int] {
        let d = FetchDescriptor<WrongItem>(predicate: #Predicate { $0.paperId == paperId && !$0.mastered },
                                           sortBy: [SortDescriptor(\.number)])
        return ((try? ctx.fetch(d)) ?? []).map(\.number)
    }

    static func deletePaper(_ p: ExamPaper, in ctx: ModelContext) {
        let pid = p.id
        try? ctx.delete(model: ExamAttempt.self, where: #Predicate { $0.paperId == pid })
        try? ctx.delete(model: WrongItem.self, where: #Predicate { $0.paperId == pid })
        for f in p.paperFiles { FileStore.remove(f) }
        ctx.delete(p)
        try? ctx.save()
    }
}

/// 单题 AI 解析的提示词。
enum ExamExplain {
    static func messages(paperText: String, number: Int, correct: String, chosen: String) -> [ChatMessage] {
        let system = """
        You are an English exam tutor for Chinese students. Answer in Chinese. Be concise and concrete.
        """
        let user = """
        Below is the full text of an English exam paper (recognised from a scan, so it may contain recognition errors).

        <paper>
        \(paperText)
        </paper>

        Question \(number). The correct answer is \(correct). \(chosen.isEmpty ? "The student left it blank." : "The student chose \(chosen).")

        1. Quote the part of the paper that the question depends on.
        2. Explain why \(correct) is correct.
        3. \(chosen.isEmpty ? "Point out what to look for to answer it." : "Explain why \(chosen) is wrong.")
        4. List the key words or phrases in this question with their Chinese meanings.
        Use plain text with short numbered sections. No Markdown tables.
        """
        return [.system(system), .user(user)]
    }
}
