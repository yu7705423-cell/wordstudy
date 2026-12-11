import XCTest
@testable import WordStudy

final class AnswerKeyTests: XCTestCase {
    func testSingleForms() {
        let k = AnswerKey.parse("1. A  2.B 3、C (4) D 5) A 6:B")
        XCTAssertEqual(k, [1: "A", 2: "B", 3: "C", 4: "D", 5: "A", 6: "B"])
    }

    func testRangeForm() {
        let k = AnswerKey.parse("1-5 ABCDA\n6~10: B D A C B")
        XCTAssertEqual(k.count, 10)
        XCTAssertEqual(k[1], "A")
        XCTAssertEqual(k[5], "A")
        XCTAssertEqual(k[7], "D")
        XCTAssertEqual(k[10], "B")
    }

    func testFullWidth() {
        let k = AnswerKey.parse("１．Ａ　２．Ｂ\n３—５　ＣＤＡ")
        XCTAssertEqual(k, [1: "A", 2: "B", 3: "C", 4: "D", 5: "A"])
    }

    func testMultipleChoiceIsSorted() {
        let k = AnswerKey.parse("21. DBA 22. C")
        XCTAssertEqual(k[21], "ABD")
        XCTAssertEqual(k[22], "C")
    }

    func testBankedClozeLetters() {
        let k = AnswerKey.parse("26. K 27. O 28. B")
        XCTAssertEqual(k, [26: "K", 27: "O", 28: "B"])
    }

    func testIgnoresWords() {
        // 字母后面紧跟字母的不算答案
        XCTAssertTrue(AnswerKey.parse("1. Apple 2. Banana").isEmpty)
    }

    func testRoundTrip() {
        let k = [1: "A", 12: "BD"]
        XCTAssertEqual(AnswerKey.decode(AnswerKey.encode(k)), k)
        XCTAssertEqual(AnswerKey.decode("not json"), [:])
    }

    func testTrailingSection() {
        let body = String(repeating: "Passage text. ", count: 50)
        let text = body + "\n\n参考答案\n1. A 2. B"
        XCTAssertEqual(AnswerKey.trailingKeySection(text), "参考答案\n1. A 2. B")
        // 只出现在前面的「答案」不算
        XCTAssertNil(AnswerKey.trailingKeySection("答案写在答题卡上。" + body))
    }

    func testGaps() {
        XCTAssertEqual(AnswerKey.gaps([1: "A", 3: "B"], count: 4), [2, 4])
        XCTAssertEqual(AnswerKey.gaps([:], count: 0), [])
    }

    func testGrade() {
        let key = [1: "A", 2: "BD", 3: "C", 4: ""]
        let answers = [1: "A", 2: "DB", 3: "D"]
        let g = AnswerKey.grade(answers: answers, key: key, numbers: [1, 2, 3, 4, 5])
        XCTAssertEqual(g.correct, [1, 2])
        XCTAssertEqual(g.wrong, [3])
        XCTAssertEqual(g.blank, [])
        XCTAssertEqual(g.noKey, [4, 5])
        XCTAssertEqual(g.scored, 3)

        let g2 = AnswerKey.grade(answers: [:], key: [1: "A"], numbers: [1])
        XCTAssertEqual(g2.blank, [1])
    }

    func testOptions() {
        XCTAssertEqual(AnswerKey.options(for: 1, key: [1: "A", 2: "C"]), ["A", "B", "C", "D"])
        // 附近的题用到了 K，选项延长到 K
        let bank = [26: "K", 27: "B", 28: "E"]
        XCTAssertEqual(AnswerKey.options(for: 27, key: bank).last, "K")
        // 离得远的不受影响
        XCTAssertEqual(AnswerKey.options(for: 5, key: bank).last, "D")
    }

    func testEditorRanges() {
        XCTAssertEqual(AnswerKeyEditor.ranges([1, 2, 3, 7, 9, 10]), "1–3、7、9–10")
        XCTAssertEqual(AnswerKeyEditor.ranges([]), "")
    }
}
