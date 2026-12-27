// [review:need-review] PHASE-03/329
// summary: shared voice views — the live text that takes the place of a text field while the phone listens, and the reason dictation is off with a way into iOS Settings when that is what helps
import SwiftUI

/// The text of a field while the phone listens: what is written, then the forming phrase in its place.
/// A field cannot dim a part of its text, so this stands in for it; a tap stops and gives the field back.
struct VoiceLiveText: View {
    let text: String
    @ObservedObject var dictation: Dictation
    let edit: () -> Void

    private static let prompt = "Слушаю…"

    var body: some View {
        ViewThatFits(in: .vertical) {
            words
            ScrollView { words }
                .defaultScrollAnchor(.bottom)
        }
        .contentShape(Rectangle())
        .onTapGesture(perform: edit)
        .accessibilityElement(children: .combine)
        .accessibilityHint("Нажмите дважды, чтобы остановить диктовку и править текст")
        .accessibilityAddTraits(.isButton)
        .accessibilityIdentifier("voice.liveText")
    }

    @ViewBuilder
    private var words: some View {
        Group {
            if text.isEmpty && dictation.interim.isEmpty {
                Text(Self.prompt).foregroundStyle(DS.Palette.textSecondary)
            } else {
                Text(VoiceText.live(text, forming: dictation.interim))
            }
        }
        .font(DS.Typography.body)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Why the microphone is off. Access can only be given back in iOS Settings, so the way there is one tap.
struct VoiceProblemView: View {
    let problem: Dictation.Problem
    @Environment(\.openURL) private var openURL

    var body: some View {
        VStack(alignment: .leading, spacing: DS.Spacing.xs) {
            Text(problem.text)
                .font(DS.Typography.caption)
                .foregroundStyle(DS.Palette.warning)
                .accessibilityIdentifier("voice.problem")
            if problem.opensSettings {
                Button("Открыть Настройки") {
                    if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                }
                .font(DS.Typography.caption)
                .foregroundStyle(DS.Palette.lime)
                .frame(minHeight: 44)
                .accessibilityIdentifier("voice.openSettings")
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
