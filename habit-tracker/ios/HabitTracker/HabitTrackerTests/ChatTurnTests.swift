// [review:need-review] PHASE-03/329
// summary: tests for what a person can do with a chat turn — stop it and keep the text, write the next question meanwhile, get back a question that did not leave, repeat a failed one without a second bubble, leave the screen while it runs, tap a ready question, dictate into the draft
import SwiftUI
import XCTest
@testable import HabitTracker

@MainActor
final class ChatTurnTests: XCTestCase {
    private let id = 4
    private var api: MockChatAPI!
    private var speech: FakeSpeech!
    private var viewModel: ChatViewModel!

    override func setUp() async throws {
        api = MockChatAPI()
        speech = FakeSpeech()
        viewModel = ChatViewModel(api: api, speech: speech)
        await viewModel.open(conversationID: id)
    }

    override func tearDown() async throws {
        viewModel?.cancelTurn()
    }

    private func ask(_ question: String) {
        viewModel.draft = question
        viewModel.send()
    }

    /// Starts a turn that has said `text` and is still open.
    private func startRunningTurn(_ question: String = "Как я спал?", saying text: String = "Хоро") async {
        api.turnEvents = [.delta(text)]
        api.holdTurnOpen = true
        ask(question)
        await waitUntil { viewModel.turn?.text == text }
    }

    private func stored(_ question: String, answer: String, status: String, from seq: Int = 1) -> [ChatMessageDTO] {
        [
            ChatTestData.message(id: seq, seq: seq, role: ChatMessageDTO.userRole, content: question),
            ChatTestData.message(id: seq + 1, seq: seq + 1, content: answer, status: status),
        ]
    }

    /// Texts of the person's bubbles, top to bottom.
    private var questionsOnScreen: [String] {
        viewModel.feed.compactMap { row in
            switch row.content {
            case .message(let message): return message.role == ChatMessageDTO.userRole ? message.content : nil
            case .turn(let turn, let showsQuestion): return showsQuestion ? turn.question : nil
            }
        }
    }

    private var answersOnScreen: [String] {
        viewModel.feed.compactMap { row in
            switch row.content {
            case .message(let message): return message.role == ChatMessageDTO.userRole ? nil : message.content
            case .turn(let turn, _): return turn.text
            }
        }
    }

    // MARK: - Stop

    func testStopKeepsTheTextThatCameAndClosesTheConnection() async {
        await startRunningTurn()

        viewModel.stopTurn()

        XCTAssertFalse(viewModel.isTurnRunning)
        XCTAssertEqual(answersOnScreen, ["Хоро"])
        await waitUntil { api.turnTerminated }
        XCTAssertNil(viewModel.turn?.failure, "stopping is not a failure")
    }

    func testAfterStopTheStoredCopyTakesTheLiveBubblesPlace() async {
        await startRunningTurn()
        api.details[id] = stored("Как я спал?", answer: "Хорошо", status: ChatMessageDTO.interruptedStatus)

        viewModel.stopTurn()
        await waitUntil { viewModel.turn == nil }

        XCTAssertEqual(questionsOnScreen, ["Как я спал?"])
        XCTAssertEqual(answersOnScreen, ["Хорошо"])
        XCTAssertTrue(api.resetIDs.isEmpty, "the server closed the answer by itself")
    }

    func testAnAnswerTheServerKeepsOpenIsClosedByHandAndItsTextStays() async {
        await startRunningTurn()
        api.details[id] = stored("Как я спал?", answer: "", status: ChatMessageDTO.streamingStatus)

        viewModel.stopTurn()
        await waitUntil { !api.resetIDs.isEmpty }
        await waitUntil { viewModel.turn == nil }

        XCTAssertEqual(answersOnScreen, ["Хоро"], "the server stored nothing, the phone still has the words")
        XCTAssertFalse(viewModel.isStuck)
        XCTAssertEqual(questionsOnScreen, ["Как я спал?"])
    }

    func testTheNextQuestionWaitsUntilTheStoppedAnswerIsClosed() async {
        await startRunningTurn()
        api.details[id] = stored("Как я спал?", answer: "", status: ChatMessageDTO.streamingStatus)
        viewModel.stopTurn()
        api.holdTurnOpen = false
        api.turnEvents = [.delta("Вот план")]

        ask("Что потренировать?")
        XCTAssertEqual(api.sentMessages.count, 1, "sent now, the server would answer 409")
        XCTAssertEqual(questionsOnScreen, ["Как я спал?", "Что потренировать?"])
        XCTAssertEqual(answersOnScreen.first, "Хоро")
        await viewModel.awaitTurn()

        XCTAssertEqual(api.resetIDs, [id])
        XCTAssertEqual(api.sentMessages.map(\.content), ["Как я спал?", "Что потренировать?"])
    }

    func testStoppingAQuestionThatHasNotLeftSendsNothing() async {
        await startRunningTurn()
        viewModel.stopTurn()
        ask("Второй")
        viewModel.stopTurn()
        try? await Task.sleep(for: .milliseconds(100))

        XCTAssertEqual(api.sentMessages.map(\.content), ["Как я спал?"])
        XCTAssertEqual(viewModel.turn?.end, .stopped)
    }

    func testAnOldEqualQuestionIsNotTakenForTheStoppedOne() async {
        api.details[id] = stored("Как я спал?", answer: "Вчера хорошо", status: ChatMessageDTO.completeStatus)
        await viewModel.refresh()
        await startRunningTurn()

        viewModel.stopTurn()
        try? await Task.sleep(for: .milliseconds(100))

        XCTAssertEqual(answersOnScreen, ["Вчера хорошо", "Хоро"])
    }

    // MARK: - Writing meanwhile

    func testTheNextMessageIsWrittenWhileTheAnswerRunsAndSentAfterIt() async {
        await startRunningTurn()
        viewModel.draft = "Следующий"
        XCTAssertFalse(viewModel.canSend)

        viewModel.stopTurn()

        XCTAssertEqual(viewModel.draft, "Следующий")
        XCTAssertTrue(viewModel.canSend)
    }

    // MARK: - A question that did not get through

    func testAQuestionThatDidNotLeaveComesBackToTheField() async {
        api.turnFailure = APIClientError.transport(code: -1009)
        ask("Как я спал?")
        await viewModel.awaitTurn()

        XCTAssertEqual(viewModel.draft, "Как я спал?")
        XCTAssertEqual(viewModel.turn?.failure, "Нет связи с сервером")
        XCTAssertEqual(viewModel.repeatableQuestion, "Как я спал?")
    }

    func testTheReturnedQuestionDoesNotOverwriteWhatThePersonIsWriting() async {
        api.turnFailure = ChatTurnRefusal(status: 429, code: "chat_slots_busy")
        ask("Как я спал?")
        viewModel.draft = "Уже пишу другое"
        await viewModel.awaitTurn()

        XCTAssertEqual(viewModel.draft, "Уже пишу другое")
        XCTAssertEqual(viewModel.repeatableQuestion, "Как я спал?")
    }

    func testRepeatingShowsOneQuestionBeforeDuringAndAfter() async {
        api.turnFailure = APIClientError.transport(code: -1009)
        ask("Как я спал?")
        await viewModel.awaitTurn()
        api.turnFailure = nil
        api.turnEvents = [.delta("Хорошо")]
        api.holdTurnOpen = true

        viewModel.repeatQuestion()
        XCTAssertEqual(viewModel.draft, "", "the returned copy leaves the field with the question")
        await waitUntil { viewModel.turn?.text == "Хорошо" }
        XCTAssertEqual(questionsOnScreen, ["Как я спал?"])

        api.details[id] = stored("Как я спал?", answer: "Хорошо", status: ChatMessageDTO.completeStatus)
        api.heldTurns.last?.finish()
        await viewModel.awaitTurn()
        XCTAssertEqual(questionsOnScreen, ["Как я спал?"])
        XCTAssertEqual(answersOnScreen, ["Хорошо"])
        XCTAssertNil(viewModel.repeatableQuestion)
    }

    func testRepeatingAfterTheModelFailedShowsOneQuestionThoughTheServerKeepsTwo() async {
        api.turnFailure = ChatTurnRefusal(status: 502, code: "backend_failed")
        api.details[id] = stored("Как я спал?", answer: "", status: ChatMessageDTO.failedStatus)
        ask("Как я спал?")
        await waitUntil { viewModel.turn == nil }
        XCTAssertEqual(viewModel.repeatableQuestion, "Как я спал?", "the button outlives the re-read")

        api.turnFailure = nil
        api.turnEvents = [.delta("Хорошо")]
        api.details[id] = stored("Как я спал?", answer: "", status: ChatMessageDTO.failedStatus)
            + stored("Как я спал?", answer: "Хорошо", status: ChatMessageDTO.completeStatus, from: 3)
        viewModel.repeatQuestion()
        XCTAssertEqual(questionsOnScreen, ["Как я спал?"])
        await viewModel.awaitTurn()

        XCTAssertEqual(viewModel.messages.count, 4)
        XCTAssertEqual(questionsOnScreen, ["Как я спал?"])
        XCTAssertEqual(answersOnScreen, ["Хорошо"])
    }

    func testAnAnswerFinishedBehindABrokenConnectionIsShownAndNotAskedAgain() async {
        api.turnFailure = APIClientError.timeout
        api.details[id] = stored("Как я спал?", answer: "Хорошо", status: ChatMessageDTO.completeStatus)
        ask("Как я спал?")
        await viewModel.awaitTurn()
        XCTAssertEqual(viewModel.draft, "Как я спал?")

        await waitUntil { viewModel.turn == nil }

        XCTAssertEqual(answersOnScreen, ["Хорошо"])
        XCTAssertEqual(viewModel.draft, "", "an answered question is not offered again")
        XCTAssertNil(viewModel.repeatableQuestion)
    }

    func testARefusedRepeatShowsTheResetButton() async {
        await startRunningTurn()
        api.details[id] = stored("Как я спал?", answer: "", status: ChatMessageDTO.streamingStatus)
        api.heldTurns.last?.finish(throwing: APIClientError.transport(code: -1005))
        await viewModel.awaitTurn()
        api.holdTurnOpen = false
        api.turnEvents = []
        api.turnFailure = ChatTurnRefusal(status: 409, code: nil)

        viewModel.repeatQuestion()
        await viewModel.awaitTurn()

        XCTAssertTrue(viewModel.isStuck)
        XCTAssertEqual(questionsOnScreen, ["Как я спал?"])
        XCTAssertTrue(answersOnScreen.contains("Хоро"), "the words that came are not lost with the retry")
    }

    // MARK: - Leaving the screen

    func testAnotherTabDoesNotCutTheAnswer() async throws {
        api.details[id] = stored("Привет", answer: "Здравствуйте", status: ChatMessageDTO.completeStatus)
        let tabs = TabsModel()
        let window = try host(TabsWithChat(tabs: tabs, chat: viewModel))
        defer { window.isHidden = true }
        try? await Task.sleep(for: .milliseconds(200))
        await startRunningTurn()

        tabs.selected = 1
        try? await Task.sleep(for: .milliseconds(300))
        api.heldTurns.last?.yield(.delta("шо"))
        await waitUntil { viewModel.turn?.text == "Хорошо" }
        tabs.selected = 0
        try? await Task.sleep(for: .milliseconds(300))

        XCTAssertTrue(viewModel.isTurnRunning)
        XCTAssertFalse(api.turnTerminated)
        XCTAssertEqual(viewModel.turn?.text, "Хорошо")
    }

    func testAModelThatIsGoneClosesItsConnection() async {
        await startRunningTurn()
        weak let gone = viewModel
        viewModel = nil

        await waitUntil { api.turnTerminated }
        XCTAssertNil(gone)
    }

    private func host(_ view: some View) throws -> UIWindow {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.first as? UIWindowScene)
        let window = UIWindow(windowScene: scene)
        window.rootViewController = UIHostingController(rootView: view)
        window.isHidden = false
        return window
    }

    // MARK: - Ready questions

    func testAReadyQuestionIsSentAndTheDraftStays() async {
        XCTAssertTrue(viewModel.isConversationEmpty)
        XCTAssertEqual(ChatViewModel.starters.count, 4)
        viewModel.draft = "недописанное"

        viewModel.ask(ChatViewModel.starters[0])
        XCTAssertFalse(viewModel.isConversationEmpty)
        await viewModel.awaitTurn()

        XCTAssertEqual(api.sentMessages.map(\.content), [ChatViewModel.starters[0]])
        XCTAssertEqual(viewModel.draft, "недописанное")
    }

    // MARK: - Dictation

    func testDictationAddsToTheDraftAndSendsNothing() async {
        viewModel.draft = "Привет."
        await viewModel.dictation.start()
        speech.emit("Как я спал?")
        await waitUntil { viewModel.dictation.interim == "Как я спал?" }
        XCTAssertEqual(viewModel.draft, "Привет.")
        viewModel.dictation.stop()
        await viewModel.dictation.finished()

        XCTAssertEqual(viewModel.draft, "Привет. Как я спал?")
        XCTAssertTrue(api.sentMessages.isEmpty)
    }

    func testSendWhileListeningSendsWhatIsOnScreen() async {
        await viewModel.dictation.start()
        speech.emit("Как я спал?")
        await waitUntil { viewModel.canSend }

        viewModel.send()
        await viewModel.awaitTurn()

        XCTAssertEqual(api.sentMessages.map(\.content), ["Как я спал?"])
        XCTAssertEqual(viewModel.draft, "")
        XCTAssertFalse(viewModel.dictation.isListening)
    }

    func testAPhraseStaysInTheConversationItWasSaidIn() async {
        await viewModel.dictation.start()
        speech.emit("Как я спал?")
        await waitUntil { viewModel.dictation.interim == "Как я спал?" }

        await viewModel.open(conversationID: 5)
        XCTAssertEqual(viewModel.draft, "")
        await viewModel.open(conversationID: id)

        XCTAssertEqual(viewModel.draft, "Как я спал?")
    }
}

@MainActor
private final class TabsModel: ObservableObject {
    @Published var selected = 0
}

/// The tab bar as the app has it: the chat in one tab, something else in the other.
private struct TabsWithChat: View {
    @ObservedObject var tabs: TabsModel
    let chat: ChatViewModel

    var body: some View {
        TabView(selection: $tabs.selected) {
            NavigationStack { ChatView(viewModel: chat) }.tag(0)
            Text("Другая вкладка").tag(1)
        }
    }
}
