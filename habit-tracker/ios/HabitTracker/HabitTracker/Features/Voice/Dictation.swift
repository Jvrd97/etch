// [review:need-review] PHASE-03/329
// summary: one microphone button of a screen — asks for access, listens, keeps the forming phrase apart until it is finished and hands it to the owner's text, and says in plain Russian why it did not start or stopped; shared by the chat, the day summary and the voice sheet of Today
import Foundation

@MainActor
final class Dictation: ObservableObject {
    /// Why there is no dictation, and whether the way out is the app's page in iOS Settings.
    struct Problem: Equatable {
        let text: String
        var opensSettings = false
    }

    static let speechDenied = Problem(
        text: "Нет доступа к распознаванию речи. Разрешите его в Настройках iPhone или напишите текстом.",
        opensSettings: true
    )
    static let microphoneDenied = Problem(
        text: "Нет доступа к микрофону. Разрешите его в Настройках iPhone или напишите текстом.",
        opensSettings: true
    )
    static let unavailable = Problem(text: "Распознавание речи сейчас недоступно. Напишите текстом.")
    static let didNotStart = Problem(text: "Не удалось включить микрофон. Напишите текстом.")
    static let interrupted = Problem(
        text: "Диктовка прервалась: звонок, другое приложение или смена микрофона. Сказанное сохранено, нажмите на микрофон, чтобы продолжить."
    )
    static let failed = Problem(text: "Распознавание прервалось. Сказанное сохранено, проверьте текст.")
    static let leftForeground = Problem(text: "Диктовка остановлена: приложение ушло в фон. Сказанное сохранено.")

    @Published private(set) var isListening = false
    /// The phrase still forming. Kept apart from the owner's text: the engine rewrites it word by word.
    @Published private(set) var interim = ""
    @Published private(set) var problem: Problem?
    /// Its own object: the level changes many times a second and only the bars care.
    let meter = VoiceMeter()
    /// Takes a finished phrase. The owner of the text sets it once, right after it is created.
    var onPhrase: (String) -> Void = { _ in }

    private let speech: SpeechDictating
    private let vocabulary: () -> [String]
    private var listenTask: Task<Void, Never>?
    private var isStarting = false
    /// Bumped by every stop, so a start still waiting on the permission prompt knows it was withdrawn.
    private var token = 0

    init(speech: SpeechDictating, vocabulary: @escaping () -> [String] = { [] }) {
        self.speech = speech
        self.vocabulary = vocabulary
        speech.onLevel = { [meter] in meter.take($0) }
    }

    static func live() -> Dictation {
        Dictation(speech: SystemSpeechRecognizer(), vocabulary: { SpeechVocabulary.cached() })
    }

    /// The live text stands in for the field: while listening, and until the last phrase has landed.
    var isLive: Bool { isListening || !interim.isEmpty }

    func toggle() async {
        if isListening { stop() } else { await start() }
    }

    func start() async {
        guard !isListening, !isStarting else { return }
        isStarting = true
        defer { isStarting = false }
        problem = nil
        let mine = token
        let access = await speech.requestAccess()
        // The screen was closed or the app left while the system prompt was up.
        guard mine == token else { return }
        switch access {
        case .granted: break
        case .speechDenied: return problem = Self.speechDenied
        case .microphoneDenied: return problem = Self.microphoneDenied
        case .unavailable: return problem = Self.unavailable
        }
        // The previous session may still be delivering its last phrase; let it land first.
        await finished()
        guard mine == token else { return }
        let stream: AsyncThrowingStream<String, Error>
        do {
            stream = try speech.start(vocabulary: vocabulary())
        } catch {
            problem = Self.didNotStart
            return
        }
        isListening = true
        listenTask = Task { [weak self] in
            do {
                for try await phrase in stream {
                    // Cut off by `commitNow()`: what was on screen is already in the text.
                    guard !Task.isCancelled else { return }
                    self?.interim = phrase
                }
            } catch SpeechDictationError.interrupted {
                self?.problem = Self.interrupted
            } catch {
                self?.problem = Self.failed
            }
            guard !Task.isCancelled else { return }
            self?.land()
        }
    }

    func stop() {
        token += 1
        guard isListening else { return }
        speech.stop()
        isListening = false
        meter.reset()
    }

    /// The app left the foreground: the system takes the microphone, so say why dictation stopped.
    func stopForBackground() {
        // Not listening yet means the permission prompt is up, which also leaves the foreground.
        guard isListening else { return }
        stop()
        problem = Self.leftForeground
    }

    /// Stops and hands over what is on screen at once, without waiting for the recognizer's last word:
    /// the text is about to be sent or swapped for another.
    func commitNow() {
        stop()
        listenTask?.cancel()
        land()
    }

    /// Resolves once the recognizer has delivered its last phrase to the owner.
    func finished() async {
        await listenTask?.value
    }

    func clearProblem() {
        problem = nil
    }

    private func land() {
        let phrase = interim.trimmingCharacters(in: .whitespacesAndNewlines)
        interim = ""
        isListening = false
        meter.reset()
        if !phrase.isEmpty { onPhrase(phrase) }
    }
}
