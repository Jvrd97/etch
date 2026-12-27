// [review:need-review] PHASE-03/329
// summary: tests for the shared microphone button over a faked recognizer (`FakeSpeech`, also used by the chat and day-summary tests) — words land in the owner's text once, a refusal names the way into iOS Settings, a call or the background keeps what was said, and handing the text over at once drops the recognizer's late word
import XCTest
@testable import HabitTracker

/// A recognizer the test drives by hand: `emit` is the engine hearing words, `stop` ends the stream
/// the way the real one does after its last result.
final class FakeSpeech: SpeechDictating {
    var access: SpeechAccess = .granted
    var startError: Error?
    var onLevel: ((Double) -> Void)?
    private(set) var startCount = 0
    private(set) var stopCount = 0
    private(set) var vocabulary: [String] = []
    /// While set, `stop()` leaves the stream open: the recognizer's last phrase "has not landed"
    /// until the test calls `landFinalPhrase`.
    var holdsFinalPhrase = false
    private var continuation: AsyncThrowingStream<String, Error>.Continuation?

    /// While set, the permission prompt "is up" until the test calls `answerPrompt()`.
    var holdsPrompt = false
    private var prompt: CheckedContinuation<Void, Never>?

    func requestAccess() async -> SpeechAccess {
        if holdsPrompt {
            await withCheckedContinuation { prompt = $0 }
        }
        return access
    }

    var promptIsUp: Bool { prompt != nil }

    func answerPrompt() {
        prompt?.resume()
        prompt = nil
    }

    func start(vocabulary: [String]) throws -> AsyncThrowingStream<String, Error> {
        startCount += 1
        self.vocabulary = vocabulary
        if let startError { throw startError }
        return AsyncThrowingStream { self.continuation = $0 }
    }

    func stop() {
        stopCount += 1
        if !holdsFinalPhrase { continuation?.finish() }
    }

    func landFinalPhrase(_ text: String) {
        continuation?.yield(text)
        continuation?.finish()
    }

    func emit(_ text: String) { continuation?.yield(text) }
    func fail(_ error: Error) { continuation?.finish(throwing: error) }
}

@MainActor
final class DictationTests: XCTestCase {
    private var speech: FakeSpeech!
    private var dictation: Dictation!
    private var landed: [String] = []

    override func setUp() async throws {
        speech = FakeSpeech()
        landed = []
        dictation = Dictation(speech: speech, vocabulary: { ["Отжимания"] })
        dictation.onPhrase = { [unowned self] in self.landed.append($0) }
    }

    func testAPhraseLandsOnceWhenTheDictationEnds() async {
        await dictation.start()
        speech.emit("съел")
        speech.emit("съел борщ")
        await waitUntil { dictation.interim == "съел борщ" }
        XCTAssertTrue(landed.isEmpty, "a forming phrase is not in the text yet")

        dictation.stop()
        await dictation.finished()

        XCTAssertEqual(landed, ["съел борщ"])
        XCTAssertFalse(dictation.isLive)
        XCTAssertEqual(speech.vocabulary, ["Отжимания"])
    }

    func testARefusalLeadsToSettingsAndAnAbsentRecognizerDoesNot() async {
        for (access, leads) in [(SpeechAccess.speechDenied, true), (.microphoneDenied, true), (.unavailable, false)] {
            speech.access = access
            await dictation.start()
            XCTAssertEqual(dictation.problem?.opensSettings, leads, "\(access)")
            XCTAssertFalse(dictation.isListening)
        }
        speech.access = .granted
        await dictation.start()
        XCTAssertNil(dictation.problem, "the old reason goes when the microphone works")
    }

    func testTheLiveTextStaysUntilTheLastPhraseLands() async {
        speech.holdsFinalPhrase = true
        await dictation.start()
        speech.emit("съел")
        await waitUntil { dictation.interim == "съел" }
        dictation.stop()

        XCTAssertFalse(dictation.isListening)
        XCTAssertTrue(dictation.isLive)
        speech.landFinalPhrase("съел борщ")
        await dictation.finished()
        XCTAssertEqual(landed, ["съел борщ"])
        XCTAssertFalse(dictation.isLive)
    }

    func testHandingTheTextOverAtOnceDropsTheLateWord() async {
        speech.holdsFinalPhrase = true
        await dictation.start()
        speech.emit("съел борщ")
        await waitUntil { dictation.interim == "съел борщ" }

        dictation.commitNow()
        XCTAssertEqual(landed, ["съел борщ"], "what was on screen is in the text at once")
        speech.landFinalPhrase("съел борща")
        await dictation.finished()

        XCTAssertEqual(landed, ["съел борщ"])
        XCTAssertFalse(dictation.isLive)
    }

    func testSpeakingAgainAfterHandingOverWorks() async {
        await dictation.start()
        speech.emit("раз")
        await waitUntil { dictation.interim == "раз" }
        dictation.commitNow()

        await dictation.start()
        speech.emit("два")
        await waitUntil { dictation.interim == "два" }
        XCTAssertTrue(dictation.isListening)
        dictation.stop()
        await dictation.finished()

        XCTAssertEqual(landed, ["раз", "два"])
    }

    func testACallAndTheBackgroundKeepWhatWasSaid() async {
        await dictation.start()
        speech.emit("съел борщ")
        speech.fail(SpeechDictationError.interrupted)
        await dictation.finished()
        XCTAssertEqual(landed, ["съел борщ"])
        XCTAssertEqual(dictation.problem, Dictation.interrupted)

        await dictation.start()
        speech.emit("отжался")
        dictation.stopForBackground()
        await dictation.finished()
        XCTAssertEqual(landed, ["съел борщ", "отжался"])
        XCTAssertEqual(dictation.problem, Dictation.leftForeground)
    }

    func testTheLevelReachesTheMeterAndGoesWithTheDictation() async {
        await dictation.start()
        speech.onLevel?(0.6)
        XCTAssertEqual(dictation.meter.level, 0.6)
        dictation.stop()
        XCTAssertEqual(dictation.meter.level, 0)
    }
}
