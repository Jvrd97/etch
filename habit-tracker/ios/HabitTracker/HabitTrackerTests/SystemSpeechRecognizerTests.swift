// [review:need-review] PHASE-01/213, PHASE-03/227, PHASE-03/230, PHASE-03/329
// summary: tests for SystemSpeechRecognizer over faked microphone, audio session and recognition backend — a restart after the system stopped the engine never installs a second tap, stop and failures release the session, a call or a route change ends the stream with .interrupted, results flow and an error after stop is not reported
// summary: PHASE-03/329 — a chunk that ends on its own is followed by the next one with every word kept and the microphone untouched, the words of the person and punctuation are asked for in every chunk, the loudness reaches the screen only while listening
import AVFoundation
import Speech
import XCTest
@testable import HabitTracker

@MainActor
private final class FakeAudioInput: AudioInput {
    private(set) var tapInstalled = false
    private(set) var installs = 0
    private(set) var onBuffer: (@Sendable (AVAudioPCMBuffer) -> Void)?
    /// A second tap on the same bus traps in the real engine; here it is only counted.
    private(set) var installsOverATap = 0
    var isRunning = false
    var startError: Error?
    /// Stands for the `AVAudioEngine`: only its own configuration changes may end the stream.
    let configurationChangeSource: AnyObject? = NSObject()

    func installTap(_ onBuffer: @escaping @Sendable (AVAudioPCMBuffer) -> Void) {
        if tapInstalled { installsOverATap += 1 }
        tapInstalled = true
        installs += 1
        self.onBuffer = onBuffer
    }

    func removeTap() { tapInstalled = false }

    func start() throws {
        if let startError { throw startError }
        isRunning = true
    }

    func stop() { isRunning = false }

    /// A call or a route change: the engine stops and the tap stays.
    func systemStopsEngine() { isRunning = false }
}

@MainActor
private final class FakeAudioSession: AudioSessionControlling {
    private(set) var activations = 0
    private(set) var deactivations = 0
    func activate() throws { activations += 1 }
    func deactivate() { deactivations += 1 }
}

private final class FakeBackend: RecognitionBackend, @unchecked Sendable {
    var isAvailable = true
    var supportsOnDevice = true
    private(set) var requests: [SFSpeechAudioBufferRecognitionRequest] = []
    private var handlers: [@Sendable (RecognitionUpdate) -> Void] = []
    private(set) var cancels = 0

    func startTask(
        request: SFSpeechAudioBufferRecognitionRequest,
        handler: @escaping @Sendable (RecognitionUpdate) -> Void
    ) -> @Sendable () -> Void {
        requests.append(request)
        handlers.append(handler)
        return { [unowned self] in cancels += 1 }
    }

    /// From the running chunk, or from the chunk numbered `chunk`.
    func emit(
        _ text: String?, endsUtterance: Bool = false, final: Bool = false, error: Error? = nil, chunk: Int? = nil
    ) {
        handlers[chunk ?? handlers.count - 1](
            RecognitionUpdate(text: text, endsUtterance: endsUtterance, isFinal: final, error: error)
        )
    }
}

@MainActor
final class SystemSpeechRecognizerTests: XCTestCase {
    private struct Boom: Error {}

    private struct Rig {
        let recognizer: SystemSpeechRecognizer
        fileprivate let input: FakeAudioInput
        fileprivate let session: FakeAudioSession
        fileprivate let backend: FakeBackend
        fileprivate let clock: FakeClock
        let notifications: NotificationCenter
    }

    fileprivate final class FakeClock {
        var now = ContinuousClock.now
    }

    private func makeRig() -> Rig {
        let input = FakeAudioInput()
        let session = FakeAudioSession()
        let backend = FakeBackend()
        let notifications = NotificationCenter()
        let clock = FakeClock()
        let recognizer = SystemSpeechRecognizer(
            backend: backend, input: input, session: session, notifications: notifications, now: { clock.now }
        )
        return Rig(
            recognizer: recognizer, input: input, session: session, backend: backend, clock: clock,
            notifications: notifications
        )
    }

    /// Lets every result already sent reach the main actor.
    private func settle() async {
        await withCheckedContinuation { done in DispatchQueue.main.async { done.resume() } }
    }

    private func collect(_ stream: AsyncThrowingStream<String, Error>) async -> (phrases: [String], error: Error?) {
        var phrases: [String] = []
        do {
            for try await phrase in stream { phrases.append(phrase) }
            return (phrases, nil)
        } catch {
            return (phrases, error)
        }
    }

    func testRestartAfterTheSystemStoppedTheEngineDoesNotInstallASecondTap() throws {
        let rig = makeRig()
        _ = try rig.recognizer.start(vocabulary: [])
        rig.input.systemStopsEngine()

        _ = try rig.recognizer.start(vocabulary: [])

        XCTAssertEqual(rig.input.installs, 2)
        XCTAssertEqual(rig.input.installsOverATap, 0)
        XCTAssertTrue(rig.input.tapInstalled)
        XCTAssertTrue(rig.input.isRunning)
    }

    func testStopRemovesTheTapAndReleasesTheAudioSessionAtOnce() throws {
        let rig = makeRig()
        _ = try rig.recognizer.start(vocabulary: [])
        let before = rig.session.deactivations

        rig.recognizer.stop()

        XCTAssertEqual(rig.session.deactivations, before + 1)
        XCTAssertFalse(rig.input.tapInstalled)
        XCTAssertFalse(rig.input.isRunning)
    }

    func testAnEngineThatFailsToStartLeavesNothingBehind() {
        let rig = makeRig()
        rig.input.startError = Boom()
        XCTAssertThrowsError(try rig.recognizer.start(vocabulary: []))
        XCTAssertFalse(rig.input.tapInstalled)
        XCTAssertGreaterThanOrEqual(rig.session.deactivations, 1)
        XCTAssertEqual(rig.session.activations, 1)
    }

    func testAMissingRecognizerIsReportedAsUnavailable() {
        let recognizer = SystemSpeechRecognizer(
            backend: nil, input: FakeAudioInput(), session: FakeAudioSession(), notifications: NotificationCenter()
        )
        XCTAssertThrowsError(try recognizer.start(vocabulary: [])) {
            XCTAssertEqual($0 as? SpeechDictationError, .unavailable)
        }
    }

    func testACallEndsTheStreamAsInterruptedAndFreesTheMicrophone() async throws {
        let rig = makeRig()
        let stream = try rig.recognizer.start(vocabulary: [])

        rig.notifications.post(
            name: AVAudioSession.interruptionNotification, object: nil,
            userInfo: [AVAudioSessionInterruptionTypeKey: AVAudioSession.InterruptionType.began.rawValue]
        )
        let result = await collect(stream)

        XCTAssertEqual(result.error as? SpeechDictationError, .interrupted)
        XCTAssertFalse(rig.input.tapInstalled)
        XCTAssertEqual(rig.backend.cancels, 1)
        XCTAssertGreaterThanOrEqual(rig.session.deactivations, 1)
    }

    func testARouteChangeEndsTheStreamAsInterrupted() async throws {
        let rig = makeRig()
        let stream = try rig.recognizer.start(vocabulary: [])

        rig.notifications.post(name: .AVAudioEngineConfigurationChange, object: rig.input.configurationChangeSource)
        let result = await collect(stream)

        XCTAssertEqual(result.error as? SpeechDictationError, .interrupted)
    }

    func testAnotherEnginesConfigurationChangeDoesNotEndTheStream() async throws {
        let rig = makeRig()
        let stream = try rig.recognizer.start(vocabulary: [])

        rig.notifications.post(name: .AVAudioEngineConfigurationChange, object: NSObject())
        rig.recognizer.stop()
        rig.backend.emit("съел борщ", final: true)
        let result = await collect(stream)

        XCTAssertNil(result.error)
        XCTAssertEqual(result.phrases, ["съел борщ"])
    }

    func testAResetOfTheMediaServicesEndsTheStreamAsInterrupted() async throws {
        let rig = makeRig()
        let stream = try rig.recognizer.start(vocabulary: [])

        rig.notifications.post(name: AVAudioSession.mediaServicesWereResetNotification, object: nil)
        let result = await collect(stream)

        XCTAssertEqual(result.error as? SpeechDictationError, .interrupted)
        XCTAssertFalse(rig.input.tapInstalled)
    }

    func testAnInterruptionAfterAnOrdinaryStopDoesNotTurnItIntoAFault() async throws {
        let rig = makeRig()
        let stream = try rig.recognizer.start(vocabulary: [])
        rig.backend.emit("съел борщ")
        rig.recognizer.stop()

        rig.notifications.post(
            name: AVAudioSession.interruptionNotification, object: nil,
            userInfo: [AVAudioSessionInterruptionTypeKey: AVAudioSession.InterruptionType.began.rawValue]
        )
        rig.notifications.post(name: .AVAudioEngineConfigurationChange, object: rig.input.configurationChangeSource)
        rig.backend.emit("съел борщ и котлету", final: true)
        let result = await collect(stream)

        XCTAssertNil(result.error, "the final phrase of a stopped dictation still lands")
        XCTAssertEqual(result.phrases, ["съел борщ", "съел борщ и котлету"])
    }

    func testSpeakingAgainAfterACallStartsCleanly() async throws {
        let rig = makeRig()
        let first = try rig.recognizer.start(vocabulary: [])
        rig.notifications.post(name: .AVAudioEngineConfigurationChange, object: rig.input.configurationChangeSource)
        _ = await collect(first)

        _ = try rig.recognizer.start(vocabulary: [])

        XCTAssertEqual(rig.input.installsOverATap, 0)
        XCTAssertTrue(rig.input.isRunning)
    }

    func testPartialResultsFlowAndTheFinalOneAfterStopEndsTheStream() async throws {
        let rig = makeRig()
        let stream = try rig.recognizer.start(vocabulary: [])
        rig.backend.emit("съел")
        rig.recognizer.stop()
        rig.backend.emit("съел борщ", final: true)

        let result = await collect(stream)

        XCTAssertEqual(result.phrases, ["съел", "съел борщ"])
        XCTAssertNil(result.error)
    }

    func testAnErrorAfterStopIsTheRecognizerClosingNotAFault() async throws {
        let rig = makeRig()
        let stream = try rig.recognizer.start(vocabulary: [])
        rig.backend.emit("съел борщ")
        rig.recognizer.stop()
        rig.backend.emit(nil, error: Boom())

        let result = await collect(stream)

        XCTAssertEqual(result.phrases, ["съел борщ"])
        XCTAssertNil(result.error)
    }

    func testAnErrorBeforeAnythingWasHeardIsReported() async throws {
        let rig = makeRig()
        let stream = try rig.recognizer.start(vocabulary: [])
        rig.backend.emit(nil, error: Boom())

        let result = await collect(stream)

        XCTAssertNotNil(result.error)
    }

    func testTheSystemInputRefusesToStartBeforeATapGaveItAnEngine() {
        // Starting an input nobody tapped would "succeed" into a session that never hears anything.
        XCTAssertThrowsError(try EngineAudioInput().start()) { error in
            XCTAssertEqual(error as? SpeechDictationError, .unavailable)
        }
    }

    // MARK: - Long speech

    func testAChunkThatRunsOutIsFollowedByTheNextWithEveryWordKept() async throws {
        let rig = makeRig()
        let stream = try rig.recognizer.start(vocabulary: ["Отжимания"])
        rig.backend.emit("Утром пробежал пять километров.", final: true)
        await settle()
        rig.backend.emit("Потом")
        rig.backend.emit("Потом съел борщ.", final: true)
        await settle()
        rig.backend.emit("Вечером читал.")
        await settle()
        rig.recognizer.stop()
        rig.backend.emit("Вечером читал книгу.", final: true)

        let result = await collect(stream)

        XCTAssertNil(result.error)
        XCTAssertEqual(
            result.phrases.last, "Утром пробежал пять километров. Потом съел борщ. Вечером читал книгу."
        )
        XCTAssertEqual(rig.backend.requests.count, 3)
        XCTAssertEqual(rig.input.installs, 1, "the microphone is not reopened between chunks")
        XCTAssertEqual(rig.session.activations, 1)
        XCTAssertEqual(rig.backend.requests.map(\.contextualStrings), Array(repeating: ["Отжимания"], count: 3))
        XCTAssertTrue(rig.backend.requests.allSatisfy(\.addsPunctuation))
    }

    func testAChunkCutByAnErrorKeepsItsWordsAndGoesOn() async throws {
        let rig = makeRig()
        let stream = try rig.recognizer.start(vocabulary: [])
        rig.backend.emit("съел борщ")
        rig.backend.emit(nil, error: Boom())
        await settle()
        rig.backend.emit("отжался")
        await settle()
        rig.recognizer.stop()
        rig.backend.emit(nil, final: true)

        let result = await collect(stream)

        XCTAssertNil(result.error)
        XCTAssertEqual(result.phrases.last, "съел борщ отжался")
    }

    func testTheNextChunkFailingAtOnceEndsTheStreamWithTheFaultAndNoWordLost() async throws {
        let rig = makeRig()
        let stream = try rig.recognizer.start(vocabulary: [])
        rig.backend.emit("съел борщ", error: Boom())
        await settle()
        rig.backend.emit(nil, error: Boom())

        let result = await collect(stream)

        XCTAssertNotNil(result.error)
        XCTAssertEqual(result.phrases.last, "съел борщ")
        XCTAssertEqual(rig.backend.requests.count, 2, "a recognizer that only fails is not asked forever")
        XCTAssertFalse(rig.input.tapInstalled)
    }

    func testALongSilenceDoesNotEndTheDictation() async throws {
        let rig = makeRig()
        let stream = try rig.recognizer.start(vocabulary: [])
        rig.clock.now += .seconds(60)
        rig.backend.emit(nil, error: Boom())
        await settle()
        rig.backend.emit("съел борщ")
        await settle()
        rig.recognizer.stop()
        rig.backend.emit(nil, final: true)

        let result = await collect(stream)

        XCTAssertNil(result.error)
        XCTAssertEqual(result.phrases.last, "съел борщ")
    }

    func testALateResultOfAFinishedChunkChangesNothing() async throws {
        let rig = makeRig()
        let stream = try rig.recognizer.start(vocabulary: [])
        rig.backend.emit("съел борщ", final: true)
        await settle()
        rig.backend.emit("съел", chunk: 0)
        rig.backend.emit("отжался")
        await settle()
        rig.recognizer.stop()
        rig.backend.emit(nil, final: true)

        let result = await collect(stream)

        XCTAssertEqual(result.phrases, ["съел борщ", "съел борщ отжался"])
    }

    // MARK: - Loudness

    func testTheLoudnessIsReportedOnlyWhileListening() async throws {
        let rig = makeRig()
        var levels: [Double] = []
        rig.recognizer.onLevel = { levels.append($0) }
        _ = try rig.recognizer.start(vocabulary: [])
        let buffer = try VoiceLevelTests.buffer(amplitude: 0.2)

        rig.input.onBuffer?(buffer)
        await settle()
        XCTAssertEqual(levels.count, 1)
        XCTAssertGreaterThan(levels[0], 0)

        rig.recognizer.stop()
        rig.input.onBuffer?(buffer)
        await settle()
        XCTAssertEqual(levels.count, 1)
    }
}
