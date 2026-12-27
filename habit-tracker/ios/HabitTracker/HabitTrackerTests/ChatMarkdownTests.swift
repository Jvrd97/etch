// [review:need-review] PHASE-03/329
// summary: tests for the Markdown of an answer — every kind of block, inline marks, links that only lead to the web, products of numbers, and an answer cut at each character: no raw marks on screen, no block that appears and goes away, a code block that shows its text as it is
import XCTest
@testable import HabitTracker

final class ChatMarkdownTests: XCTestCase {
    private let answer = """
    # Неделя
    Сон в норме, **шагов меньше**.
    Вторая строка.

    ## Что сделать
    - Лечь до *23:00*
    - Пройти `10 000` шагов
      - утром
      - вечером
    1. Разминка
    2) Присед 3 * 5

    ```swift
    let a = 2 ** 3

    - не список
    ```
    ---
    ***Важно***: __не пропускай__ сон, _спи_ ~~мало~~ больше, ***кофе** утром*.
    Готово: [график](https://example.com/a).
    """

    func testEveryKindOfBlock() {
        XCTAssertEqual(ChatMarkdown.blocks(of: answer), [
            .heading(level: 1, text: "Неделя"),
            .paragraph("Сон в норме, **шагов меньше**.\nВторая строка."),
            .heading(level: 2, text: "Что сделать"),
            .bullet(depth: 0, text: "Лечь до *23:00*"),
            .bullet(depth: 0, text: "Пройти `10 000` шагов"),
            .bullet(depth: 1, text: "утром"),
            .bullet(depth: 1, text: "вечером"),
            .numbered(depth: 0, number: "1", text: "Разминка"),
            .numbered(depth: 0, number: "2", text: "Присед 3 * 5"),
            .code("let a = 2 ** 3\n\n- не список"),
            .paragraph(
                "***Важно***: __не пропускай__ сон, _спи_ ~~мало~~ больше, ***кофе** утром*.\n"
                    + "Готово: [график](https://example.com/a)."
            ),
        ])
    }

    func testPlainTextIsLeftAlone() {
        XCTAssertEqual(ChatMarkdown.blocks(of: "Просто текст"), [.paragraph("Просто текст")])
        XCTAssertEqual(ChatMarkdown.blocks(of: "#хештег и -5 градусов"), [.paragraph("#хештег и -5 градусов")])
        XCTAssertEqual(ChatMarkdown.blocks(of: "2026 год"), [.paragraph("2026 год")])
        XCTAssertEqual(ChatMarkdown.blocks(of: " \n\n"), [])
        XCTAssertEqual(ChatMarkdown.blocks(of: ""), [])
    }

    func testAnIndentedLineContinuesItsListItem() {
        XCTAssertEqual(
            ChatMarkdown.blocks(of: "- Присед\n  три подхода\nИтог"),
            [.bullet(depth: 0, text: "Присед\nтри подхода"), .paragraph("Итог")]
        )
    }

    func testACodeBlockKeepsItsIndentAndNeverSwallowsTheMarksInside() {
        XCTAssertEqual(
            ChatMarkdown.blocks(of: "  ```\n  if a {\n      b\n  }\n  ```\nтекст"),
            [.code("if a {\n    b\n}"), .paragraph("текст")]
        )
        XCTAssertEqual(ChatMarkdown.blocks(of: "```\nбез конца\n# не заголовок"), [.code("без конца\n# не заголовок")])
    }

    func testBoldTextLosesItsMarks() {
        XCTAssertEqual(String(ChatMarkdown.inline("шагов **меньше** и `код`").characters), "шагов меньше и код")
    }

    func testOnlyWebLinksCanBeOpened() {
        let text = "[сайт](https://a.b) [старый](HTTP://a.b) [звонок](tel:112) [смс](sms:1) [своё](habit://x) [путь](/x) <mailto:a@b.c>"
        let shown = ChatMarkdown.inline(text)
        XCTAssertEqual(shown.runs.compactMap(\.link).map(\.absoluteString), ["https://a.b", "HTTP://a.b"])
        XCTAssertEqual(String(shown.characters), "сайт старый звонок смс своё путь mailto:a@b.c", "the words stay")
    }

    func testAProductKeepsItsNumbersApart() {
        XCTAssertEqual(String(ChatMarkdown.inline("**Присед** 100*5*3, `2*3*4`").characters), "Присед 100*5*3, 2*3*4")
        for length in 1..."100*5*3 кг".count {
            let shown = String(ChatMarkdown.inline(ChatMarkdown.completingInline(String("100*5*3 кг".prefix(length)))).characters)
            XCTAssertTrue("100*5*3 кг".hasPrefix(shown), shown)
        }
    }

    func testTheSpokenTextHasNoMarks() {
        XCTAssertEqual(
            ChatMarkdown.plainText(of: "## Сон\n1. **Лечь** до `23:00`\n- ещё\n```\nlet a\n```"),
            "Сон\n1. Лечь до 23:00\nещё\nlet a"
        )
    }

    // MARK: - An answer still arriving

    private func text(of block: ChatMarkdown.Block) -> String {
        switch block {
        case .heading(_, let text), .paragraph(let text), .bullet(_, let text), .numbered(_, _, let text):
            return String(ChatMarkdown.inline(text).characters)
        case .code: return ""
        }
    }

    func testCutAtAnyCharacterItShowsNoRawMarks() {
        for length in 0...answer.count {
            let part = String(answer.prefix(length))
            for block in ChatMarkdown.blocks(of: part, isComplete: false) {
                let shown = text(of: block)
                for mark in ["*", "`", "](", "# ", "_", "~"] where !shown.contains("Присед 3 *") {
                    XCTAssertFalse(shown.contains(mark), "«\(mark)» in «\(shown)» after \(length) characters")
                }
                XCTAssertFalse(shown.hasPrefix("#") || shown.hasPrefix("- "), "«\(shown)» after \(length) characters")
            }
        }
    }

    func testCutAtAnyCharacterABlockThatAppearedStays() {
        var count = 0
        for length in 0...answer.count {
            let blocks = ChatMarkdown.blocks(of: String(answer.prefix(length)), isComplete: false)
            XCTAssertGreaterThanOrEqual(blocks.count, count, "a block went away after \(length) characters")
            count = blocks.count
        }
    }

    func testACodeBlockCutAtAnyCharacterShowsItsOwnTextAndNothingElse() {
        let code = "let a = **b\n# __не заголовок\n\n- `~~x *"
        let source = "```swift\n" + code + "\n```\nДальше"
        for length in "```swift\n".count...source.count {
            let blocks = ChatMarkdown.blocks(of: String(source.prefix(length)), isComplete: false)
            guard case .code(let shown)? = blocks.first else { return XCTFail("no code after \(length) characters") }
            XCTAssertTrue(code.hasPrefix(shown), "«\(shown)» after \(length) characters")
            XCTAssertGreaterThanOrEqual(shown.count, min(length - 11, code.count), "words held back after \(length)")
        }
    }

    func testTheUnfinishedTailIsClosedOrHeldBack() {
        XCTAssertEqual(ChatMarkdown.completingInline("шагов **мень"), "шагов **мень**")
        XCTAssertEqual(ChatMarkdown.completingInline("шагов **"), "шагов ")
        XCTAssertEqual(ChatMarkdown.completingInline("**шагов *мень"), "**шагов *мень***")
        XCTAssertEqual(ChatMarkdown.completingInline("`a ** b"), "`a ** b`")
        XCTAssertEqual(ChatMarkdown.completingInline("3 * 5"), "3 * 5")
        XCTAssertEqual(ChatMarkdown.completingInline("см. [график](https://exa"), "см. график")
        XCTAssertEqual(ChatMarkdown.completingInline("**готово**"), "**готово**")
        XCTAssertEqual(ChatMarkdown.completingInline("***очень ва"), "***очень ва***")
        XCTAssertEqual(ChatMarkdown.completingInline("***очень важно** и"), "***очень важно** и*")
        XCTAssertEqual(ChatMarkdown.completingInline("***готово*** дальше"), "***готово*** дальше")
        XCTAssertEqual(ChatMarkdown.completingInline("**почти*"), "**почти**")
        XCTAssertEqual(ChatMarkdown.completingInline("**3**5 и 2**3"), "**3**5 и 2**3")
        XCTAssertEqual(ChatMarkdown.completingInline("__не за"), "__не за__")
        XCTAssertEqual(ChatMarkdown.completingInline("~~ста"), "~~ста~~")
        XCTAssertEqual(ChatMarkdown.completingInline("~~старое~"), "~~старое~~")
        XCTAssertEqual(ChatMarkdown.completingInline("snake_case и ~5 км"), "snake_case и ~5 км")
        XCTAssertEqual(ChatMarkdown.completingInline("\\*не курсив"), "\\*не курсив")
    }

    func testALongAnswerIsReadFastEnoughForEveryPiece() {
        let long = String(repeating: answer + "\n", count: 60)
        let started = ContinuousClock.now
        for _ in 0..<10 { _ = ChatMarkdown.blocks(of: long, isComplete: false) }
        // Far above the real cost: it only catches a reading that grows faster than the text.
        XCTAssertLessThan(ContinuousClock.now - started, .seconds(2))
    }
}
