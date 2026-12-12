import XCTest
@testable import WordStudy

final class WordFrequencyTests: XCTestCase {
    func testTokens() {
        XCTAssertEqual(WordFrequency.tokens("Don’t stop. It's well-known, I said; U.S. 2024!"),
                       ["do", "stop", "it", "well", "known", "said"])
        XCTAssertEqual(WordFrequency.tokens("won't can't isn't"), ["will", "can", "is"])
        XCTAssertEqual(WordFrequency.tokens("中文 夹杂 English 单词"), ["english"])
    }

    func testCountMerged() {
        let lemmas = ["studies": "study", "studied": "study", "went": "go"]
        let r = WordFrequency.count(["She studies. He studied", "They went to study"], merge: true) { lemmas[$0] }
        XCTAssertEqual(r.totalTokens, 8)
        let study = r.items.first { $0.word == "study" }
        XCTAssertEqual(study?.count, 3)
        XCTAssertEqual(study?.forms, ["studies": 1, "studied": 1, "study": 1])
        XCTAssertEqual(r.items.first { $0.word == "go" }?.formsText, "went×1")
        XCTAssertEqual(r.items.first { $0.word == "she" }?.formsText, "")
    }

    func testCountUnmerged() {
        let r = WordFrequency.count(["studies studied studies"], merge: false) { _ in "study" }
        XCTAssertEqual(r.items.count, 2)
        XCTAssertEqual(r.items.first { $0.word == "studies" }?.count, 2)
    }

    func testSorting() {
        let r = WordFrequency.count(["beta alpha beta gamma beta alpha"], merge: false) { _ in nil }
        XCTAssertEqual(WordFrequency.sorted(r.items, by: .count).map(\.word), ["beta", "alpha", "gamma"])
        XCTAssertEqual(WordFrequency.sorted(r.items, by: .appearance).map(\.word), ["beta", "alpha", "gamma"])
        XCTAssertEqual(WordFrequency.sorted(r.items, by: .alphabet).map(\.word), ["alpha", "beta", "gamma"])
    }

    func testFunctionWords() {
        XCTAssertTrue(WordFrequency.functionWords.contains("the"))
        XCTAssertTrue(WordFrequency.functionWords.contains("themselves"))
        XCTAssertFalse(WordFrequency.functionWords.contains("study"))
    }

    func testCSV() {
        let item = WordFrequency.Item(word: "bank", count: 2, forms: ["banks": 2], first: 0)
        let csv = WordFrequency.csv([(item: item, meaning: "n. 银行，岸, \"堤\"", tags: "四级")])
        XCTAssertTrue(csv.hasPrefix("\u{FEFF}单词,次数"))
        XCTAssertTrue(csv.contains("bank,2,banks×2,\"n. 银行，岸, \"\"堤\"\"\",四级"))
    }
}
