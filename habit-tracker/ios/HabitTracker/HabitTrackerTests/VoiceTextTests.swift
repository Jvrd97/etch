// [review:need-review] PHASE-03/329
// summary: tests for the pure parts of the voice layer — joining phrases, words kept when the recognizer starts over and not doubled when it rewrites them (numbers as digits, words written together), a number said in words and not lost before an unsignalled new phrase, the loudness scale and its bars, and the vocabulary taken from the cached categories
import AVFoundation
import XCTest
@testable import HabitTracker

final class VoiceTextTests: XCTestCase {
    func testAPhraseIsJoinedWithOneGap() {
        XCTAssertEqual(VoiceText.join("", "съел борщ"), "съел борщ")
        XCTAssertEqual(VoiceText.join("Утром бегал.", " съел борщ "), "Утром бегал. съел борщ")
        XCTAssertEqual(VoiceText.join("Утром бегал. ", "съел борщ"), "Утром бегал. съел борщ")
        XCTAssertEqual(VoiceText.join("Список:\n", "борщ"), "Список:\nборщ")
        XCTAssertEqual(VoiceText.join("Утром бегал.", "  "), "Утром бегал.")
    }

    func testTheLiveTextReadsExactlyAsTheFinishedOne() {
        for (text, phrase) in [("", "съел"), ("Утром бегал.", "съел"), ("Утром ", "съел"), ("Утром", "")] {
            XCTAssertEqual(
                String(VoiceText.live(text, forming: phrase).characters), VoiceText.join(text, phrase)
            )
        }
    }

    func testTheFormingPartIsQuieterThanTheWrittenOne() {
        let runs = Array(VoiceText.live("Утром", forming: "съел").runs)
        XCTAssertEqual(runs.count, 2)
        XCTAssertNotEqual(runs[0].foregroundColor, runs[1].foregroundColor)
    }

    // MARK: - Words across chunks

    private func heard(_ phrases: [String]) -> String {
        var transcript = SpeechTranscript()
        for phrase in phrases { transcript.hear(phrase) }
        return transcript.text
    }

    func testAPhraseBeingRewrittenReplacesItself() {
        XCTAssertEqual(heard(["съел", "съел борщ", "съел борща", "Съел борща и котлету"]), "Съел борща и котлету")
        XCTAssertEqual(heard(["Бор", "Борщ", "Борщ съел"]), "Борщ съел")
    }

    func testAPhraseThatStartsOverAfterAPauseKeepsTheWordsBefore() {
        XCTAssertEqual(
            heard(["Утром пробежал пять километров", "Потом", "Потом съел борщ"]),
            "Утром пробежал пять километров Потом съел борщ"
        )
    }

    func testAClosedUtteranceIsKeptEvenWhenTheNextBeginsWithTheSameWord() {
        var transcript = SpeechTranscript()
        transcript.hear("Съел борщ.", endsUtterance: true)
        transcript.hear("Съел")
        transcript.hear("Съел котлету")
        XCTAssertEqual(transcript.text, "Съел борщ. Съел котлету")
    }

    func testAClosedUtteranceThatOnlyGrowsIsNotDoubled() {
        var transcript = SpeechTranscript()
        transcript.hear("Съел борщ.", endsUtterance: true)
        transcript.hear("Съел борщ. И котлету.", endsUtterance: true)
        XCTAssertEqual(transcript.text, "Съел борщ. И котлету.")
    }

    private func heardAfterClosed(_ closed: String, _ next: [String]) -> String {
        var transcript = SpeechTranscript()
        transcript.hear(closed, endsUtterance: true)
        for phrase in next { transcript.hear(phrase) }
        return transcript.text
    }

    func testNumbersRewrittenAsDigitsAreNotSaidTwice() {
        for (words, digits) in [
            ("двадцать пять отжиманий", "25 отжиманий"),
            ("Сто двадцать пять", "125 приседаний"),
            ("две тысячи пятьсот шагов", "2500 шагов и сон"),
            ("две тысячи пятьсот шагов", "2 500 шагов"),
            ("около двадцати минут", "около 20 минут бега"),
            ("трёх подходов", "3 подходов"),
            ("прошёл пять тысяч шагов", "Прошел 5 тысяч шагов"),
            ("пять тысяч двести", "5200"),
            ("съел один, два, три", "Съел 1, 2, 3 и ещё"),
        ] {
            XCTAssertEqual(heardAfterClosed(words, [digits]), digits)
        }
        XCTAssertEqual(heard(["двадцать пять", "25", "25 отжиманий"]), "25 отжиманий")
        XCTAssertEqual(heardAfterClosed("двадцать", ["двадцать пять отжиманий"]), "двадцать пять отжиманий")
    }

    func testWordsWrittenTogetherAreNotSaidTwice() {
        XCTAssertEqual(heard(["пол часа", "полчаса", "полчаса бега"]), "полчаса бега")
        XCTAssertEqual(heardAfterClosed("Не смотря", ["несмотря на дождь"]), "несмотря на дождь")
        XCTAssertEqual(heardAfterClosed("Он", ["Она пришла"]), "Он Она пришла")
    }

    func testDifferentNumbersAreDifferentWords() {
        XCTAssertEqual(heardAfterClosed("двадцать пять отжиманий", ["20 отжиманий"]), "двадцать пять отжиманий 20 отжиманий")
        XCTAssertEqual(heardAfterClosed("пять", ["пятнадцать минут"]), "пять пятнадцать минут")
    }

    func testAPhraseWithTheSameFirstWordNeverErasesTheClosedOne() {
        for next in ["Съел котлету и", "Съел котлету", "Съел борщевик", "Съел", "Съел и борщ, и котлету"] {
            XCTAssertEqual(heardAfterClosed("Съел борщ.", [next]), "Съел борщ. \(next)")
        }
    }

    func testAPhraseThatStartsOverWithTheSameWordKeepsTheWordsBefore() {
        XCTAssertEqual(
            heard(["Съел борщ и котлету", "Съел", "Съел суп"]), "Съел борщ и котлету Съел суп"
        )
    }

    func testANumberInWordsIsNotLostWhenTheNextPhraseBeginsWithoutASignal() {
        for (number, next) in [
            ("сто двадцать пять", ["Отжался"]),
            ("двадцать пять", ["Потом", "Потом съел", "Потом съел борщ"]),
            ("две тысячи пятьсот", ["Шагов"]),
        ] {
            XCTAssertEqual(heard([number] + next), "\(number) \(next.last ?? "")")
        }
    }

    func testANumberThatGrowsIntoDigitsIsNotSaidTwice() {
        for (words, digits) in [
            ("сто двадцать", "125"), ("две тысячи", "2500"), ("две тысячи пятьсот", "2520"), ("сто двадцать пять", "125 приседаний"),
        ] {
            XCTAssertEqual(heard([words, digits]), digits)
        }
    }

    func testAnEmptyResultErasesNothing() {
        XCTAssertEqual(heard(["съел борщ", ""]), "съел борщ")
    }
}

@MainActor
final class VoiceLevelTests: XCTestCase {
    static func buffer(amplitude: Float) throws -> AVAudioPCMBuffer {
        let format = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: 16_000, channels: 1))
        let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 1024))
        buffer.frameLength = 1024
        let samples = try XCTUnwrap(buffer.floatChannelData?[0])
        for index in 0..<1024 { samples[index] = index.isMultiple(of: 2) ? amplitude : -amplitude }
        return buffer
    }

    func testTheLevelStaysBetweenSilenceAndFull() throws {
        XCTAssertEqual(VoiceLevel.level(of: try Self.buffer(amplitude: 0)), 0)
        XCTAssertEqual(VoiceLevel.level(of: try Self.buffer(amplitude: 1)), 1)
        XCTAssertEqual(VoiceLevel.level(rms: 0.000_01), 0)
        let quiet = VoiceLevel.level(of: try Self.buffer(amplitude: 0.02))
        let loud = VoiceLevel.level(of: try Self.buffer(amplitude: 0.1))
        XCTAssertGreaterThan(quiet, 0)
        XCTAssertGreaterThan(loud, quiet)
        XCTAssertLessThan(loud, 1)
    }

    func testTheMeterRisesAtOnceAndFallsSlowly() {
        let meter = VoiceMeter()
        meter.take(0.8)
        XCTAssertEqual(meter.level, 0.8)
        meter.take(0)
        XCTAssertGreaterThan(meter.level, 0.4)
        meter.reset()
        XCTAssertEqual(meter.level, 0)
    }

    func testBarsAreVisibleInSilenceAndNeverLeaveTheRow() {
        XCTAssertTrue(VoiceLevelBars.fractions(level: 0).allSatisfy { $0 > 0 && $0 < 0.3 })
        XCTAssertTrue(VoiceLevelBars.fractions(level: 7).allSatisfy { $0 <= 1 })
        XCTAssertEqual(VoiceLevelBars.fractions(level: 1).max(), 1)
    }
}

@MainActor
final class SpeechVocabularyTests: XCTestCase {
    private func category(_ id: Int, _ name: String, fields: [String]) -> CategoryDTO {
        CategoryDTO(
            id: id, name: name, icon: nil, color: nil, displayMode: "form", isActive: true,
            fields: fields.enumerated().map {
                FieldDTO(
                    id: id * 100 + $0.offset, name: $0.element, fieldType: .number, isRequired: false,
                    defaultValue: nil, options: nil, order: $0.offset
                )
            }
        )
    }

    func testCategoriesComeBeforeFieldsWithoutRepeatsOrBlanks() {
        let phrases = SpeechVocabulary.phrases(of: [
            category(1, "Отжимания", fields: ["Повторы", " "]), category(2, "Сон", fields: ["повторы", "Часы"]),
        ])
        XCTAssertEqual(phrases, ["Отжимания", "Сон", "Повторы", "Часы"])
    }

    func testNoMoreThanAHundredPhrases() {
        let many = (0..<80).map { category($0, "Привычка \($0)", fields: ["Поле \($0)"]) }
        let phrases = SpeechVocabulary.phrases(of: many)
        XCTAssertEqual(phrases.count, SpeechVocabulary.limit)
        XCTAssertEqual(phrases.first, "Привычка 0")
    }

    func testTheWordsComeFromTheSnapshotTodayKeeps() {
        let store = InMemoryCacheStore()
        XCTAssertEqual(SpeechVocabulary.cached(in: store), [], "no snapshot yet: the recognizer works without words")
        store.save(
            TodaySnapshot(categories: [category(1, "Отжимания", fields: ["Повторы"])], entries: [], streaks: [:]),
            forKey: TodayViewModel.cacheKey, updatedAt: Date()
        )
        XCTAssertEqual(SpeechVocabulary.cached(in: store), ["Отжимания", "Повторы"])
    }
}
