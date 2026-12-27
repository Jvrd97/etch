// [review:need-review] PHASE-01/212, PHASE-03/329
// summary: chat bubbles — a stored message (user, assistant with status note, retrievals and plan card, system note) and the live bubble of the running turn with what the model is busy with
// summary: PHASE-03/329 — an answer is drawn as Markdown blocks, the person's own words exactly as written, a long press on a bubble copies its text, rows take plain values so a growing answer redraws only itself
import SwiftUI
import UIKit

private struct Bubble<Content: View>: View {
    enum Side {
        case person
        case model
    }

    let side: Side
    /// What "Копировать" puts on the clipboard: the text as the server keeps it.
    let source: String
    @ViewBuilder let content: Content

    private var shape: RoundedRectangle { RoundedRectangle(cornerRadius: DS.Radius.card, style: .continuous) }

    var body: some View {
        content
            .padding(.horizontal, DS.Spacing.lg)
            .padding(.vertical, DS.Spacing.md)
            .background(side == .person ? DS.Palette.lime.opacity(0.18) : DS.Palette.card)
            .clipShape(shape)
            .overlay(
                shape.stroke(side == .person ? DS.Palette.lime.opacity(0.4) : DS.Palette.cardStroke, lineWidth: 1)
            )
            .contentShape(.contextMenuPreview, shape)
            .contextMenu {
                Button {
                    UIPasteboard.general.string = source
                } label: {
                    Label("Копировать", systemImage: "doc.on.doc")
                }
            }
    }
}

private struct QuestionBubble: View {
    let text: String

    var body: some View {
        Bubble(side: .person, source: text) {
            // Not Markdown: a person who writes "100*5*3" means the stars.
            Text(verbatim: text)
                .font(DS.Typography.body)
                .foregroundStyle(DS.Palette.textPrimary)
        }
        .padding(.leading, DS.Spacing.xxl)
        .frame(maxWidth: .infinity, alignment: .trailing)
        .accessibilityIdentifier("chat.question")
    }
}

private struct AnswerBubble: View {
    let text: String
    /// An answer still arriving, or cut in the middle, may end inside a mark.
    let isComplete: Bool

    var body: some View {
        Bubble(side: .model, source: text) {
            ChatMarkdownView(source: text, isComplete: isComplete)
        }
        .accessibilityIdentifier("chat.answer")
    }
}

/// One stored message.
struct ChatMessageRow: View {
    let message: ChatMessageDTO
    let plan: ChatPlanDTO?
    /// Not observed here: the plan card watches it, and a bubble has nothing to watch.
    let viewModel: ChatViewModel

    var body: some View {
        switch message.role {
        case ChatMessageDTO.userRole:
            QuestionBubble(text: message.content)
        case ChatMessageDTO.systemNoteRole:
            Text(message.content)
                .font(DS.Typography.caption)
                .foregroundStyle(DS.Palette.textSecondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity)
        default:
            assistant
        }
    }

    private var assistant: some View {
        VStack(alignment: .leading, spacing: DS.Spacing.sm) {
            if !message.content.isEmpty {
                AnswerBubble(text: message.content, isComplete: message.status == ChatMessageDTO.completeStatus)
            }
            if let note = ChatViewModel.note(for: message) {
                Text(note)
                    .font(DS.Typography.caption)
                    // Stopping is the person's own choice, nothing to warn about.
                    .foregroundStyle(message.status == ChatMessageDTO.interruptedStatus ? DS.Palette.textSecondary : DS.Palette.warning)
            }
            if let retrievals = message.retrievals, !retrievals.isEmpty {
                Text("Читал данные: " + retrievals.map { "\($0.queryName) (\($0.rowCount))" }.joined(separator: ", "))
                    .font(DS.Typography.caption)
                    .foregroundStyle(DS.Palette.textSecondary)
            }
            if let plan {
                ChatPlanCardView(plan: plan, viewModel: viewModel)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// A turn held in memory: the question just sent and the answer as it arrives, or as far as it came.
struct ChatTurnView: View {
    let turn: ChatViewModel.Turn
    let showsQuestion: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: DS.Spacing.sm) {
            if showsQuestion {
                QuestionBubble(text: turn.question)
            }
            if !turn.text.isEmpty {
                AnswerBubble(text: turn.text, isComplete: turn.isWhole)
            }
            switch turn.end {
            case .failed(let failure):
                Text(failure)
                    .font(DS.Typography.caption)
                    .foregroundStyle(DS.Palette.danger)
                    .accessibilityIdentifier("chat.failure")
            case .stopped:
                Text("Остановлено")
                    .font(DS.Typography.caption)
                    .foregroundStyle(DS.Palette.textSecondary)
            case .unread:
                EmptyView()
            case nil:
                HStack(spacing: DS.Spacing.sm) {
                    ProgressView()
                        .tint(DS.Palette.lime)
                    Text(progressLabel)
                        .font(DS.Typography.caption)
                        .foregroundStyle(DS.Palette.textSecondary)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var progressLabel: String {
        switch turn.activity {
        case .waiting:
            return turn.retrievalCount > 0 ? "Смотрит данные (\(turn.retrievalCount))…" : "Ждёт ответа…"
        case .thinking:
            return "Думает…"
        case .writing:
            return "Пишет ответ…"
        case .acting(let tool):
            return tool.map { "Работает: \($0)…" } ?? "Работает…"
        }
    }
}
