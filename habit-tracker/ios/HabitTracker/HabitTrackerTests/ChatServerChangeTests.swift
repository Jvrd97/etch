// [review:need-review] PHASE-03/329
// summary: tests for the chat when Settings name another server — the first one's conversation, draft, failed question, history and plans leave the screen and nothing of them is sent to the second, whether it is down, has no such conversation or has its own under the same number; a late answer of the first server lands nowhere
import XCTest
@testable import HabitTracker

@MainActor
final class ChatServerChangeTests: XCTestCase {
    private let id = 4
    private let planID = 9
    private let homeAddress = "http://home:8000"
    private let otherAddress = "http://other:8000"
    private var address = ""
    private var home: MockChatAPI!
    private var other: MockChatAPI!
    private var viewModel: ChatViewModel!

    override func setUp() async throws {
        home = MockChatAPI()
        other = MockChatAPI()
        address = homeAddress
        viewModel = ChatViewModel(
            apiProvider: { [unowned self] in address == homeAddress ? home : other },
            dictation: Dictation(speech: FakeSpeech()),
            settleDelays: ChatViewModel.testSettleDelays, stuckDelay: .milliseconds(10),
            server: { [unowned self] in address }
        )
        home.conversationsResult = .success([ChatTestData.conversation(id: id)])
        home.details[id] = rows("Как прошла неделя?", "Ровно", planId: planID)
        home.plansByID[planID] = ChatTestData.plan(id: planID)
    }

    override func tearDown() async throws {
        viewModel?.cancelTurn()
    }

    private func rows(
        _ question: String, _ answer: String, status: String = ChatMessageDTO.completeStatus, planId: Int? = nil
    ) -> [ChatMessageDTO] {
        [
            ChatTestData.message(id: 1, seq: 1, role: ChatMessageDTO.userRole, content: question),
            ChatTestData.message(id: 2, seq: 2, content: answer, status: status, planId: planId),
        ]
    }

    /// A conversation of the first server with everything the phone can hold of it: a plan, the list of the
    /// history, a question that left and was not answered, and words not sent yet.
    private func fillFromHome() async {
        await viewModel.refresh()
        await viewModel.loadHistory()
        home.turnEvents = [.delta("Хоро")]
        home.turnFailure = APIClientError.transport(code: -1005)
        viewModel.draft = "Как я спал?"
        viewModel.send()
        await viewModel.awaitTurn()
        viewModel.draft = "черновик"
        XCTAssertEqual(viewModel.repeatableQuestion, "Как я спал?")
        XCTAssertNotNil(viewModel.plans[planID])
    }

    private func moveToOther() { address = otherAddress }

    private func assertNothingOfHomeIsLeft(file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertFalse(viewModel.messages.contains { $0.content == "Ровно" }, file: file, line: line)
        XCTAssertNil(viewModel.turn, file: file, line: line)
        XCTAssertTrue(viewModel.earlierTurns.isEmpty, file: file, line: line)
        XCTAssertNil(viewModel.repeatableQuestion, file: file, line: line)
        XCTAssertEqual(viewModel.draft, "", file: file, line: line)
        XCTAssertTrue(viewModel.conversations.isEmpty, file: file, line: line)
        XCTAssertTrue(other.sentMessages.isEmpty, file: file, line: line)
        XCTAssertTrue(other.resetIDs.isEmpty, file: file, line: line)
    }

    // MARK: - Coming back to the chat

    func testAServerThatIsDownDoesNotShowTheConversationOfTheFirst() async {
        await fillFromHome()
        moveToOther()
        other.conversationsResult = .failure(APIClientError.transport(code: -1004))

        await viewModel.refresh()

        XCTAssertEqual(viewModel.screen, .failed("Нет связи с сервером"))
        XCTAssertTrue(viewModel.isConversationEmpty)
        XCTAssertTrue(viewModel.plans.isEmpty)
        assertNothingOfHomeIsLeft()

        other.conversationsResult = .success([ChatTestData.conversation(id: 3)])
        await viewModel.retry()
        XCTAssertEqual(viewModel.screen, .ready(conversationID: 3), "its own latest one, not the number of the first server")
    }

    func testAConversationTheOtherServerDoesNotHaveIsNotOpenedThere() async {
        await fillFromHome()
        moveToOther()
        other.conversationsResult = .success([ChatTestData.conversation(id: 3)])
        other.details[3] = rows("Что сегодня?", "Отдых")
        other.detailFailures[id] = APIClientError.unexpectedStatus(404)

        await viewModel.refresh()

        XCTAssertEqual(viewModel.screen, .ready(conversationID: 3))
        XCTAssertEqual(viewModel.messages.map(\.content), ["Что сегодня?", "Отдых"])
        XCTAssertNil(viewModel.notice)
        assertNothingOfHomeIsLeft()
    }

    func testTheSameNumberOnTheOtherServerIsAnotherConversation() async {
        await fillFromHome()
        moveToOther()
        other.conversationsResult = .success([ChatTestData.conversation(id: id)])
        other.details[id] = rows("Что сегодня?", "Отдых", planId: planID)
        other.plansByID[planID] = ChatTestData.plan(id: planID, status: ChatPlanDTO.dismissedStatus)

        await viewModel.refresh()

        XCTAssertEqual(viewModel.screen, .ready(conversationID: id))
        XCTAssertEqual(viewModel.messages.map(\.content), ["Что сегодня?", "Отдых"])
        XCTAssertEqual(viewModel.plans[planID]?.status, ChatPlanDTO.dismissedStatus, "the plan is this server's own")
        assertNothingOfHomeIsLeft()

        // The question the first server left unanswered is a new one here.
        viewModel.draft = "Как я спал?"
        viewModel.send()
        await viewModel.awaitTurn()
        XCTAssertEqual(other.sentMessages.map(\.content), ["Как я спал?"])
    }

    func testAnAnswerStillComingFromTheFirstServerIsCut() async {
        await viewModel.refresh()
        home.turnEvents = [.delta("Хоро")]
        home.holdTurnOpen = true
        viewModel.ask("Как я спал?")
        await waitUntil { viewModel.turn?.text == "Хоро" }
        moveToOther()
        other.conversationsResult = .success([ChatTestData.conversation(id: id)])

        await viewModel.refresh()

        await waitUntil { home.turnTerminated }
        XCTAssertTrue(home.turnTerminated)
        XCTAssertTrue(viewModel.isConversationEmpty)
        assertNothingOfHomeIsLeft()
    }

    func testALateReadOfTheFirstServerDoesNotLandInTheSameNumberOfTheOther() async {
        await viewModel.refresh()
        var isHeld = true
        home.onRead = { while isHeld { try? await Task.sleep(for: .milliseconds(5)) } }
        let reads = home.readCount
        let late = Task { await viewModel.refresh() }
        await waitUntil { home.readCount == reads + 1 }
        moveToOther()
        other.conversationsResult = .success([ChatTestData.conversation(id: id)])
        other.details[id] = rows("Что сегодня?", "Отдых")
        await viewModel.refresh()

        isHeld = false
        await late.value

        XCTAssertEqual(viewModel.messages.map(\.content), ["Что сегодня?", "Отдых"])
        XCTAssertTrue(viewModel.plans.isEmpty)
    }

    func testTheFirstServerNamedAgainBeforeTheChatIsOpenedLosesNothing() async {
        await fillFromHome()
        moveToOther()
        address = homeAddress

        await viewModel.refresh()

        XCTAssertEqual(viewModel.draft, "черновик")
        XCTAssertNotNil(viewModel.plans[planID])
    }

    // MARK: - Nothing leaves for the other server

    func testAQuestionOfTheFirstServerIsNotSentToTheOther() async {
        let ways: [(String, (ChatViewModel) -> Void)] = [
            ("send", { $0.send() }), ("repeat", { $0.repeatQuestion() }), ("ready question", { $0.ask("Как я спал?") }),
        ]
        for (name, send) in ways {
            address = homeAddress
            await viewModel.refresh()
            await fillFromHome()
            let sent = home.sentMessages.count
            moveToOther()
            other.conversationsResult = .success([ChatTestData.conversation(id: 3)])

            send(viewModel)
            await waitUntil { viewModel.screen == .ready(conversationID: 3) }

            XCTAssertEqual(viewModel.screen, .ready(conversationID: 3), name)
            XCTAssertEqual(home.sentMessages.count, sent, name)
            assertNothingOfHomeIsLeft()
        }
    }

    func testStopDoesNotResetTheOtherServersConversation() async {
        await viewModel.refresh()
        home.turnEvents = [.delta("Хоро")]
        home.holdTurnOpen = true
        viewModel.ask("Как я спал?")
        await waitUntil { viewModel.turn?.text == "Хоро" }
        home.details[id] = rows("Как я спал?", "", status: ChatMessageDTO.streamingStatus)

        viewModel.stopTurn()
        // The next question waits for the stopped one to be closed.
        viewModel.ask("Что потренировать?")
        moveToOther()
        try? await Task.sleep(for: .milliseconds(150))

        XCTAssertTrue(other.resetIDs.isEmpty)
        XCTAssertEqual(other.readCount, 0, "the number of the first server is not read on the other")
        XCTAssertTrue(other.sentMessages.isEmpty)
        XCTAssertEqual(home.sentMessages.map(\.content), ["Как я спал?"])
    }

    func testAPlanOfTheFirstServerIsNotAppliedOnTheOther() async {
        other.applyResults = [.failure(APIClientError.unexpectedStatus(409))]
        for act in [ChatViewModel.applyPlan, ChatViewModel.dismissPlan] {
            address = homeAddress
            await viewModel.refresh()
            XCTAssertNotNil(viewModel.plans[planID])
            moveToOther()

            await act(viewModel)(planID)

            XCTAssertTrue(other.applyKeys.isEmpty)
            XCTAssertTrue(other.dismissedPlans.isEmpty)
            XCTAssertTrue(viewModel.plans.isEmpty)
        }
    }

    func testAConversationOfTheFirstServerIsNotDeletedResetOrOpenedOnTheOther() async {
        await fillFromHome()
        moveToOther()
        other.conversationsResult = .success([ChatTestData.conversation(id: 3)])
        await viewModel.deleteConversation(id: id)
        XCTAssertTrue(other.deletedIDs.isEmpty)
        XCTAssertEqual(viewModel.conversations.map(\.id), [3], "the list on screen is the other server's now")

        address = homeAddress
        await viewModel.refresh()
        moveToOther()
        await viewModel.reset()
        XCTAssertTrue(other.resetIDs.isEmpty)

        address = homeAddress
        await viewModel.refresh()
        moveToOther()
        await viewModel.open(conversationID: 77)
        XCTAssertEqual(viewModel.screen, .ready(conversationID: 3), "a row of the old list names nothing here")
    }
}
