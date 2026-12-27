// [review:need-review] PHASE-03/334
// summary: PHASE-03/334 — a question refused for the token is not shown twice after a repeat
// [review:need-review] PHASE-03/329
// summary: tests for what a person can do with a chat turn — stop it and keep the text, write the next question meanwhile, get back a question that did not leave, repeat a failed one without a second bubble and without asking twice what the server has answered (also after a repeat without the network), wait for an answer the server holds open (read again only while the chat is on screen), leave the screen or meet the Face ID lock, tap a ready question, dictate into the draft, hear the end of an answer in VoiceOver
import SwiftUI
import XCTest
@testable import HabitTracker

@MainActor
final class ChatTurnTests: XCTestCase {
    private let id = 4
    /// The server's last word about a whole answer.
    private let done = ChatStreamEvent.done(messageID: 2, seq: 2, status: ChatMessageDTO.completeStatus)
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
        api.heldTurns.last?.yield(done)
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
        api.turnEvents = [.delta("Хорошо"), done]
        api.details[id] = stored("Как я спал?", answer: "", status: ChatMessageDTO.failedStatus)
            + stored("Как я спал?", answer: "Хорошо", status: ChatMessageDTO.completeStatus, from: 3)
        viewModel.repeatQuestion()
        XCTAssertEqual(questionsOnScreen, ["Как я спал?"])
        await viewModel.awaitTurn()

        XCTAssertEqual(viewModel.messages.count, 4)
        XCTAssertEqual(questionsOnScreen, ["Как я спал?"])
        XCTAssertEqual(answersOnScreen, ["Хорошо"])
    }

    /// The token of the server is refused before the first word, with the question already stored.
    func testAQuestionRefusedForTheTokenIsNotShownTwiceAfterARepeat() async {
        api.turnFailure = ChatTurnRefusal(status: 503, code: "llm_access_refused")
        api.details[id] = stored("Как я спал?", answer: "", status: ChatMessageDTO.failedStatus)
        ask("Как я спал?")
        await waitUntil { viewModel.turn == nil }
        XCTAssertEqual(questionsOnScreen, ["Как я спал?"])
        XCTAssertFalse(ChatTurnRefusal(status: 503, code: "Chat is not configured").isStored)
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

    // MARK: - An answer finished while the phone was offline

    /// The connection broke in the middle of an answer, and every read after it failed as well.
    private func loseTheAnswer(saying text: String = "Хоро") async {
        await startRunningTurn(saying: text)
        api.holdTurnOpen = false
        api.turnEvents = []
        api.detailFailures[id] = APIClientError.transport(code: -1009)
        await giveUpReading { api.heldTurns.last?.finish(throwing: APIClientError.transport(code: -1005)) }
    }

    /// Runs `failure` and waits until the reads after it are over.
    private func giveUpReading(after failure: () -> Void) async {
        let reads = api.readCount
        failure()
        await viewModel.awaitTurn()
        await waitUntil { api.readCount == reads + ChatViewModel.testSettleDelays.count }
        try? await Task.sleep(for: .milliseconds(30))
    }

    func testRepeatingAfterTheReadsGaveUpShowsTheAnswerAndSendsNothing() async {
        await loseTheAnswer()
        XCTAssertEqual(viewModel.repeatableQuestion, "Как я спал?")
        api.detailFailures[id] = nil
        api.details[id] = stored("Как я спал?", answer: "Хорошо", status: ChatMessageDTO.completeStatus)

        viewModel.repeatQuestion()
        await viewModel.awaitTurn()

        XCTAssertEqual(api.sentMessages.count, 1, "the server has answered this question already")
        XCTAssertEqual(questionsOnScreen, ["Как я спал?"])
        XCTAssertEqual(answersOnScreen, ["Хорошо"])
        XCTAssertNil(viewModel.repeatableQuestion)
        XCTAssertFalse(viewModel.isTurnRunning)
    }

    func testRepeatingWhileTheAnswerIsBeingReadSendsNothing() async {
        await startRunningTurn()
        api.holdTurnOpen = false
        api.details[id] = stored("Как я спал?", answer: "Хорошо", status: ChatMessageDTO.completeStatus)
        api.heldTurns.last?.finish(throwing: APIClientError.transport(code: -1005))
        await viewModel.awaitTurn()

        viewModel.repeatQuestion()
        await viewModel.awaitTurn()

        XCTAssertEqual(api.sentMessages.count, 1)
        XCTAssertEqual(questionsOnScreen, ["Как я спал?"])
        XCTAssertEqual(answersOnScreen, ["Хорошо"])
    }

    func testSendingTheReturnedTextOfAnAnsweredQuestionSendsNothing() async {
        api.turnFailure = APIClientError.timeout
        api.detailFailures[id] = APIClientError.timeout
        await giveUpReading { ask("Как я спал?") }
        XCTAssertEqual(viewModel.draft, "Как я спал?")
        api.turnFailure = nil
        api.detailFailures[id] = nil
        api.details[id] = stored("Как я спал?", answer: "Хорошо", status: ChatMessageDTO.completeStatus)

        viewModel.send()
        await viewModel.awaitTurn()

        XCTAssertEqual(api.sentMessages.count, 1)
        XCTAssertEqual(answersOnScreen, ["Хорошо"])
        XCTAssertEqual(viewModel.draft, "")
    }

    func testAQuestionIsNotSentAgainWhileTheServerCannotBeAsked() async {
        await loseTheAnswer()

        viewModel.repeatQuestion()
        await viewModel.awaitTurn()

        XCTAssertEqual(api.sentMessages.count, 1)
        XCTAssertEqual(
            viewModel.turn?.failure, "Нет связи с сервером. \(ChatViewModel.uncheckedText)", "the person is told why nothing left"
        )
        XCTAssertEqual(viewModel.repeatableQuestion, "Как я спал?")
        XCTAssertTrue(answersOnScreen.contains("Хоро"), "the words that came stay")
        XCTAssertEqual(questionsOnScreen, ["Как я спал?"])
    }

    func testAnAnswerFoundAfterARepeatWithoutTheNetworkTakesTheRepeatAway() async {
        await loseTheAnswer()
        viewModel.repeatQuestion()
        await viewModel.awaitTurn()
        XCTAssertEqual(viewModel.repeatableQuestion, "Как я спал?")
        api.detailFailures[id] = nil
        api.details[id] = stored("Как я спал?", answer: "Хорошо", status: ChatMessageDTO.completeStatus)

        // The person left the tab and came back.
        await viewModel.refresh()

        XCTAssertNil(viewModel.repeatableQuestion, "there is nothing to repeat under a ready answer")
        XCTAssertEqual(questionsOnScreen, ["Как я спал?"])
        XCTAssertEqual(answersOnScreen, ["Хорошо"])
        XCTAssertEqual(viewModel.draft, "")
        viewModel.repeatQuestion()
        await viewModel.awaitTurn()
        XCTAssertEqual(api.sentMessages.count, 1)
    }

    func testARepeatWithoutTheNetworkStaysWhenTheServerHasNoAnswer() async {
        await loseTheAnswer()
        viewModel.repeatQuestion()
        await viewModel.awaitTurn()
        api.detailFailures[id] = nil
        api.details[id] = stored("Как я спал?", answer: "Хоро", status: ChatMessageDTO.interruptedStatus)

        await viewModel.refresh()

        XCTAssertEqual(viewModel.repeatableQuestion, "Как я спал?")
    }

    func testAQuestionWithoutAWholeAnswerIsSentAgain() async {
        for status in [ChatMessageDTO.interruptedStatus, ChatMessageDTO.failedStatus, nil] {
            await loseTheAnswer()
            let sent = api.sentMessages.count
            api.detailFailures[id] = nil
            // `nil`: the question never reached the server.
            api.details[id] = status.map { stored("Как я спал?", answer: "Хоро", status: $0) } ?? []

            viewModel.repeatQuestion()
            await viewModel.awaitTurn()

            XCTAssertEqual(api.sentMessages.count, sent + 1, "\(status ?? "not stored")")
            viewModel.cancelTurn()
            api.details[id] = []
            await viewModel.refresh()
        }
    }

    func testAnAnswerTheServerStillWritesIsWaitedForNotAskedAgain() async {
        await loseTheAnswer()
        api.detailFailures[id] = nil
        api.details[id] = stored("Как я спал?", answer: "", status: ChatMessageDTO.streamingStatus)

        viewModel.repeatQuestion()
        await viewModel.awaitTurn()
        XCTAssertEqual(api.sentMessages.count, 1)
        XCTAssertTrue(viewModel.isStuck)
        XCTAssertEqual(questionsOnScreen, ["Как я спал?"])
        XCTAssertEqual(answersOnScreen, ["Хоро"])

        api.details[id] = stored("Как я спал?", answer: "Хорошо", status: ChatMessageDTO.completeStatus)
        await waitUntil { !viewModel.isStuck }
        XCTAssertEqual(answersOnScreen, ["Хорошо"])
    }

    func testStoppingTheCheckDoesNotForgetThatTheQuestionLeftOnce() async {
        await loseTheAnswer()
        api.detailFailures[id] = nil
        viewModel.repeatQuestion()
        viewModel.stopTurn()
        api.details[id] = stored("Как я спал?", answer: "Хорошо", status: ChatMessageDTO.completeStatus)

        viewModel.draft = "Как я спал?"
        viewModel.send()
        await viewModel.awaitTurn()

        XCTAssertEqual(api.sentMessages.count, 1)
        XCTAssertEqual(answersOnScreen.last, "Хорошо")
    }

    func testAReturnedQuestionAnsweredMeanwhileIsNotOfferedAfterAnotherConversation() async {
        api.turnFailure = APIClientError.timeout
        api.detailFailures[id] = APIClientError.timeout
        await giveUpReading { ask("Как я спал?") }
        await viewModel.open(conversationID: 5)
        api.detailFailures[id] = nil
        api.details[id] = stored("Как я спал?", answer: "Хорошо", status: ChatMessageDTO.completeStatus)

        await viewModel.open(conversationID: id)

        XCTAssertEqual(answersOnScreen, ["Хорошо"])
        XCTAssertEqual(viewModel.draft, "")
    }

    func testAStreamThatEndsWithoutDoneIsACutAndItsTextStays() async {
        await startRunningTurn()
        api.details[id] = stored("Как я спал?", answer: "", status: ChatMessageDTO.streamingStatus)
        api.heldTurns.last?.finish()
        await viewModel.awaitTurn()

        XCTAssertNotNil(viewModel.turn?.failure, "half an answer is not shown as a whole one")
        XCTAssertEqual(answersOnScreen, ["Хоро"])
        XCTAssertEqual(viewModel.repeatableQuestion, "Как я спал?")

        api.details[id] = stored("Как я спал?", answer: "", status: ChatMessageDTO.interruptedStatus)
        await waitUntil { viewModel.turn == nil }
        XCTAssertEqual(answersOnScreen, ["Хоро"], "the server stored nothing, the phone still has the words")
    }

    func testABreakAfterTheLastWordIsNotAFailure() async {
        api.turnEvents = [.delta("Хорошо"), done]
        api.turnFailure = APIClientError.transport(code: -1005)
        api.details[id] = stored("Как я спал?", answer: "Хорошо", status: ChatMessageDTO.completeStatus)
        ask("Как я спал?")
        await viewModel.awaitTurn()

        XCTAssertNil(viewModel.repeatableQuestion)
        XCTAssertEqual(answersOnScreen, ["Хорошо"])
        XCTAssertEqual(viewModel.draft, "")
    }

    // MARK: - What VoiceOver says

    func testVoiceOverHearsTheWholeAnswerOnceWithoutItsMarks() async {
        api.turnEvents = [.delta("Сон **в нор"), .delta("ме**."), done]
        api.details[id] = stored("Как я спал?", answer: "Сон **в норме**.", status: ChatMessageDTO.completeStatus)
        ask("Как я спал?")
        await viewModel.awaitTurn()

        XCTAssertEqual(viewModel.announcement?.text, "Ответ готов. Сон в норме.")
        XCTAssertEqual(viewModel.announcement?.id, 1, "said once, not with every piece")
    }

    func testVoiceOverHearsWhyThereIsNoAnswer() async {
        api.turnFailure = APIClientError.transport(code: -1009)
        ask("Как я спал?")
        await viewModel.awaitTurn()
        XCTAssertEqual(viewModel.announcement?.text, "Нет связи с сервером")

        api.turnFailure = nil
        api.turnEvents = [.error(code: "turn_timeout")]
        ask("Что потренировать?")
        await viewModel.awaitTurn()
        XCTAssertEqual(viewModel.announcement?.text, ChatViewModel.turnErrorText["turn_timeout"])
    }

    // MARK: - An answer the server holds open

    func testTheFieldOpensByItselfWhenTheServerClosesTheAnswer() async {
        api.details[id] = stored("Как я спал?", answer: "", status: ChatMessageDTO.streamingStatus)
        await viewModel.refresh()
        viewModel.draft = "Следующий"
        XCTAssertTrue(viewModel.isStuck)

        api.details[id] = stored("Как я спал?", answer: "Хорошо", status: ChatMessageDTO.completeStatus)
        await waitUntil { !viewModel.isStuck }

        XCTAssertTrue(viewModel.canSend)
        XCTAssertEqual(answersOnScreen, ["Хорошо"])
        XCTAssertTrue(api.resetIDs.isEmpty)
    }

    func testAnOpenAnswerIsReadAgainOnlyWhileThePersonLooks() async {
        api.details[id] = stored("Как я спал?", answer: "", status: ChatMessageDTO.streamingStatus)
        await viewModel.refresh()
        await waitUntil { api.readCount > 4 }

        viewModel.isWatched = false
        try? await Task.sleep(for: .milliseconds(40))
        let reads = api.readCount
        try? await Task.sleep(for: .milliseconds(100))
        XCTAssertEqual(api.readCount, reads, "nobody looks, the phone and the server rest")
        await viewModel.refresh()
        try? await Task.sleep(for: .milliseconds(100))
        XCTAssertEqual(api.readCount, reads + 1, "one read asked for is one read")

        viewModel.isWatched = true
        api.details[id] = stored("Как я спал?", answer: "Хорошо", status: ChatMessageDTO.completeStatus)
        await waitUntil { !viewModel.isStuck }
        XCTAssertEqual(answersOnScreen, ["Хорошо"])
    }

    func testAnOpenAnswerIsNotReadBehindAnotherTabOrInTheBackground() async throws {
        api.details[id] = stored("Как я спал?", answer: "", status: ChatMessageDTO.streamingStatus)
        let tabs = TabsModel()
        let window = try host(TabsWithChat(tabs: tabs, chat: viewModel))
        defer { window.isHidden = true }
        await waitUntil { viewModel.isStuck }
        let ways: [(String, away: () -> Void, back: () -> Void)] = [
            ("another tab", { tabs.selected = 1 }, { tabs.selected = 0 }),
            ("background", { tabs.phase = .background }, { tabs.phase = .active }),
        ]
        for (name, away, back) in ways {
            let seen = api.readCount
            await waitUntil { api.readCount > seen + 3 }

            away()
            try? await Task.sleep(for: .milliseconds(300))
            let reads = api.readCount
            try? await Task.sleep(for: .milliseconds(200))
            XCTAssertEqual(api.readCount, reads, name)

            back()
            await waitUntil { api.readCount > reads + 3 }
            XCTAssertGreaterThan(api.readCount, reads + 3, "\(name): once back, the wait goes on")
        }
    }

    func testAReadThatEndsDuringTheAnswerDoesNotCallItStuck() async {
        var isHeld = true
        api.onRead = { while isHeld { try? await Task.sleep(for: .milliseconds(5)) } }
        let reading = Task { await viewModel.refresh() }
        await waitUntil { api.readCount == 2 }
        await startRunningTurn()
        api.details[id] = stored("Как я спал?", answer: "", status: ChatMessageDTO.streamingStatus)
        isHeld = false
        await reading.value

        XCTAssertFalse(viewModel.isStuck, "this is the answer on screen, nothing to reset")
        XCTAssertTrue(viewModel.isTurnRunning)
        XCTAssertEqual(questionsOnScreen, ["Как я спал?"])
        XCTAssertEqual(answersOnScreen, ["Хоро"])
        XCTAssertNil(viewModel.announcement, "the answer is announced once, when it ends here")
    }

    func testAfterAResetTheOldRefusalIsGoneAndTheQuestionCanBeSent() async {
        api.turnFailure = ChatTurnRefusal(status: 409, code: nil)
        api.details[id] = stored("Из браузера", answer: "", status: ChatMessageDTO.streamingStatus)
        ask("Как я спал?")
        await viewModel.awaitTurn()
        XCTAssertEqual(viewModel.turn?.failure, ChatViewModel.turnInFlightText)

        await viewModel.reset()

        XCTAssertNotEqual(viewModel.turn?.failure, ChatViewModel.turnInFlightText, "there is nothing to reset any more")
        XCTAssertEqual(viewModel.repeatableQuestion, "Как я спал?")
        XCTAssertEqual(viewModel.draft, "Как я спал?")
    }

    // MARK: - Leaving the screen

    func testTheMicrophoneStopsWithTheTabAndTheWordsStay() async throws {
        let tabs = TabsModel()
        let window = try host(TabsWithChat(tabs: tabs, chat: viewModel))
        defer { window.isHidden = true }
        try? await Task.sleep(for: .milliseconds(200))
        await viewModel.dictation.start()
        speech.emit("Как я спал?")
        await waitUntil { viewModel.dictation.interim == "Как я спал?" }

        tabs.selected = 1
        await waitUntil { !viewModel.dictation.isListening }
        // Still listening is the failure above; its last phrase would be waited for without end.
        guard !viewModel.dictation.isListening else { return }
        await viewModel.dictation.finished()

        XCTAssertEqual(speech.stopCount, 1)
        XCTAssertEqual(viewModel.draft, "Как я спал?")
    }

    func testTheFaceIDLockDoesNotTakeTheDraft() {
        // The lock removes the whole tab bar with the model it owns; unlocking builds it again.
        var chat: ChatViewModel? = .live()
        chat?.draft = "надиктовано до замка"
        chat = nil

        let unlocked = ChatViewModel.live()
        XCTAssertEqual(unlocked.draft, "надиктовано до замка")
        unlocked.draft = ""
    }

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

    private func picture(_ view: some View) throws -> Data {
        try XCTUnwrap(ImageRenderer(content: view.frame(width: 320)).uiImage?.pngData())
    }

    private func picture(
        of text: String, role: String = ChatMessageDTO.assistantRole, status: String = ChatMessageDTO.completeStatus
    ) throws -> Data {
        let message = ChatTestData.message(id: 1, seq: 1, role: role, content: text, status: status)
        return try picture(ChatMessageRow(message: message, plan: nil, viewModel: viewModel))
    }

    func testTheWordsOfThePersonAreShownAsTheyWereWritten() throws {
        let person = ChatMessageDTO.userRole
        XCTAssertEqual(try picture(of: "**100**", role: person), try picture(of: "**100**", role: person))
        XCTAssertNotEqual(
            try picture(of: "**100**", role: person), try picture(of: "__100__", role: person),
            "marks read as bold would look the same"
        )
    }

    func testAnAnswerCutInTheMiddleShowsNoRawMarks() throws {
        for status in [ChatMessageDTO.interruptedStatus, ChatMessageDTO.failedStatus, ChatMessageDTO.streamingStatus] {
            XCTAssertEqual(try picture(of: "а **шаг", status: status), try picture(of: "а **шаг**", status: status), status)
        }
        var cut = ChatViewModel.Turn(id: 1, question: "x", text: "а **шаг", end: .failed("Нет связи"))
        let shown = try picture(ChatTurnView(turn: cut, showsQuestion: false))
        cut.text = "а **шаг**"
        XCTAssertEqual(shown, try picture(ChatTurnView(turn: cut, showsQuestion: false)))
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
        api.turnEvents = [.delta("Хорошо"), done]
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
    /// A window of a test is not told the phase of the app.
    @Published var phase = ScenePhase.active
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
        .environment(\.scenePhase, tabs.phase)
    }
}
