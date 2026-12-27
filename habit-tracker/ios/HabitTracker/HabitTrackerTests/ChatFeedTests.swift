// [review:need-review] PHASE-03/329
// summary: tests for the chat feed — a question repeated after a failed or cut-off answer is on screen once, text that came is never hidden, and equal questions with whole answers stay apart
import XCTest
@testable import HabitTracker

final class ChatFeedTests: XCTestCase {
    private func question(_ seq: Int, _ text: String = "Как я спал?") -> ChatMessageDTO {
        ChatTestData.message(id: seq, seq: seq, role: ChatMessageDTO.userRole, content: text)
    }

    private func answer(_ seq: Int, _ text: String, _ status: String = ChatMessageDTO.completeStatus) -> ChatMessageDTO {
        ChatTestData.message(id: seq, seq: seq, content: text, status: status)
    }

    private func ids(_ messages: [ChatMessageDTO], turns: [ChatViewModel.Turn] = []) -> [String] {
        ChatFeed.rows(messages: messages, turns: turns).map(\.id)
    }

    func testAnEmptyFailedAttemptGivesWayToTheRepeat() {
        XCTAssertEqual(
            ids([question(1), answer(2, "", "failed"), question(3), answer(4, "", "interrupted"), question(5), answer(6, "Хорошо")]),
            ["message-1", "message-6"]
        )
    }

    func testTextThatCameIsNotHiddenByTheRepeat() {
        XCTAssertEqual(
            ids([question(1), answer(2, "Хоро", "interrupted"), question(3), answer(4, "Хорошо")]),
            ["message-1", "message-2", "message-4"]
        )
    }

    func testAnEqualQuestionAfterAWholeAnswerIsANewQuestion() {
        XCTAssertEqual(
            ids([question(1), answer(2, "Хорошо"), question(3), answer(4, "Хорошо")]),
            ["message-1", "message-2", "message-3", "message-4"]
        )
    }

    func testAnotherQuestionAfterAFailureKeepsBoth() {
        XCTAssertEqual(
            ids([question(1), answer(2, "", "failed"), question(3, "Что пропустил?"), answer(4, "Воду")]),
            ["message-1", "message-2", "message-3", "message-4"]
        )
    }

    func testARunningRepeatStandsUnderTheStoredQuestion() {
        let rows = ChatFeed.rows(
            messages: [question(1), answer(2, "", "failed")], turns: [ChatViewModel.Turn(id: 1, question: "Как я спал?")]
        )
        XCTAssertEqual(rows.map(\.id), ["message-1", "turn-1"])
        guard case .turn(_, let showsQuestion) = rows[1].content else { return XCTFail("expected the turn") }
        XCTAssertFalse(showsQuestion)
    }
}
