import XCTest
@testable import WordStudy

final class TextCleanerTests: XCTestCase {
    func testJoinsWrappedLinesAndHyphenation() {
        let raw = """
        The quick brown fox jumped over the lazy dog and ran into the exam-
        ple forest where it found a small river that
        flowed quietly between the old trees.

        A second paragraph starts here.
        """
        let p = TextCleaner.paragraphs(raw)
        XCTAssertEqual(p.count, 2)
        XCTAssertTrue(p[0].contains("the example forest"))
        XCTAssertTrue(p[0].contains("river that flowed"))
        XCTAssertEqual(p[1], "A second paragraph starts here.")
    }

    func testShortLineEndingSentenceBreaksParagraph() {
        let raw = """
        This is a long line of text that fills most of the available width on the page.
        It ends here.
        Then a new paragraph begins with a capital letter and continues for a while longer.
        """
        let p = TextCleaner.paragraphs(raw)
        XCTAssertEqual(p.count, 2, "\(p)")
    }

    func testDropsPageNumbers() {
        XCTAssertTrue(TextCleaner.isPageNoise("12"))
        XCTAssertTrue(TextCleaner.isPageNoise("- 3 -"))
        XCTAssertTrue(TextCleaner.isPageNoise("第 3 页"))
        XCTAssertTrue(TextCleaner.isPageNoise("Page 2 of 10"))
        XCTAssertFalse(TextCleaner.isPageNoise("age"))
        XCTAssertFalse(TextCleaner.isPageNoise("2024 was a good year."))
        XCTAssertEqual(TextCleaner.paragraphs("Hello world.\n12\n"), ["Hello world."])
    }

    func testChineseLinesJoinWithoutSpace() {
        XCTAssertEqual(TextCleaner.paragraphs("我今天有点\n累了"), ["我今天有点累了"])
    }
}

final class MemoryGeneratorTests: XCTestCase {
    func testPromptModes() {
        let a = MemoryGenerator.messages(words: ["tired"], mode: .bilingual, lines: 4)
        XCTAssertTrue(a[1].content.contains("Write everything in English"))
        XCTAssertTrue(a[1].content.contains("4 lines"))
        let b = MemoryGenerator.messages(words: ["tired"], mode: .mixed, lines: 3)
        XCTAssertTrue(b[1].content.contains("我今天有点 tired"))
    }

    func testParse() throws {
        let reply = #"""
        ```json
        {"dialogues":[{"word":"tired","lines":[{"speaker":"A","text":"You look tired.","zh":"你看起来很累。"},{"speaker":"B","text":"","zh":""}]}],
         "story":{"title":"T","title_zh":"标题","paragraphs":[{"sentences":[{"en":"I was tired.","zh":"我很累。"}]}]}}
        ```
        """#
        let c = try MemoryGenerator.parse(reply)
        XCTAssertEqual(c.dialogues.count, 1)
        XCTAssertEqual(c.dialogues[0].lines.count, 1)
        XCTAssertEqual(c.story.titleZh, "标题")
        XCTAssertEqual(c.story.allSentences.first?.en, "I was tired.")
        XCTAssertThrowsError(try MemoryGenerator.parse("{}"))
    }

    func testMerge() {
        let s = ArticleContent(title: "A", titleZh: "", paragraphs: [.init(sentences: [.init(en: "x", zh: "")])])
        let m = MemoryGenerator.merge([
            MemoryContent(dialogues: [.init(word: "a", lines: [])], story: s),
            MemoryContent(dialogues: [.init(word: "b", lines: [])], story: s),
        ])
        XCTAssertEqual(m.dialogues.map(\.word), ["a", "b"])
        XCTAssertEqual(m.story.paragraphs.count, 2)
    }

    func testMixedTokensMatchEnglishTarget() {
        let t = ArticleGenerator.tokenize("我今天有点 tired，不想出门。", targets: ["tired"])
        XCTAssertEqual(t.compactMap(\.target), ["tired"])
        XCTAssertEqual(t.map(\.text).joined(), "我今天有点 tired，不想出门。")
    }
}

final class WordLinkTests: XCTestCase {
    func testBaseForm() {
        XCTAssertEqual(WordLink.baseForm("Studied"), "study")
        XCTAssertEqual(WordLink.baseForm("abandon,"), "abandon")
    }

    func testURLRoundTrip() {
        let u = WordLink.url("don't")!
        XCTAssertEqual(WordLink.word(from: u), "don't")
        XCTAssertNil(WordLink.word(from: URL(string: "https://example.com")!))
    }

    func testParagraphKeepsText() {
        let a = WordLink.paragraph("Hello, world!", marked: ["world"])
        XCTAssertEqual(String(a.characters), "Hello, world!")
    }
}
