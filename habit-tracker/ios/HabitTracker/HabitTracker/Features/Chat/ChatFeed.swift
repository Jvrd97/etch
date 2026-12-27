// [review:need-review] PHASE-03/329
// summary: what the chat shows of its stored messages and the turns held in memory — a question asked again after a failed or cut-off answer stands on screen once, and the empty failed attempt it replaces is gone; a pure function, the stored conversation is not touched
import Foundation

enum ChatFeed {
    /// Closer to the end than this, the feed follows a growing answer.
    static let nearBottom: CGFloat = 80

    struct Row: Identifiable, Equatable {
        enum Content: Equatable {
            case message(ChatMessageDTO)
            /// `showsQuestion` is false when the same question already stands above.
            case turn(ChatViewModel.Turn, showsQuestion: Bool)
        }

        let content: Content

        var id: String {
            switch content {
            case .message(let message): return "message-\(message.id)"
            case .turn(let turn, _): return "turn-\(turn.id)"
            }
        }
    }

    static func rows(messages: [ChatMessageDTO], turns: [ChatViewModel.Turn]) -> [Row] {
        var builder = Builder()
        for message in messages { builder.add(message) }
        for turn in turns { builder.add(turn) }
        return builder.rows
    }

    private struct Builder {
        private(set) var rows: [Row] = []
        /// The last question while every answer to it so far has failed or was cut off.
        private var unanswered: String?
        private var attempts = 0
        /// Row of the last attempt when it brought no text: the next attempt takes its place.
        private var emptyAttempt: Int?

        mutating func add(_ message: ChatMessageDTO) {
            switch message.role {
            case ChatMessageDTO.userRole:
                guard !takesQuestion(message.content) else { return }
                rows.append(Row(content: .message(message)))
            case ChatMessageDTO.systemNoteRole:
                rows.append(Row(content: .message(message)))
            default:
                rows.append(Row(content: .message(message)))
                note(succeeded: message.status == ChatMessageDTO.completeStatus, isEmpty: message.content.isEmpty)
            }
        }

        mutating func add(_ turn: ChatViewModel.Turn) {
            let repeats = takesQuestion(turn.question)
            rows.append(Row(content: .turn(turn, showsQuestion: !repeats)))
            // A turn that shows its own question stays even when it brought no text.
            note(succeeded: turn.isAnswered, isEmpty: turn.text.isEmpty && repeats)
        }

        /// Whether `question` repeats the one already on screen; the empty attempt before it goes away.
        private mutating func takesQuestion(_ question: String) -> Bool {
            guard unanswered == question, attempts > 0 else {
                unanswered = question
                attempts = 0
                emptyAttempt = nil
                return false
            }
            if let emptyAttempt { rows.remove(at: emptyAttempt) }
            emptyAttempt = nil
            return true
        }

        private mutating func note(succeeded: Bool, isEmpty: Bool) {
            attempts += 1
            if succeeded { unanswered = nil }
            emptyAttempt = !succeeded && isEmpty ? rows.count - 1 : nil
        }
    }
}
