import SwiftData
import XCTest
@testable import WordStudy

final class SpellingCheckTests: XCTestCase {
    func testCorrectIgnoresCaseAndSpace() {
        XCTAssertTrue(SpellingCheck.isCorrect(input: "  Abandon ", answer: "abandon"))
        XCTAssertTrue(SpellingCheck.isCorrect(input: "don\u{2019}t", answer: "don't"))
        XCTAssertFalse(SpellingCheck.isCorrect(input: "abandn", answer: "abandon"))
    }

    func testDiffMarksMissingAndExtra() {
        let d = SpellingCheck.diff(input: "abandn", answer: "abandon")
        XCTAssertEqual(d.filter { if case .missing = $0 { return true } else { return false } }.count, 1)
        XCTAssertEqual(d.filter { if case .extra = $0 { return true } else { return false } }.count, 0)

        let e = SpellingCheck.diff(input: "abbandon", answer: "abandon")
        XCTAssertEqual(e.filter { if case .extra = $0 { return true } else { return false } }.count, 1)

        let empty = SpellingCheck.diff(input: "", answer: "cat")
        XCTAssertEqual(empty, [.missing("c"), .missing("a"), .missing("t")])
    }
}

final class StudyQueueTests: XCTestCase {
    func testInterleaveKeepsAllAndSpreadsNew() {
        let r = ["r1", "r2", "r3", "r4"], n = ["n1", "n2"]
        let out = StudyQueue.interleave(reviews: r, news: n)
        XCTAssertEqual(out.count, 6)
        XCTAssertEqual(Set(out), Set(r + n))
        XCTAssertEqual(out.filter { $0.hasPrefix("r") }, r)
        XCTAssertEqual(out.filter { $0.hasPrefix("n") }, n)
        XCTAssertNotEqual(Array(out.suffix(2)), n, "新词不应全部堆在末尾")
    }

    func testInterleaveEdgeCases() {
        XCTAssertEqual(StudyQueue.interleave(reviews: [], news: ["a"]), ["a"])
        XCTAssertEqual(StudyQueue.interleave(reviews: ["a"], news: []), ["a"])
        XCTAssertEqual(StudyQueue.interleave(reviews: ["r"], news: ["a", "b", "c"]).count, 4)
    }

    func testPickNewSkipsKnownAndDuplicates() {
        let out = StudyQueue.pickNew(books: [
            (id: "a", remaining: 2, words: ["Apple", "bank", "cat"]),
            (id: "b", remaining: 2, words: ["cat", "bank", "dog", "egg"]),
        ], known: ["apple"])
        XCTAssertEqual(out.map(\.word), ["bank", "cat", "dog", "egg"])
        XCTAssertEqual(out.map(\.bookId), ["a", "a", "b", "b"])
    }

    func testStreak() {
        let cal = Calendar.current
        let today = cal.startOfDay(for: Date())
        func d(_ n: Int) -> Date { cal.date(byAdding: .day, value: -n, to: today)! }
        XCTAssertEqual(StudyStats.streak(days: [d(0), d(1), d(2)], today: today), 3)
        XCTAssertEqual(StudyStats.streak(days: [d(1), d(2)], today: today), 2, "今天还没学时从昨天算起")
        XCTAssertEqual(StudyStats.streak(days: [d(0), d(2)], today: today), 1)
        XCTAssertEqual(StudyStats.streak(days: [], today: today), 0)
    }
}

@MainActor
final class SchedulerTests: XCTestCase {
    private var container: ModelContainer!

    override func setUp() async throws {
        container = try ModelContainer(for: Schema(AppSchema.models),
                                       configurations: ModelConfiguration(isStoredInMemoryOnly: true))
    }

    private func makeCard() -> WordCard {
        let c = WordCard(word: "test")
        container.mainContext.insert(c)
        return c
    }

    func testNewCardIntervalsIncreaseWithGrade() {
        let s = Scheduler(retention: 0.9)
        let card = makeCard()
        let now = Date()
        let p = s.preview(card, now: now)
        XCTAssertEqual(p.count, 4)
        XCTAssertLessThanOrEqual(p[.again]!, p[.hard]!)
        XCTAssertLessThanOrEqual(p[.hard]!, p[.good]!)
        XCTAssertLessThan(p[.good]!, p[.easy]!)
    }

    func testReviewUpdatesCard() {
        let s = Scheduler(retention: 0.9)
        let card = makeCard()
        let rec = s.review(card, grade: .easy, now: Date(), spelled: false, durationMs: 1000)
        XCTAssertNotNil(rec)
        XCTAssertEqual(rec?.stateBefore, 0)
        XCTAssertNotEqual(card.stateRaw, 0)
        XCTAssertEqual(card.reps, 1)
        XCTAssertNotNil(card.introducedAt)
        XCTAssertGreaterThan(card.due, Date())
    }

    func testIntervalText() {
        let now = Date()
        XCTAssertEqual(IntervalText.describe(from: now, to: now.addingTimeInterval(60)), "1 分钟")
        XCTAssertEqual(IntervalText.describe(from: now, to: now.addingTimeInterval(3 * 86400)), "3 天")
        XCTAssertEqual(IntervalText.describe(from: now, to: now.addingTimeInterval(60 * 86400)), "2 个月")
    }
}

final class DictionaryTests: XCTestCase {
    let store = DictionaryStore.shared

    func testDictionaryIsBundled() {
        XCTAssertTrue(store.isAvailable)
        XCTAssertEqual(store.books().count, 23)
        XCTAssertGreaterThan(store.book(id: "cet4")?.count ?? 0, 4000)
    }

    func testEntryHasSentencesAndForms() throws {
        let e = try XCTUnwrap(store.entry("abandon"))
        XCTAssertFalse(e.senses.isEmpty)
        XCTAssertFalse(e.sentences.isEmpty)
        XCTAssertFalse(e.phoneticUS.isEmpty)
        XCTAssertTrue(e.forms.contains { $0.word == "abandoned" })
        XCTAssertTrue(e.examTags.contains("四级"))
    }

    func testLookupReducesInflections() {
        XCTAssertEqual(store.lemmaOf("studied"), "study")
        XCTAssertEqual(store.lemmaOf("went"), "go")
        XCTAssertEqual(store.lemmaOf("children"), "child")
        let r = store.lookup("Studied,")
        XCTAssertTrue(r.contains { $0.word == "study" })
    }

    func testSearchPrefix() {
        let hits = store.search(prefix: "aban")
        XCTAssertTrue(hits.prefix(5).contains { $0.word == "abandon" })
        XCTAssertTrue(store.search(prefix: "%").isEmpty)
    }

    func testExchangeParser() {
        let f = ExchangeParser.forms("d:perceived/p:perceived/3:perceives/i:perceiving")
        XCTAssertEqual(f.map(\.label), ["过去式", "过去分词", "现在分词", "第三人称单数"])
    }
}
