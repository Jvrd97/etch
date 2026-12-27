// [review:need-review] PHASE-01/213, PHASE-03/227, PHASE-03/230, PHASE-03/250, PHASE-03/329
// summary: day-summary flow state — dictation into an editable text (stopped by a call, a route change or the background), the day being told (today by default, a new Idempotency-Key per day), a cancellable draft, per-row opt-in (doubtful rows start off), the day's journal text (append/create by default, replace only on request), one idempotent apply per plan whose plan is frozen after an unanswered write (only a 400/422 proves nothing was written, a 401 changes nothing either way, a 409 ends the write as already applied); the day moved away from a plan drops the plan; closing the sheet over an unconfirmed write asks first; nothing reaches the server except the draft request until the person confirms; DailySummaryRetainer hands an unfinished story to the next visit (it adopts the model the screen shows and lets it go when there is nothing to lose); `mayHaveChangedTheDay` remembers that a write left the model, for whoever must read the day again
// summary: PHASE-03/329 — the microphone lives in the shared `Dictation`; this model owns the text it lands in, and every message is in Russian; a story told and not written yet waits in `UnfinishedDays`, one list per process, so the Face ID lock takes neither the words nor the key of an unanswered write; when Settings name another server the words and their day stay, the plan, its key and the names of categories go; a story of an earlier day that comes back says so and can be set aside for today's
import Combine
import Foundation

@MainActor
final class DailySummaryViewModel: ObservableObject {
    enum DraftState: Equatable {
        case idle
        case loading
        case done(DailySummaryDraftDTO)
        case failure(String)
    }

    enum ApplyState: Equatable {
        case idle
        case applying
        case failure(String)
        case applied
        /// The server met a key it had already applied: the write landed on an earlier attempt.
        case alreadyApplied

        /// The day holds this plan; nothing is left to write or to retry.
        var isWritten: Bool { self == .applied || self == .alreadyApplied }
    }

    static let notConfiguredMessage = "Укажите адрес сервера в Настройках"
    /// The LLM can answer for minutes on a long day; the same budget as the period analysis.
    static let draftTimeout: TimeInterval = 120

    /// The retelling. Typed or dictated, always editable: recognition mishears, and a text the
    /// person cannot fix is a day they give up on.
    @Published var transcript = ""
    @Published private(set) var draftState: DraftState = .idle
    @Published private(set) var applyState: ApplyState = .idle
    /// The day the retelling is filed under (`YYYY-MM-DD`), today unless the person moved it.
    @Published private(set) var entryDate: String
    @Published private(set) var metricEnabled: [Bool] = []
    @Published private(set) var checkEnabled: [Bool] = []
    /// The day's text ships by default: appending or creating loses nothing.
    @Published private(set) var journalEnabled = true
    /// Replacing drops the old text, so it is off until the person turns it on.
    @Published private(set) var journalReplace = false
    @Published private(set) var categories: [CategoryDTO] = []
    /// A write got no answer (timeout, dropped connection): it may have landed. The plan stays
    /// exactly as it was sent until a retry under the same key is answered.
    @Published private(set) var applyIsUnconfirmed = false

    /// The story was told on an earlier visit and handed to this one.
    @Published private var isLeftover = false

    /// A write left this model at least once, whatever came back, and a reset does not forget it:
    /// the day may hold something new. A sheet closed without it changed nothing and owes nobody a re-read.
    private(set) var mayHaveChangedTheDay = false

    let dictation: Dictation

    private let apiProvider: () -> DailySummaryAPI?
    private let server: () -> String
    /// The server the plan, the key of its write and the names of categories belong to.
    private var planServer: String
    private let dateFormatter: DateFormatter
    private let now: () -> Date
    /// The screen that shows the model now: a story kept through the lock comes back on another one.
    var onApplied: () -> Void
    private var applyKey = UUID().uuidString
    private var draftTask: Task<Void, Never>?
    private var dictationChanges: AnyCancellable?

    init(
        apiProvider: @escaping () -> DailySummaryAPI?,
        dictation: Dictation,
        timeZone: TimeZone = .current,
        now: @escaping () -> Date = Date.init,
        server: @escaping () -> String = { ServerScopedCacheStore.storedServer() },
        onApplied: @escaping () -> Void = {}
    ) {
        self.apiProvider = apiProvider
        self.server = server
        self.planServer = server()
        self.dictation = dictation
        self.now = now
        self.onApplied = onApplied
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = timeZone
        formatter.dateFormat = "yyyy-MM-dd"
        self.dateFormatter = formatter
        self.entryDate = formatter.string(from: now())
        dictation.onPhrase = { [weak self] phrase in
            guard let self else { return }
            self.transcript = VoiceText.join(self.transcript, phrase)
        }
        // What can be parsed and written depends on the microphone, so its changes redraw this screen too.
        dictationChanges = dictation.objectWillChange.sink { [weak self] in self?.objectWillChange.send() }
    }

    static func live(onApplied: @escaping () -> Void = {}) -> DailySummaryViewModel {
        DailySummaryViewModel(
            apiProvider: { APIClient.live(timeout: draftTimeout) },
            dictation: .live(),
            onApplied: onApplied
        )
    }

    // MARK: - Day

    private var today: String { dateFormatter.string(from: now()) }

    var isToday: Bool { entryDate == today }

    /// Moving the day while a request is in flight or after an unanswered write would file the plan
    /// under a day nobody confirmed.
    var canChangeDay: Bool {
        draftState != .loading && applyState != .applying && !applyIsUnconfirmed && !applyState.isWritten
    }

    var canShowNextDay: Bool { canChangeDay && entryDate < today }

    func showPreviousDay() {
        if let moved = DayFormat.shift(entryDate, by: -1) { setEntryDate(moved) }
    }

    func showNextDay() {
        guard entryDate < today, let moved = DayFormat.shift(entryDate, by: 1) else { return }
        setEntryDate(moved)
    }

    func showToday() {
        setEntryDate(today)
    }

    /// A key belongs to one day: the plan filed under another day is another write.
    private func setEntryDate(_ date: String) {
        guard canChangeDay, date != entryDate, date <= today else { return }
        entryDate = date
        isLeftover = false
        applyKey = UUID().uuidString
        // A plan (or the failure of its draft) belongs to one day; under another it would write what
        // nobody confirmed there.
        dropPlan()
    }

    private func dropPlan() {
        draftState = .idle
        applyState = .idle
        metricEnabled = []
        checkEnabled = []
        journalEnabled = true
        journalReplace = false
    }

    // MARK: - A story of an earlier day

    /// Said over a story that came back and is not about today: otherwise it reads as today's.
    var leftoverLine: String? {
        guard isLeftover, !isToday, isUnfinished else { return nil }
        return "Незаконченный рассказ за \(DayFormat.title(of: entryDate).prefix { $0 != "," })"
    }

    fileprivate func comesBack() {
        if !isLeftover { isLeftover = true }
    }

    /// The words of `story` and their day; the plan is made again from them.
    fileprivate func take(_ story: DailySummaryViewModel) {
        transcript = story.transcript
        entryDate = story.entryDate
    }

    // MARK: - Another server in Settings

    static let serverChangedText = "В Настройках другой сервер. Текст на месте, разберите день заново."
    static let serverChangedAfterWriteText =
        "В Настройках другой сервер. Прошлая запись могла пройти: проверьте записи за день, прежде чем разбирать заново."

    /// A plan holds the numbers of categories of the server that made it. When Settings name another one it
    /// goes, with the key of its write; the words and their day are the person's and stay.
    func followServer() {
        let current = server()
        guard current != planServer else { return }
        planServer = current
        categories = []
        // A day already written stays written, there is nothing to send.
        guard !applyState.isWritten else { return }
        let hadPlan = plan != nil || draftState == .loading
        // The same server under a second address may already hold this day.
        let mayBeWritten = applyIsUnconfirmed || applyState == .applying
        cancelDraft()
        dropPlan()
        applyIsUnconfirmed = false
        applyKey = UUID().uuidString
        if mayBeWritten {
            draftState = .failure(Self.serverChangedAfterWriteText)
        } else if hadPlan {
            draftState = .failure(Self.serverChangedText)
        }
    }

    /// Whether an answer of `asked` may still be used here.
    private func isStill(at asked: String) -> Bool {
        followServer()
        return asked == planServer
    }

    // MARK: - Draft

    var canGenerate: Bool {
        if case .loading = draftState { return false }
        guard applyState != .applying, !applyIsUnconfirmed, !applyState.isWritten else { return false }
        return !transcript.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || dictation.isListening
    }

    func generate() async {
        followServer()
        guard canGenerate else { return }
        // Loading from the first tap: a second tap or an apply during the wait for the last phrase
        // must find the screen busy, and cancel must reach this wait too.
        let previous = draftState
        draftState = .loading
        let task = Task { [weak self] in
            guard let self else { return }
            await self.runDraft(previous: previous)
        }
        draftTask = task
        await task.value
        if draftTask == task { draftTask = nil }
    }

    /// Gives up on the draft in flight. The text stays, and so does the plan that was on screen.
    func cancelDraft() {
        draftTask?.cancel()
    }

    private func restore(_ previous: DraftState) {
        if case .done = previous { draftState = previous } else { draftState = .idle }
    }

    private func runDraft(previous: DraftState) async {
        let asked = planServer
        // A half-said sentence is not a day: finish listening, and let the last phrase land first.
        if dictation.isListening {
            dictation.stop()
        }
        await dictation.finished()
        guard isStill(at: asked) else { return }
        let text = transcript.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !Task.isCancelled, !text.isEmpty else { return restore(previous) }
        guard let api = apiProvider() else {
            draftState = .failure(Self.notConfiguredMessage)
            return
        }
        do {
            let plan = try await api.draftDailySummary(
                DailySummaryDraftRequestDTO(transcript: text, entryDate: entryDate)
            )
            try Task.checkCancellation()
            guard isStill(at: asked) else { return }
            applyState = .idle
            metricEnabled = plan.metrics.map(\.isTickedByDefault)
            checkEnabled = plan.checklist.map(\.isTickedByDefault)
            // A plan is one intent to write one day; a retry of it keeps the key, a new plan does not.
            applyKey = UUID().uuidString
            journalEnabled = true
            journalReplace = false
            draftState = .done(plan)
        } catch {
            guard isStill(at: asked) else { return }
            if Self.isCancellation(error) {
                restore(previous)
            } else {
                draftState = .failure(Self.draftMessage(for: error))
            }
        }
    }

    private static func isCancellation(_ error: Error) -> Bool {
        if error is CancellationError { return true }
        if let url = error as? URLError, url.code == .cancelled { return true }
        if case .transport(let code)? = error as? APIClientError {
            return code == URLError.cancelled.rawValue
        }
        return false
    }

    // MARK: - Preview

    var plan: DailySummaryDraftDTO? {
        if case .done(let plan) = draftState { return plan }
        return nil
    }

    /// Rows, journal mode and the day can change only while nothing is being written and no write
    /// is waiting for its answer.
    var canEditPlan: Bool {
        plan != nil && applyState != .applying && !applyIsUnconfirmed && !applyState.isWritten
    }

    func setMetric(_ index: Int, enabled: Bool) {
        guard canEditPlan, metricEnabled.indices.contains(index) else { return }
        metricEnabled[index] = enabled
    }

    func setCheck(_ index: Int, enabled: Bool) {
        guard canEditPlan, checkEnabled.indices.contains(index) else { return }
        checkEnabled[index] = enabled
    }

    func setJournalEnabled(_ enabled: Bool) {
        guard canEditPlan else { return }
        journalEnabled = enabled
    }

    func setJournalReplace(_ replace: Bool) {
        guard canEditPlan, canReplaceJournal else { return }
        journalReplace = replace
    }

    var canReplaceJournal: Bool {
        plan?.journal?.existingEntryId != nil
    }

    /// The journal text will overwrite what the day holds, not add to it.
    var isReplacingJournal: Bool {
        journalEnabled && journalReplace && canReplaceJournal
    }

    /// The journal operation as it would be sent, or nil when it is off. A replace the day cannot
    /// honour (nothing to replace) changes nothing.
    private var journalToSend: JournalOpDTO? {
        guard journalEnabled, var journal = plan?.journal else { return nil }
        if isReplacingJournal {
            journal.mode = .replace
        }
        return journal
    }

    /// Everything the confirm would write: numbers, ticks and the day's text.
    var enabledCount: Int {
        metricEnabled.filter { $0 }.count + checkEnabled.filter { $0 }.count
            + (journalToSend == nil ? 0 : 1)
    }

    var canApply: Bool {
        guard !dictation.isListening else { return false }
        switch (draftState, applyState) {
        case (.done, .idle), (.done, .failure):
            return enabledCount > 0
        default:
            return false
        }
    }

    /// "Category · Field" for the ids of an operation, ids themselves when the catalogue does not
    /// know them (deleted since the draft, or the catalogue request failed).
    func names(categoryId: Int, fieldId: Int) -> String {
        let category = categories.first { $0.id == categoryId }
        let field = category?.fields.first { $0.id == fieldId }
        return "\(category?.name ?? "категория #\(categoryId)") · \(field?.name ?? "поле #\(fieldId)")"
    }

    /// The catalogue only names things; a failure leaves ids on screen and does not stop the day.
    func loadCategories() async {
        followServer()
        let asked = planServer
        guard let loaded = try? await apiProvider()?.fetchCategories(), asked == planServer else { return }
        categories = loaded
    }

    // MARK: - Apply

    func apply() async {
        followServer()
        guard canApply, let plan else { return }
        guard let api = apiProvider() else {
            applyState = .failure(Self.notConfiguredMessage)
            return
        }
        let request = DailySummaryApplyRequestDTO(
            entryDate: entryDate,
            metrics: zip(plan.metrics, metricEnabled).filter { $0.1 }.map(\.0),
            checklist: zip(plan.checklist, checkEnabled).filter { $0.1 }.map(\.0),
            journal: journalToSend
        )
        applyState = .applying
        mayHaveChangedTheDay = true
        let key = applyKey
        do {
            _ = try await api.applyDailySummary(request, idempotencyKey: key)
            // Another key: this write was of a server the person has left, and says nothing about the story now.
            guard key == applyKey else { return }
            applyIsUnconfirmed = false
            applyState = .applied
            onApplied()
        } catch {
            guard key == applyKey else { return }
            // The key was already applied: the day holds the plan, and a retry would meet the same 409.
            if case .unexpectedStatus(409)? = error as? APIClientError {
                applyIsUnconfirmed = false
                applyState = .alreadyApplied
                return
            }
            applyIsUnconfirmed = Self.unconfirmedAfter(error, was: applyIsUnconfirmed)
            applyState = .failure(Self.applyMessage(for: error, unconfirmed: applyIsUnconfirmed))
        }
    }

    /// Closing drops the key, and the next retelling would write the day a second time.
    var closeNeedsConfirmation: Bool {
        applyIsUnconfirmed || applyState == .applying
    }

    /// Something would be lost with this model: words nobody has written down yet, or the key of a write
    /// nobody has answered.
    var isUnfinished: Bool {
        if closeNeedsConfirmation { return true }
        guard !applyState.isWritten else { return false }
        return dictation.isLive || !transcript.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    /// Back to an empty screen for the next day's retelling.
    func reset() {
        dictation.commitNow()
        dictation.clearProblem()
        cancelDraft()
        transcript = ""
        draftState = .idle
        applyState = .idle
        applyIsUnconfirmed = false
        metricEnabled = []
        checkEnabled = []
        journalEnabled = true
        journalReplace = false
        entryDate = today
        isLeftover = false
        applyKey = UUID().uuidString
    }

    // MARK: - Messages

    /// Only a 400/422 proves the server wrote nothing. A 401 or a bad address never reached the
    /// write, so they say nothing about an earlier attempt that got no answer: the flag stays as it
    /// was. Any other failure (no answer, a broken answer, a server error) may hide a write that
    /// went through. A 409 is not here: it proves the write landed (see `apply()`).
    private static func unconfirmedAfter(_ error: Error, was unconfirmed: Bool) -> Bool {
        switch error as? APIClientError {
        case .unexpectedStatus(400), .unexpectedStatus(422):
            return false
        case .unauthorized, .invalidBaseURL:
            return unconfirmed
        default:
            return true
        }
    }

    private static func draftMessage(for error: Error) -> String {
        switch error as? APIClientError {
        case .unexpectedStatus(503):
            return "Разбор дня выключен на сервере: у него нет доступа к модели."
        case .unexpectedStatus(502):
            return "Не удалось разобрать день: модель ответила с ошибкой. Текст сохранён, попробуйте ещё раз."
        case .timeout, .transport:
            return "Нет связи с сервером. Текст сохранён, попробуйте ещё раз."
        case .unauthorized, .invalidBaseURL:
            return "Не удалось разобрать день. \(accessProblem(error)) Текст сохранён."
        case .some(let known):
            return "Не удалось разобрать день. \(ChatViewModel.message(for: known))"
        case nil:
            return "Не удалось разобрать день"
        }
    }

    private static func accessProblem(_ error: Error) -> String {
        if case .invalidBaseURL? = error as? APIClientError {
            return "Адрес сервера неверный: проверьте его в Настройках."
        }
        return "Сервер не принял ключ API: проверьте его в Настройках."
    }

    private static func applyMessage(for error: Error, unconfirmed: Bool) -> String {
        switch error as? APIClientError {
        case .unexpectedStatus(400), .unexpectedStatus(422):
            return "Сервер не принял план: категория или поле изменились. Ничего не записано. Разберите день заново."
        case .some(.unauthorized), .some(.invalidBaseURL):
            let reason = accessProblem(error)
            return unconfirmed
                ? "\(reason) Предыдущая попытка могла пройти. Чтобы поправить ключ, придётся закрыть экран; перед новым рассказом проверьте записи за день."
                : "\(reason) Ничего не записано."
        case nil, .some:
            return "Нет ответа от сервера: запись могла пройти. Нажмите «Повторить запись», дубля не будет. Пока ответа нет, план менять нельзя."
        }
    }
}

/// Stories told and not written yet: one list per process, because the Face ID lock takes the tab bar away
/// with every screen in it. Memory only: what the person says about the day is not written to the phone's disk.
@MainActor
final class UnfinishedDays {
    static let shared = UnfinishedDays()

    /// The one shown last is at the end. Models with nothing to lose may stand here while they are on screen.
    fileprivate var models: [DailySummaryViewModel] = []
}

/// Gives a screen its model: the unfinished story if there is one, otherwise a new one. A story outlives
/// the screen when the system takes it away without asking (a second tap on the selected tab, the Face ID
/// lock) and when the person closes it. Only the model a screen really shows is kept — the screen adopts it
/// when it appears; leaving an unanswered write behind on purpose calls `release(_:)`.
@MainActor
final class DailySummaryRetainer {
    private let unfinished: UnfinishedDays
    private let make: @MainActor () -> DailySummaryViewModel

    init(
        unfinished: UnfinishedDays? = nil, make: @escaping @MainActor () -> DailySummaryViewModel = { .live() }
    ) {
        self.unfinished = unfinished ?? .shared
        self.make = make
    }

    /// Nothing is stored here, so a model that is asked for and never shown is not mistaken for the shown one.
    func model() -> DailySummaryViewModel {
        unfinished.models.forEach { $0.followServer() }
        guard let kept = unfinished.models.last(where: \.isUnfinished) else { return make() }
        kept.comesBack()
        return kept
    }

    /// The screen shows `model`: it is the one to keep if the screen is taken away.
    func adopt(_ model: DailySummaryViewModel) {
        unfinished.models.removeAll { $0 === model || !$0.isUnfinished }
        unfinished.models.append(model)
    }

    /// The screen went away. A model with nothing to lose goes with it.
    func screenLeft(_ model: DailySummaryViewModel) {
        if !model.isUnfinished { release(model) }
    }

    /// The person tells about today instead: the earlier story keeps its words and its day, and comes back
    /// once today's is written. A write nobody has answered stays on screen.
    func setAside(_ model: DailySummaryViewModel) {
        guard model.canChangeDay else { return }
        model.dictation.commitNow()
        if model.isUnfinished {
            let earlier = make()
            earlier.take(model)
            unfinished.models.removeAll { $0 === model }
            unfinished.models += [earlier, model]
        }
        model.reset()
    }

    func release(_ model: DailySummaryViewModel) {
        unfinished.models.removeAll { $0 === model }
    }
}
