// [review:need-review] PHASE-01/213, PHASE-03/227, PHASE-03/230, PHASE-03/329
// summary: dictation seam of the app — the SpeechDictating protocol the screens talk to, and the system implementation on SFSpeechRecognizer (on-device when the recognizer supports it) fed by a fresh AVAudioEngine per session; the tap is removed unconditionally, the audio session is released on stop, and a call, a route change of its own engine or a reset of the media services ends the stream with .interrupted (never after an ordinary stop); an input started before any tap gave it an engine throws .unavailable instead of pretending to listen
// summary: PHASE-03/329 — punctuation and the person's own words are asked for, the loudness is reported while listening, and a recognition chunk that ends on its own (time limit, a pause, a cut connection) is followed by the next one over the same microphone with everything already said kept
import AVFoundation
import Foundation
import os
import Speech

/// What the person allowed. Anything but `granted` leaves the screen usable by typing.
enum SpeechAccess: Equatable {
    case granted
    case speechDenied
    case microphoneDenied
    /// No recognizer for the language, or the system cannot recognize right now.
    case unavailable
}

enum SpeechDictationError: Error, Equatable {
    case unavailable
    /// A call, another app taking the microphone, or a route change stopped the engine.
    case interrupted
}

/// A microphone that turns speech into text. The view model owns the text; this only reports it.
@MainActor
protocol SpeechDictating: AnyObject {
    /// Asks for speech recognition and the microphone, in that order. Safe to call every time:
    /// the system prompts once and remembers the answer.
    func requestAccess() async -> SpeechAccess
    /// Starts listening; `vocabulary` are words to expect. Every element is everything heard since the
    /// start, not a delta. The stream ends after `stop()` (once the last result arrived), or throws on a
    /// failure (`SpeechDictationError.interrupted` when the system took the microphone away).
    func start(vocabulary: [String]) throws -> AsyncThrowingStream<String, Error>
    func stop()
    /// Called with the loudness, 0...1, several times a second while listening.
    var onLevel: ((Double) -> Void)? { get set }
}

// MARK: - Seams under the system recognizer

/// The microphone tap. `removeTap` is always safe to call: the system stops the engine itself on
/// a call or a route change and leaves the tap behind, and a second tap on the same bus traps.
@MainActor
protocol AudioInput: AnyObject {
    /// The object whose `AVAudioEngineConfigurationChange` is ours: the system posts it for every
    /// engine in the process, and another engine's route change is not a reason to stop dictating.
    var configurationChangeSource: AnyObject? { get }
    /// Starts a session on a fresh engine: one the media services reset left behind is dead.
    func installTap(_ onBuffer: @escaping @Sendable (AVAudioPCMBuffer) -> Void)
    func removeTap()
    func start() throws
    func stop()
}

@MainActor
protocol AudioSessionControlling: AnyObject {
    func activate() throws
    func deactivate()
}

/// What a recognition task reports: the phrase of its chunk so far, and whether the chunk is over.
struct RecognitionUpdate: @unchecked Sendable { // `Error` alone keeps it from being Sendable; nothing here is mutable.
    var text: String?
    /// The recognizer closed the phrase; the next one may begin from an empty text.
    var endsUtterance = false
    var isFinal = false
    var error: Error?
}

/// One running recognition: results come back through the handler on any queue.
protocol RecognitionBackend: AnyObject {
    var isAvailable: Bool { get }
    var supportsOnDevice: Bool { get }
    /// Returns the closure that cancels the task.
    func startTask(
        request: SFSpeechAudioBufferRecognitionRequest,
        handler: @escaping @Sendable (RecognitionUpdate) -> Void
    ) -> @Sendable () -> Void
}

final class SFRecognitionBackend: RecognitionBackend {
    private let recognizer: SFSpeechRecognizer

    init?(locale: Locale) {
        guard let recognizer = SFSpeechRecognizer(locale: locale) else { return nil }
        self.recognizer = recognizer
    }

    var isAvailable: Bool { recognizer.isAvailable }
    var supportsOnDevice: Bool { recognizer.supportsOnDeviceRecognition }

    func startTask(
        request: SFSpeechAudioBufferRecognitionRequest,
        handler: @escaping @Sendable (RecognitionUpdate) -> Void
    ) -> @Sendable () -> Void {
        let task = recognizer.recognitionTask(with: request) { result, error in
            handler(
                RecognitionUpdate(
                    text: result?.bestTranscription.formattedString,
                    endsUtterance: result?.speechRecognitionMetadata != nil,
                    isFinal: result?.isFinal ?? false,
                    error: error
                )
            )
        }
        return { task.cancel() }
    }
}

@MainActor
final class EngineAudioInput: AudioInput {
    /// Created per session in `installTap`: building one up front would open an `inputNode` that is
    /// never used.
    private var engine: AVAudioEngine?

    var configurationChangeSource: AnyObject? { engine }

    func installTap(_ onBuffer: @escaping @Sendable (AVAudioPCMBuffer) -> Void) {
        engine?.inputNode.removeTap(onBus: 0)
        let engine = AVAudioEngine()
        self.engine = engine
        let input = engine.inputNode
        input.installTap(onBus: 0, bufferSize: 1024, format: input.outputFormat(forBus: 0)) { buffer, _ in
            onBuffer(buffer)
        }
    }

    func removeTap() {
        engine?.inputNode.removeTap(onBus: 0)
    }

    /// Without a tap there is no engine: starting nothing would report a session that never hears.
    func start() throws {
        guard let engine else { throw SpeechDictationError.unavailable }
        engine.prepare()
        try engine.start()
    }

    func stop() {
        engine?.stop()
    }
}

@MainActor
final class SystemAudioSession: AudioSessionControlling {
    func activate() throws {
        let session = AVAudioSession.sharedInstance()
        try session.setCategory(.record, mode: .measurement, options: .duckOthers)
        try session.setActive(true, options: .notifyOthersOnDeactivation)
    }

    /// Hands the audio back, so music that was ducked for the microphone resumes.
    func deactivate() {
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }
}

/// The request the microphone feeds. Chunks change under a running tap, which works on the audio thread.
private final class RequestFeed: Sendable {
    private let request = OSAllocatedUnfairLock<SFSpeechAudioBufferRecognitionRequest?>(uncheckedState: nil)

    func point(at next: SFSpeechAudioBufferRecognitionRequest?) {
        request.withLockUnchecked { $0 = next }
    }

    func append(_ buffer: AVAudioPCMBuffer) {
        request.withLockUnchecked { $0 }?.append(buffer)
    }

    func endAudio() {
        request.withLockUnchecked { $0 }?.endAudio()
    }
}

// MARK: - System implementation

/// `SFSpeechRecognizer` over `AVAudioEngine`. The real microphone and the permission prompts only
/// exist on a device; tests drive this class through the seams above.
@MainActor
final class SystemSpeechRecognizer: SpeechDictating {
    nonisolated static let defaultLocale = Locale(identifier: "ru-RU")
    /// How long `stop()` waits for the recognizer's last result before it gives up on it.
    private static let finalResultGrace: Duration = .seconds(3)
    /// A chunk that heard nothing and ended sooner than this did not run out, it failed.
    private static let shortestSilentChunk: Duration = .seconds(5)

    var onLevel: ((Double) -> Void)?

    /// Made on the first dictation: a screen builds this class long before anyone speaks.
    private lazy var backend: RecognitionBackend? = makeBackend()
    private let makeBackend: () -> RecognitionBackend?
    private let input: AudioInput
    private let session: AudioSessionControlling
    private let notifications: NotificationCenter
    private let now: () -> ContinuousClock.Instant
    private let feed = RequestFeed()
    private var vocabulary: [String] = []
    private var transcript = SpeechTranscript()
    private var cancelTask: (@Sendable () -> Void)?
    private var continuation: AsyncThrowingStream<String, Error>.Continuation?
    private var observers: [NSObjectProtocol] = []
    /// Bumped by every `start()`; a signal of an earlier session changes nothing.
    private var generation = 0
    /// Bumped by every recognition task; a late result of an earlier chunk changes nothing.
    private var chunk = 0
    private var chunkStartedAt = ContinuousClock.now
    private var isStopping = false

    init(
        backend: @autoclosure @escaping () -> RecognitionBackend? = SFRecognitionBackend(locale: SystemSpeechRecognizer.defaultLocale),
        input: AudioInput? = nil,
        session: AudioSessionControlling? = nil,
        notifications: NotificationCenter = .default,
        now: @escaping () -> ContinuousClock.Instant = { ContinuousClock.now }
    ) {
        makeBackend = backend
        self.input = input ?? EngineAudioInput()
        self.session = session ?? SystemAudioSession()
        self.notifications = notifications
        self.now = now
    }

    /// Audio stays on the phone whenever the recognizer can do it on the phone.
    nonisolated static func makeRequest(
        supportsOnDevice: Bool, vocabulary: [String] = []
    ) -> SFSpeechAudioBufferRecognitionRequest {
        let request = SFSpeechAudioBufferRecognitionRequest()
        request.shouldReportPartialResults = true
        request.requiresOnDeviceRecognition = supportsOnDevice
        request.addsPunctuation = true
        request.contextualStrings = vocabulary
        return request
    }

    func requestAccess() async -> SpeechAccess {
        let speech = await withCheckedContinuation { (answer: CheckedContinuation<SFSpeechRecognizerAuthorizationStatus, Never>) in
            SFSpeechRecognizer.requestAuthorization { answer.resume(returning: $0) }
        }
        guard speech == .authorized else { return .speechDenied }
        guard await AVAudioApplication.requestRecordPermission() else { return .microphoneDenied }
        guard let backend, backend.isAvailable else { return .unavailable }
        return .granted
    }

    func start(vocabulary: [String]) throws -> AsyncThrowingStream<String, Error> {
        guard let backend else { throw SpeechDictationError.unavailable }
        teardown()
        generation += 1
        isStopping = false
        self.vocabulary = vocabulary
        transcript = SpeechTranscript()

        try session.activate()
        // Before the tap: the first buffers already have a request to go to.
        let request = nextRequest(for: backend)
        let current = generation
        input.installTap { [feed, weak self] buffer in
            feed.append(buffer)
            let level = VoiceLevel.level(of: buffer)
            Self.onMain { [weak self] in self?.report(level: level, generation: current) }
        }
        do {
            try input.start()
        } catch {
            input.removeTap()
            feed.point(at: nil)
            session.deactivate()
            throw error
        }
        // After installTap: the engine behind `configurationChangeSource` exists only from then on.
        observeInterruptions(generation: current)

        let (stream, continuation) = AsyncThrowingStream<String, Error>.makeStream()
        self.continuation = continuation
        recognize(request, on: backend)
        return stream
    }

    func stop() {
        guard continuation != nil, !isStopping else { return }
        isStopping = true
        input.stop()
        input.removeTap()
        feed.endAudio()
        // Nothing more is recorded, so the microphone goes back now: the final result needs no session.
        session.deactivate()
        let current = generation
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: Self.finalResultGrace)
            guard let self, self.generation == current else { return }
            self.finish()
        }
    }

    // MARK: - Chunks

    /// In the order they were sent: a partial result that overtakes the final one would bring old words back.
    nonisolated private static func onMain(_ work: @escaping @MainActor @Sendable () -> Void) {
        DispatchQueue.main.async { MainActor.assumeIsolated(work) }
    }

    private func nextRequest(for backend: RecognitionBackend) -> SFSpeechAudioBufferRecognitionRequest {
        let request = Self.makeRequest(supportsOnDevice: backend.supportsOnDevice, vocabulary: vocabulary)
        feed.point(at: request)
        return request
    }

    private func recognize(_ request: SFSpeechAudioBufferRecognitionRequest, on backend: RecognitionBackend) {
        chunk += 1
        chunkStartedAt = now()
        let current = chunk
        cancelTask = backend.startTask(request: request) { [weak self] update in
            Self.onMain { [weak self] in self?.take(update, of: current, from: backend) }
        }
    }

    private func take(_ update: RecognitionUpdate, of source: Int, from backend: RecognitionBackend) {
        guard source == chunk, let continuation else { return }
        if let text = update.text {
            transcript.hear(text, endsUtterance: update.endsUtterance)
            continuation.yield(transcript.text)
        }
        guard update.isFinal || update.error != nil else { return }
        // A failure after stop() is the recognizer closing, not a fault to report.
        if isStopping { return finish() }
        // The microphone is still on: a chunk that heard something or simply ran out is followed by the
        // next one. One that fails at once would only fail again.
        guard !transcript.forming.isEmpty || now() - chunkStartedAt >= Self.shortestSilentChunk else {
            return finish(throwing: update.error)
        }
        transcript.closeChunk()
        recognize(nextRequest(for: backend), on: backend)
    }

    private func report(level: Double, generation signalled: Int) {
        guard signalled == generation, continuation != nil, !isStopping else { return }
        onLevel?(level)
    }

    private func finish(throwing error: Error? = nil) {
        continuation?.finish(throwing: error)
        teardown()
    }

    // MARK: - Interruptions

    /// A call, Siri, another app or an unplugged headset: end the stream so the screen can say so.
    private func observeInterruptions(generation current: Int) {
        let began: @Sendable (Notification) -> Bool = { note in
            guard let raw = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt else { return false }
            return AVAudioSession.InterruptionType(rawValue: raw) == .began
        }
        observers = [
            notifications.addObserver(
                forName: AVAudioSession.interruptionNotification, object: nil, queue: .main
            ) { [weak self] note in
                guard began(note) else { return }
                Task { @MainActor in self?.interrupt(generation: current) }
            },
            notifications.addObserver(
                forName: .AVAudioEngineConfigurationChange, object: input.configurationChangeSource, queue: .main
            ) { [weak self] _ in
                Task { @MainActor in self?.interrupt(generation: current) }
            },
            notifications.addObserver(
                forName: AVAudioSession.mediaServicesWereResetNotification, object: nil, queue: .main
            ) { [weak self] _ in
                Task { @MainActor in self?.interrupt(generation: current) }
            },
        ]
    }

    /// An ordinary stop is already winding down: a notification that arrives in its last seconds
    /// must not turn the final phrase into a fault. A signal queued for an earlier session must not
    /// end the next one.
    private func interrupt(generation signalled: Int) {
        guard signalled == generation, continuation != nil, !isStopping else { return }
        finish(throwing: SpeechDictationError.interrupted)
    }

    private func teardown() {
        for observer in observers {
            notifications.removeObserver(observer)
        }
        observers = []
        input.stop()
        // Unconditional: the system may have stopped the engine itself and left the tap behind.
        input.removeTap()
        cancelTask?()
        cancelTask = nil
        feed.point(at: nil)
        continuation = nil
        session.deactivate()
    }
}
