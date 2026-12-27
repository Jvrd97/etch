// [review:need-review] PHASE-03/329
// summary: the input row of the chat — a field that stays open while an answer runs, a microphone that writes into it and never sends, and one round button that is "Отправить" or, while an answer runs, "Стоп"
import SwiftUI

struct ChatComposer: View {
    @ObservedObject var viewModel: ChatViewModel
    @FocusState private var isFocused: Bool
    @ScaledMetric(relativeTo: .body) private var liveTextLimit: CGFloat = 110

    private static let buttonSide: CGFloat = 44

    var body: some View {
        VStack(alignment: .leading, spacing: DS.Spacing.sm) {
            if let problem = viewModel.dictation.problem {
                VoiceProblemView(problem: problem)
            }
            HStack(alignment: .bottom, spacing: DS.Spacing.sm) {
                HStack(alignment: .bottom, spacing: 0) {
                    field
                        .padding(.leading, DS.Spacing.lg)
                        .padding(.vertical, DS.Spacing.md)
                        .frame(maxWidth: .infinity, minHeight: Self.buttonSide, alignment: .leading)
                    microphone
                }
                .background(DS.Palette.surface)
                .clipShape(RoundedRectangle(cornerRadius: DS.Radius.card, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: DS.Radius.card, style: .continuous)
                        .stroke(viewModel.dictation.isListening ? DS.Palette.lime.opacity(0.5) : DS.Palette.cardStroke, lineWidth: 1)
                )
                action
            }
        }
        .padding(.horizontal, DS.Spacing.lg)
        .padding(.vertical, DS.Spacing.sm)
        .background(DS.Palette.background)
    }

    @ViewBuilder
    private var field: some View {
        if viewModel.dictation.isLive {
            VoiceLiveText(text: viewModel.draft, dictation: viewModel.dictation) {
                viewModel.dictation.commitNow()
                isFocused = true
            }
            .frame(maxHeight: liveTextLimit)
            .fixedSize(horizontal: false, vertical: true)
        } else {
            TextField("Сообщение", text: $viewModel.draft, axis: .vertical)
                .lineLimit(1...5)
                .textFieldStyle(.plain)
                .font(DS.Typography.body)
                .foregroundStyle(DS.Palette.textPrimary)
                .focused($isFocused)
                .accessibilityIdentifier("chat.field")
        }
    }

    private var microphone: some View {
        Button {
            isFocused = false
            Task { await viewModel.dictation.toggle() }
        } label: {
            HStack(spacing: DS.Spacing.sm) {
                if viewModel.dictation.isListening {
                    VoiceLevelBars(meter: viewModel.dictation.meter)
                }
                Image(systemName: viewModel.dictation.isListening ? "mic.fill" : "mic")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(viewModel.dictation.isListening ? DS.Palette.lime : DS.Palette.textSecondary)
            }
            .frame(minWidth: Self.buttonSide, minHeight: Self.buttonSide)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(.horizontal, DS.Spacing.xs)
        .accessibilityLabel(viewModel.dictation.isListening ? "Остановить диктовку" : "Диктовать")
        .accessibilityIdentifier("chat.dictate")
    }

    @ViewBuilder
    private var action: some View {
        if viewModel.isTurnRunning {
            round("stop.fill", label: "Стоп", isOn: true) { viewModel.stopTurn() }
                .accessibilityIdentifier("chat.stop")
        } else {
            round("arrow.up", label: "Отправить", isOn: viewModel.canSend) { viewModel.send() }
                .disabled(!viewModel.canSend)
                .accessibilityIdentifier("chat.send")
        }
    }

    private func round(_ image: String, label: String, isOn: Bool, run: @escaping () -> Void) -> some View {
        Button(action: run) {
            Image(systemName: image)
                .font(.system(size: 18, weight: .bold))
                .foregroundStyle(isOn ? Color.black : DS.Palette.textDisabled)
                .frame(width: Self.buttonSide, height: Self.buttonSide)
                .background(isOn ? DS.Palette.lime : DS.Palette.surface, in: Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }
}
