// [review:need-review] PHASE-01/213, PHASE-01/208, PHASE-03/227, PHASE-03/230, PHASE-03/250, PHASE-03/329
// summary: day-summary screen — pick the day (today by default, the project's chevron navigator), speak or type it, parse it into a draft (cancellable), review it with every row switchable, then write the checked part; dictation stops when the app leaves the foreground; the screen cannot be left over an unconfirmed write without asking (the sheet: Close button, swipe off; the pushed page: own Back button, swipe back off); an already-applied key (409) ends in a card, not a dead retry button; no NavigationStack of its own; on the More stack a retainer keeps a model with an unconfirmed write across a pop the system makes on its own, and the screen tells the root it must not be popped, each instance under its own token (#230, #250); the retainer adopts the model the screen shows and lets it go after an ordinary exit; the two-finger escape asks like the screen's own Back; the Today sheet hands Today its callback only when the sheet sent a write (applied, 409 or a Close over an unanswered one), so a plain Close leaves Today as it was; a late answer of an old sheet's write closes only its own sheet, and a second close does not forget the first (VoiceDayPresentation, #250)
// summary: PHASE-03/329 — the live words form inside the text field, lime bars show that the phone hears, a refused microphone leads to iOS Settings; both screens open the story that is not written yet, also after the Face ID lock, and one of an earlier day says whose it is and offers to start today's
import SwiftUI

/// The page pushed from More. It owns its view model, so leaving it drops the idempotency key of a
/// write that may have landed: Back (and the swipe, which goes with the hidden button) asks first.
struct DailySummaryView: View {
    @StateObject private var viewModel: DailySummaryViewModel
    @Environment(\.dismiss) private var dismiss
    @Environment(\.moreLeaveHold) private var leaveHold
    @State private var asksToLeave = false
    /// This instance's name in the root's set of holders: an old instance going away cannot lift the hold of a new one.
    @State private var holdToken = UUID()
    private let retainer: DailySummaryRetainer

    /// The model outlives a pop the system makes on its own (see `AppNavigation`): the retainer
    /// builds it and hands it back to the next visit while its story is not written.
    init(retainer: DailySummaryRetainer) {
        self.retainer = retainer
        _viewModel = StateObject(wrappedValue: retainer.model())
    }

    var body: some View {
        DailySummaryContent(viewModel: viewModel, retainer: retainer)
            .navigationBarBackButtonHidden(viewModel.closeNeedsConfirmation)
            .toolbar {
                if viewModel.closeNeedsConfirmation {
                    ToolbarItem(placement: .topBarLeading) {
                        Button { asksToLeave = true } label: {
                            Label("Назад", systemImage: "chevron.backward")
                        }
                        .accessibilityIdentifier("dailySummary.back")
                    }
                }
            }
            .holdsMoreScreen(viewModel.closeNeedsConfirmation, token: holdToken)
            // The two-finger Z gesture pops a pushed page; with the page's own Back standing in for
            // the system one it must ask the same question.
            .accessibilityAction(.escape) {
                if viewModel.closeNeedsConfirmation { asksToLeave = true } else { dismiss() }
            }
            .onAppear { retainer.adopt(viewModel) }
            .onDisappear { retainer.screenLeft(viewModel) }
            .unconfirmedWriteDialog(isPresented: $asksToLeave, leaveTitle: "Выйти без проверки") {
                // The person chose this: let the stack pop, and let the next visit start clean.
                leaveHold.release(holdToken)
                retainer.release(viewModel)
                dismiss()
            }
    }
}

/// The screen itself, for whoever owns the view model.
struct DailySummaryContent: View {
    @ObservedObject var viewModel: DailySummaryViewModel
    let retainer: DailySummaryRetainer
    @FocusState private var textFocused: Bool
    @Environment(\.scenePhase) private var scenePhase

    private static let fieldMinHeight: CGFloat = 156
    /// How far `UITextView` keeps its text from its own edges.
    private static let editorTextInset = CGSize(width: 5, height: 8)

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: DS.Spacing.lg) {
                if viewModel.applyState.isWritten {
                    appliedCard
                } else {
                    if let line = viewModel.leftoverLine { leftoverCard(line) }
                    dayNavigator
                    dictationControls
                    transcriptField
                    draftSection
                }
            }
            .padding(DS.Spacing.lg)
        }
        .scrollDismissesKeyboard(.interactively)
        .navigationTitle("Рассказать день")
        .navigationBarTitleDisplayMode(.inline)
        .dsScreenBackground()
        .task { await viewModel.loadCategories() }
        .onDisappear {
            viewModel.dictation.stop()
            viewModel.cancelDraft()
        }
        .onChange(of: scenePhase) { _, phase in
            if phase != .active { viewModel.dictation.stopForBackground() }
        }
    }

    // MARK: - Day

    private func leftoverCard(_ line: String) -> some View {
        Card {
            VStack(alignment: .leading, spacing: DS.Spacing.sm) {
                Text(line)
                    .font(DS.Typography.card)
                    .foregroundStyle(DS.Palette.textPrimary)
                    .accessibilityIdentifier("dailySummary.leftover")
                Text("Он откроется снова, когда запишете сегодняшний. Хранится, пока приложение не закрыто.")
                    .font(DS.Typography.caption)
                    .foregroundStyle(DS.Palette.textSecondary)
                Button("Начать за сегодня") { retainer.setAside(viewModel) }
                    .buttonStyle(LimeButtonStyle(prominent: false))
                    .frame(minHeight: 44)
                    .disabled(!viewModel.canChangeDay)
                    .opacity(viewModel.canChangeDay ? 1 : 0.4)
                    .accessibilityIdentifier("dailySummary.startToday")
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var dayNavigator: some View {
        HStack {
            Button { viewModel.showPreviousDay() } label: {
                Image(systemName: "chevron.left").frame(minWidth: 44, minHeight: 44)
            }
            .disabled(!viewModel.canChangeDay)
            .accessibilityLabel("Предыдущий день")
            Spacer()
            VStack(spacing: DS.Spacing.xs) {
                Text(DayFormat.title(of: viewModel.entryDate))
                    .font(DS.Typography.card)
                    .foregroundStyle(DS.Palette.textPrimary)
                // It would move an earlier story to today, next to a button that starts today's own.
                if !viewModel.isToday, viewModel.leftoverLine == nil {
                    Button("Сегодня") { viewModel.showToday() }
                        .font(DS.Typography.caption)
                        .disabled(!viewModel.canChangeDay)
                }
            }
            Spacer()
            Button { viewModel.showNextDay() } label: {
                Image(systemName: "chevron.right").frame(minWidth: 44, minHeight: 44)
            }
            .disabled(!viewModel.canShowNextDay)
            // The lime of the whole row hides that this one arrow is off on today.
            .opacity(viewModel.canShowNextDay || !viewModel.canChangeDay ? 1 : 0.3)
            .accessibilityLabel("Следующий день")
        }
        .foregroundStyle(DS.Palette.lime)
        .opacity(viewModel.canChangeDay ? 1 : 0.5)
        .accessibilityIdentifier("dailySummary.day")
    }

    // MARK: - Dictation

    private var dictationControls: some View {
        VStack(alignment: .leading, spacing: DS.Spacing.sm) {
            Button {
                textFocused = false
                Task { await viewModel.dictation.toggle() }
            } label: {
                HStack(spacing: DS.Spacing.md) {
                    Label(
                        viewModel.dictation.isListening ? "Слушаю, остановить" : "Говорить",
                        systemImage: viewModel.dictation.isListening ? "stop.fill" : "mic.fill"
                    )
                    if viewModel.dictation.isListening {
                        VoiceLevelBars(meter: viewModel.dictation.meter)
                    }
                }
            }
            .buttonStyle(LimeButtonStyle(prominent: !viewModel.dictation.isListening))
            .frame(minHeight: 44)
            .accessibilityIdentifier("dailySummary.dictate")

            if let problem = viewModel.dictation.problem {
                VoiceProblemView(problem: problem)
            }
        }
    }

    private var transcriptField: some View {
        VStack(alignment: .leading, spacing: DS.Spacing.sm) {
            Text("Что было за день")
                .font(DS.Typography.caption)
                .foregroundStyle(DS.Palette.textSecondary)
            Group {
                if viewModel.dictation.isLive {
                    VoiceLiveText(text: viewModel.transcript, dictation: viewModel.dictation) {
                        viewModel.dictation.commitNow()
                        textFocused = true
                    }
                    // The insets of the editor's own text, so the words do not move when it comes back.
                    .padding(.horizontal, DS.Spacing.sm + Self.editorTextInset.width)
                    .padding(.vertical, DS.Spacing.sm + Self.editorTextInset.height)
                } else {
                    transcriptEditor
                }
            }
            .frame(maxWidth: .infinity, minHeight: Self.fieldMinHeight, alignment: .topLeading)
            .background(DS.Palette.surface)
            .clipShape(RoundedRectangle(cornerRadius: DS.Radius.control, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: DS.Radius.control, style: .continuous)
                    .stroke(viewModel.dictation.isListening ? DS.Palette.lime.opacity(0.5) : DS.Palette.cardStroke, lineWidth: 1)
            )
        }
    }

    private var transcriptEditor: some View {
        ZStack(alignment: .topLeading) {
            TextEditor(text: $viewModel.transcript)
                .focused($textFocused)
                .scrollContentBackground(.hidden)
                .font(DS.Typography.body)
                .foregroundStyle(DS.Palette.textPrimary)
                .frame(minHeight: Self.fieldMinHeight - 2 * DS.Spacing.sm)
                .padding(DS.Spacing.sm)
                .accessibilityIdentifier("dailySummary.transcript")
            if viewModel.transcript.isEmpty {
                Text("Например: съел борщ и котлету, отжался 30 раз")
                    .font(DS.Typography.body)
                    .foregroundStyle(DS.Palette.textDisabled)
                    .padding(.horizontal, DS.Spacing.sm + Self.editorTextInset.width)
                    .padding(.vertical, DS.Spacing.sm + Self.editorTextInset.height)
                    .allowsHitTesting(false)
            }
        }
    }

    // MARK: - Draft and apply

    @ViewBuilder
    private var draftSection: some View {
        switch viewModel.draftState {
        case .idle:
            parseButton("Разобрать день")
        case .loading:
            VStack(spacing: DS.Spacing.md) {
                ProgressView("Разбираю день")
                    .tint(DS.Palette.lime)
                Button("Отменить") { viewModel.cancelDraft() }
                    .buttonStyle(LimeButtonStyle(prominent: false))
                    .frame(minHeight: 44)
                    .accessibilityIdentifier("dailySummary.cancelDraft")
            }
            .frame(maxWidth: .infinity)
        case .failure(let message):
            Text(message)
                .font(DS.Typography.caption)
                .foregroundStyle(DS.Palette.danger)
                .accessibilityIdentifier("dailySummary.draftError")
            parseButton("Разобрать день")
        case .done(let plan):
            if plan.isEmpty {
                Text("Модель не нашла в тексте ничего для записи. Расскажите подробнее.")
                    .font(DS.Typography.body)
                    .foregroundStyle(DS.Palette.textSecondary)
                parseButton("Разобрать день")
            } else {
                DayPlanPreview(plan: plan, viewModel: viewModel)
                applyControls
                parseButton("Пересобрать план", prominent: false)
            }
        }
    }

    private func parseButton(_ title: String, prominent: Bool = true) -> some View {
        Button(title) {
            textFocused = false
            Task { await viewModel.generate() }
        }
        .buttonStyle(LimeButtonStyle(prominent: prominent))
        .frame(minHeight: 44)
        .disabled(!viewModel.canGenerate)
        .opacity(viewModel.canGenerate ? 1 : 0.4)
        .accessibilityIdentifier("dailySummary.parse")
    }

    @ViewBuilder
    private var applyControls: some View {
        if case .failure(let message) = viewModel.applyState {
            Text(message)
                .font(DS.Typography.caption)
                .foregroundStyle(DS.Palette.danger)
                .accessibilityIdentifier("dailySummary.applyError")
        }
        Button(applyTitle) {
            Task { await viewModel.apply() }
        }
        .buttonStyle(LimeButtonStyle())
        .frame(minHeight: 44)
        .disabled(!viewModel.canApply)
        .opacity(viewModel.canApply ? 1 : 0.4)
        .accessibilityIdentifier("dailySummary.apply")
    }

    private var applyTitle: String {
        if viewModel.applyState == .applying { return "Записываю" }
        let verb = viewModel.applyIsUnconfirmed ? "Повторить запись" : "Записать"
        return "\(verb) (\(viewModel.enabledCount))"
    }

    private var appliedCard: some View {
        Card {
            VStack(alignment: .leading, spacing: DS.Spacing.md) {
                Label(
                    viewModel.applyState == .alreadyApplied ? "Запись по этому плану уже прошла" : "День записан",
                    systemImage: "checkmark.circle.fill"
                )
                .font(DS.Typography.section)
                .foregroundStyle(DS.Palette.success)
                if viewModel.applyState == .alreadyApplied {
                    Text("Сервер уже принял этот план под тем же ключом, то есть день записан. Проверьте записи за день.")
                        .font(DS.Typography.caption)
                        .foregroundStyle(DS.Palette.textSecondary)
                        .accessibilityIdentifier("dailySummary.alreadyApplied")
                }
                Button("Рассказать ещё") { viewModel.reset() }
                    .buttonStyle(LimeButtonStyle(prominent: false))
                    .frame(minHeight: 44)
                    .accessibilityIdentifier("dailySummary.again")
            }
        }
    }
}

/// The button Today shows: opens the screen above in a sheet and closes it once the day is written.
/// Today is told when the sheet goes away only if the sheet sent a write — after the write, after a
/// 409 (the day already holds the plan, but the sheet only says so), or after a Close that left a
/// write of unknown outcome behind. A sheet closed without one changed nothing: reading the day again
/// would swap Today for its loader and lose the scroll for no reason.
struct VoiceDayButton: View {
    var onDismiss: () -> Void = {}
    private let retainer = DailySummaryRetainer()
    /// The sheet's item and the model of the sheet that just went away, kept until `onDismiss` looks at it.
    @State private var presentation = VoiceDayPresentation()

    private var item: Binding<VoiceDaySession?> {
        Binding(
            get: { presentation.session },
            set: { if $0 == nil { presentation.close() } }
        )
    }

    var body: some View {
        Button {
            presentation.open(
                VoiceDaySession(
                    make: { onApplied in
                        let model = retainer.model()
                        model.onApplied = onApplied
                        return model
                    },
                    onApplied: { presentation.close(ifShowing: $0) }
                )
            )
        } label: {
            Label("Рассказать день", systemImage: "mic.fill")
        }
        .buttonStyle(LimeButtonStyle(prominent: false))
        .frame(minHeight: 44)
        .accessibilityIdentifier("today.voiceDay")
        .sheet(item: item, onDismiss: sheetDismissed) { session in
            VoiceDaySheet(viewModel: session.model, retainer: retainer, close: { presentation.close() })
        }
    }

    private func sheetDismissed() {
        let owes = VoiceDayDismissal.shouldReloadToday(after: presentation.takeDismissedModel())
        if owes { onDismiss() }
    }
}

/// One opening of the sheet: the model it works on, under an identity of its own.
final class VoiceDaySession: Identifiable {
    let model: DailySummaryViewModel

    /// `make` builds the model around the callback the session hands it; the callback names this
    /// session, so a late answer of an old sheet can tell whose sheet it is.
    init(
        make: (_ onApplied: @escaping () -> Void) -> DailySummaryViewModel,
        onApplied: @escaping (VoiceDaySession) -> Void
    ) {
        let handle = WeakSession()
        model = make { if let session = handle.session { onApplied(session) } }
        handle.session = self
    }

    private final class WeakSession {
        weak var session: VoiceDaySession?
    }
}

/// Which sheet is up, and which model just went away. A value type so the order of closes is testable
/// without a view.
@MainActor
struct VoiceDayPresentation {
    private(set) var session: VoiceDaySession?
    private var dismissedModel: DailySummaryViewModel?

    mutating func open(_ session: VoiceDaySession) {
        self.session = session
    }

    /// The sheet goes away, by a button, a swipe or the answer of its write. Closing twice in a row
    /// (Close during the write, then its answer) must not forget the first close.
    mutating func close() {
        guard let current = session else { return }
        dismissedModel = current.model
        session = nil
    }

    /// An answer from the write of `session`: it closes that sheet and no other. An old sheet's late
    /// answer must not close the one opened after it.
    mutating func close(ifShowing answered: VoiceDaySession) {
        if session === answered { close() }
    }

    /// The model the sheet's `onDismiss` looks at, once.
    mutating func takeDismissedModel() -> DailySummaryViewModel? {
        defer { dismissedModel = nil }
        return dismissedModel
    }
}

/// Whether Today owes a re-read when the voice sheet goes away.
enum VoiceDayDismissal {
    /// Only a sheet that sent a write may have changed the day; a sheet closed without one, or one that
    /// never opened, leaves Today as it was.
    @MainActor
    static func shouldReloadToday(after model: DailySummaryViewModel?) -> Bool {
        model?.mayHaveChangedTheDay ?? false
    }
}

/// The sheet knows from the view model when closing would lose the key of a write that may
/// have landed. A swipe cannot be intercepted to ask, so it is switched off for that case and the
/// Close button asks instead.
private struct VoiceDaySheet: View {
    @ObservedObject var viewModel: DailySummaryViewModel
    @State private var asksToClose = false
    let retainer: DailySummaryRetainer
    let close: () -> Void

    var body: some View {
        NavigationStack {
            DailySummaryContent(viewModel: viewModel, retainer: retainer)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Закрыть") {
                            if viewModel.closeNeedsConfirmation { asksToClose = true } else { close() }
                        }
                        .accessibilityIdentifier("dailySummary.close")
                    }
                }
        }
        .interactiveDismissDisabled(viewModel.closeNeedsConfirmation)
        .onAppear { retainer.adopt(viewModel) }
        .onDisappear { retainer.screenLeft(viewModel) }
        .unconfirmedWriteDialog(isPresented: $asksToClose, leaveTitle: "Закрыть без проверки") {
            retainer.release(viewModel)
            close()
        }
    }
}

private extension View {
    /// Leaving drops the key of a write that may have landed: the next retelling would write the
    /// day a second time.
    func unconfirmedWriteDialog(
        isPresented: Binding<Bool>, leaveTitle: String, leave: @escaping () -> Void
    ) -> some View {
        confirmationDialog("Запись не подтверждена", isPresented: isPresented, titleVisibility: .visible) {
            Button(leaveTitle, role: .destructive, action: leave)
            Button("Остаться", role: .cancel) {}
        } message: {
            Text("Запись могла пройти. Если выйти и рассказать день снова, он запишется второй раз. Сначала проверьте записи за день.")
        }
    }
}
