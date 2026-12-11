import XCTest
@testable import WordStudy

final class LLMClientTests: XCTestCase {
    func testNormalizedBase() {
        XCTAssertEqual(LLMClient.normalizedBase("https://api.deepseek.com"), "https://api.deepseek.com/v1")
        XCTAssertEqual(LLMClient.normalizedBase("https://api.deepseek.com/"), "https://api.deepseek.com/v1")
        XCTAssertEqual(LLMClient.normalizedBase("https://api.deepseek.com/v1/"), "https://api.deepseek.com/v1")
        XCTAssertEqual(LLMClient.normalizedBase("https://x.com/v1/chat/completions"), "https://x.com/v1")
        XCTAssertEqual(LLMClient.normalizedBase("api.x.com/api/paas/v4"), "https://api.x.com/api/paas/v4")
        XCTAssertEqual(LLMClient.normalizedBase("  https://x.com/v1/models "), "https://x.com/v1")
    }

    func testExtractContentStripsThinking() throws {
        let json = #"{"choices":[{"message":{"role":"assistant","content":"<think>hmm</think>\n{\"a\":1}"}}]}"#
        XCTAssertEqual(try LLMClient.extractContent(Data(json.utf8)), #"{"a":1}"#)
    }

    func testExtractContentRejectsGarbage() {
        XCTAssertThrowsError(try LLMClient.extractContent(Data("not json".utf8)))
    }
}

final class ArticleGeneratorTests: XCTestCase {
    func testBatches() {
        let w = (1...45).map { "w\($0)" }
        let b = ArticleGenerator.batches(w, size: 20)
        XCTAssertEqual(b.map(\.count), [20, 20, 5])
        XCTAssertEqual(ArticleGenerator.batches([], size: 20).count, 0)
    }

    func testParseFencedJSON() throws {
        let reply = """
        Here you go:
        ```json
        {"title": "A Day", "title_zh": "一天", "paragraphs": [
          {"sentences": [{"en": "I was tired.", "zh": "我很累。"}, {"en": "  ", "zh": "空"}]},
          {"sentences": []}
        ]}
        ```
        """
        let c = try ArticleGenerator.parse(reply)
        XCTAssertEqual(c.title, "A Day")
        XCTAssertEqual(c.titleZh, "一天")
        XCTAssertEqual(c.paragraphs.count, 1)
        XCTAssertEqual(c.paragraphs[0].sentences, [.init(en: "I was tired.", zh: "我很累。")])
    }

    func testParseFailureThrows() {
        XCTAssertThrowsError(try ArticleGenerator.parse("Sorry, I cannot help."))
        XCTAssertThrowsError(try ArticleGenerator.parse(#"{"title":"x","paragraphs":[]}"#))
    }

    func testPromptListsAllWords() {
        let m = ArticleGenerator.messages(words: ["abandon", "tired"])
        XCTAssertEqual(m.count, 2)
        XCTAssertTrue(m[1].content.contains("abandon, tired"))
    }

    func testTokenizeMatchesInflections() {
        let tokens = ArticleGenerator.tokenize("She abandoned the plan and studied hard.", targets: ["abandon", "study"])
        XCTAssertEqual(tokens.map(\.text).joined(), "She abandoned the plan and studied hard.")
        XCTAssertEqual(tokens.compactMap(\.target), ["abandon", "study"])
    }

    func testSentencesAndMissing() {
        let c = ArticleContent(title: "", titleZh: "", paragraphs: [
            .init(sentences: [.init(en: "He felt tired.", zh: "他觉得累。"), .init(en: "Nothing here.", zh: "")]),
        ])
        let map = ArticleGenerator.sentences(for: ["tired", "abandon"], in: c)
        XCTAssertEqual(map["tired"]?.count, 1)
        XCTAssertNil(map["abandon"])
        XCTAssertEqual(ArticleGenerator.missing(["tired", "abandon"], in: c), ["abandon"])
    }
}

final class SensePickerTests: XCTestCase {
    func testSplitPos() {
        XCTAssertEqual(SensePicker.splitPos("vt. 放弃, 抛弃").0, "vt")
        XCTAssertEqual(SensePicker.splitPos("vt. 放弃, 抛弃").1, "放弃, 抛弃")
        XCTAssertEqual(SensePicker.splitPos("放弃").0, "")
    }

    func testSpringUncommonSkipsSpringSeason() throws {
        let e = try XCTUnwrap(DictionaryStore.shared.entry("spring"))
        let first = try XCTUnwrap(SensePicker.candidates(e).first)
        XCTAssertTrue(first.meaning.contains("春"))
        let u = SensePicker.uncommonCandidates(e).map(\.meaning)
        XCTAssertFalse(u.isEmpty)
        XCTAssertFalse(u.contains { $0.contains("春") }, "近义的「春季」「春天的」不算不常见释义：\(u)")
        XCTAssertTrue(u.contains("弹簧") || u.contains("泉水"))
        XCTAssertFalse(u.contains { $0.contains("人名") || $0.contains("[") })
    }

    func testPickCommonReturnsFirst() throws {
        let e = try XCTUnwrap(DictionaryStore.shared.entry("bank"))
        var rng = SystemRandomNumberGenerator()
        XCTAssertEqual(SensePicker.pick(e, uncommon: false, using: &rng)?.meaning, "银行")
        for _ in 0..<20 {
            let m = SensePicker.pick(e, uncommon: true, using: &rng)?.meaning ?? ""
            XCTAssertFalse(m.contains("银行"), m)
        }
    }

    func testPromptCarriesSense() {
        let m = ArticleGenerator.messages(words: ["spring", "tired"], senses: ["spring": "n. 弹簧"])
        XCTAssertTrue(m[1].content.contains("- spring (n. 弹簧)"))
        XCTAssertTrue(m[1].content.contains("- tired\n"), "没指定释义的词不带括号")
        XCTAssertTrue(m[1].content.contains("exactly that sense"))
    }
}
