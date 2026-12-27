// [review:need-review] PHASE-03/334
// summary: PHASE-03/334 — refused credentials of the model are said as «AI отключён», not as «try again»
// [review:need-review] PHASE-01/212, PHASE-03/230, PHASE-03/329
// summary: chat screen state — the open conversation and its stored messages, one streamed turn folded from SSE events (answer text kept apart from progress, text before a retrieval dropped, a late event of an older turn or conversation ignored), refusals with their machine codes, history with guarded deletion and a notice tied to its conversation, and proposed plans with a per-row selection
// summary: PHASE-03/329 — the person can stop an answer (what came stays, the server's open row is closed so the next message is not refused) and ask the failed question again; a question that left once is looked up on the server before it leaves again, so an answered one is shown and not asked twice; an answer cut before `done` is a failure that keeps its text; a conversation the server holds open is read until it closes, while the chat is on screen; a message that did not leave comes back to the field; one model per process, so neither another tab nor the Face ID lock takes the draft or the answer; everything here belongs to one server: when Settings name another one it is forgotten, and nothing of it is sent there; ready questions of an empty chat; dictation into the draft; what VoiceOver says when an answer ends; every message in Russian
import Combine
import Foundation

/// What is left ticked on a plan card. A row can only be unticked, never added: the
/// server narrows the apply to the plan it stored.
struct ChatPlanDraft: Equatable {
    enum Item: Hashable {
        case metric(Int)
        case check(Int)
        case journal
        case dayPlan
    }

    private(set) var ticked: Set<Item>

    /// Rows the model was unsure about arrive unticked.
    init(plan: ChatPlanBodyDTO) {
        var ticked: Set<Item> = []
        for (index, metric) in plan.metrics.enumerated() where metric.isTickedByDefault {
            ticked.insert(.metric(index))
        }
        for (index, check) in plan.checklist.enumerated() where check.isTickedByDefault {
            ticked.insert(.check(index))
        }
        if plan.journal != nil { ticked.insert(.journal) }
        if plan.dayPlan != nil { ticked.insert(.dayPlan) }
        self.ticked = ticked
    }

    var isEmpty: Bool { ticked.isEmpty }

    func isTicked(_ item: Item) -> Bool { ticked.contains(item) }

    mutating func toggle(_ item: Item) {
        if ticked.contains(item) { ticked.remove(item) } else { ticked.insert(item) }
    }

    /// The apply body: the ticked subset of the stored operations, unchanged.
    func selection(of plan: ChatPlanBodyDTO) -> ChatPlanSelectionDTO {
        ChatPlanSelectionDTO(
            metrics: plan.metrics.enumerated().filter { ticked.contains(.metric($0.offset)) }.map(\.element),
            checklist: plan.checklist.enumerated().filter { ticked.contains(.check($0.offset)) }.map(\.element),
            journal: ticked.contains(.journal) ? plan.journal : nil,
            dayPlan: ticked.contains(.dayPlan)
        )
    }
}

@MainActor
final class ChatViewModel: ObservableObject {
    enum Screen: Equatable {
        case loading
        case failed(String)
        /// No conversation on purpose: the open one was deleted, and a silently opened
        /// or created replacement would look like a swap.
        case empty
        case ready(conversationID: Int)
    }

    /// What the model is busy with between the question and the first word.
    enum Activity: Equatable {
        case waiting
        case thinking
        case writing
        case acting(tool: String?)
    }

    /// The turn in flight, or one that has just ended and is not read back from the server yet. `text` is
    /// the answer only; the model's progress lives in `activity`, so a thought can never end up in the answer.
    struct Turn: Equatable, Identifiable {
        enum End: Equatable {
            case failed(String)
            /// The person pressed Stop.
            case stopped
            /// The stream ended well and the stored copy is not read yet; if that read fails, the bubble
            /// stays as the only place the answer is on screen.
            case unread
        }

        let id: Int
        let question: String
        var text = ""
        var activity: Activity = .waiting
        var retrievalCount = 0
        var end: End?
        /// The server answered with at least one event, so the question has arrived there.
        var isDelivered = false
        /// The server said the answer is over. A stream that ends without it was cut.
        var isWhole = false
        /// The newest row the server had when the question left, its stored copy comes after it; nil while
        /// there is no stored copy to look for: the question has not left, or the server refused it.
        var sentAfterSeq: Int?

        var failure: String? {
            if case .failed(let text)? = end { return text }
            return nil
        }

        var isRunning: Bool { end == nil }

        /// The answer is whole, or still may become whole.
        var isAnswered: Bool { end == nil || end == .unread }
    }

    /// A problem with deleting one conversation. The reason decides when it goes away.
    struct HistoryNotice: Equatable {
        enum Reason: Equatable {
            /// The answer in that conversation is still running; gone when the turn ends.
            case answerRunning
            case other
        }

        let conversationID: Int
        let reason: Reason
        let text: String
    }

    /// What VoiceOver says when an answer ends: nothing on screen takes the focus then.
    struct Announcement: Equatable {
        let id: Int
        let text: String
    }

    enum HistoryState: Equatable {
        case idle
        case loading
        case loaded
        case failure(String)
    }

    @Published private(set) var screen: Screen = .loading
    @Published private(set) var messages: [ChatMessageDTO] = [] {
        didSet { dropFinishedRunningNotice() }
    }
    @Published private(set) var turn: Turn? {
        didSet { dropFinishedRunningNotice() }
    }
    /// Ended turns above `turn` whose stored copies are not read back yet.
    @Published private(set) var earlierTurns: [Turn] = []
    @Published var draft = ""
    /// A short problem the screen shows above the field (also without a field): a failed
    /// reset, a failed new conversation, a plan that did not load.
    @Published private(set) var notice: String?
    @Published private(set) var announcement: Announcement?

    @Published private(set) var conversations: [ChatConversationDTO] = []
    @Published private(set) var historyState: HistoryState = .idle
    @Published private(set) var historyNotice: HistoryNotice?

    @Published private(set) var plans: [Int: ChatPlanDTO] = [:]
    @Published private(set) var planDrafts: [Int: ChatPlanDraft] = [:]
    @Published private(set) var planNotices: [Int: String] = [:]
    @Published private(set) var planBusy: Set<Int> = []
    @Published private(set) var appliedOperations: [Int: Int] = [:]

    static let notConfiguredMessage = "Укажите адрес сервера в Настройках"
    static let historyLimit = 50
    /// What an empty chat offers to ask.
    static let starters = [
        "Как прошла неделя?", "Что я пропустил сегодня?", "Как я спал?", "Что потренировать сегодня?",
    ]
    static let turnFailedFallback = "Ответ не получился."
    static let turnInFlightText = "В этом разговоре ещё идёт ответ. Дождитесь его или сбросьте разговор."
    static let deleteRunningText = "Ответ ещё идёт. Дождитесь его или сбросьте разговор, потом удалите."
    static let deleteConflictText = "В разговоре ещё идёт ответ, удалить его сейчас нельзя."
    static let planConflictText = "План уже применён или устарел."
    static let planLoadFailedText = "План не загрузился: "
    static let planRefreshFailedText = "Не удалось обновить карточку плана: "
    static let planRejectedText = "План не проходит правила дня. Попросите чат предложить заново."
    static let turnErrorText: [String: String] = [
        "backend_failed": "Модель не смогла ответить.",
        "first_delta_timeout": "Модель не начала отвечать, и сервер её остановил.",
        "turn_timeout": "Ответ не уложился в отведённое время и был остановлен.",
        "llm_access_refused": "AI на сервере отключён: нужен новый токен Claude. Повтор не поможет.",
        "chat_slots_busy": "Сейчас идут другие разговоры. Попробуйте через минуту.",
    ]
    static let interruptedText = "Ответ не закончен: показано то, что успело прийти."
    static let interruptedEmptyText = "Ответ остановлен до первого слова."
    static let cutText = "Связь прервалась, ответ пришёл не целиком."
    static let uncheckedText = "Вопрос не отправлен: возможно, сервер на него уже ответил."
    static let notSentText = "Вопрос не отправлен."
    static let answerReadyText = "Ответ готов."
    /// How long the server is given to notice a closed connection before its open row is closed by hand.
    nonisolated static let settleDelays: [Duration] = [.milliseconds(300), .milliseconds(700), .milliseconds(1500)]
    /// How often a conversation the server holds open is read again, and how many times: together the three
    /// minutes after which the server cuts any answer. A row open longer is dead, only the reset helps.
    nonisolated static let stuckDelay: Duration = .seconds(3)
    private static let stuckReads = 60

    let dictation: Dictation

    private let apiProvider: () -> ChatAPI?
    private let server: () -> String
    /// The server everything here came from: its numbers of conversations and plans mean nothing on another.
    private var shownServer: String
    /// Whether the chat is before the person's eyes. Only then a conversation the server holds open is read
    /// over and over: behind another tab or in the background it would only cost the battery.
    var isWatched = true {
        didSet {
            if !isWatched {
                stuckTask?.cancel()
                stuckTask = nil
            } else if isStuck {
                followOpenRow()
            }
        }
    }
    private var openID: Int?
    /// What "Retry" opens after a failed load: the conversation asked for, not the latest.
    private var retryID: Int?
    /// Bumped on every switch of conversation; a late answer for an older one is dropped.
    private var generation = 0
    private var turnTask: Task<Void, Never>?
    /// Reads the ended turns back from the server; the next question waits for it.
    private var settleTask: Task<Void, Never>?
    private let settleDelays: [Duration]
    /// Reads a conversation the server holds open until it closes.
    private var stuckTask: Task<Void, Never>?
    private let stuckDelay: Duration
    /// Questions that left and whose end nobody has read, by conversation, each with the newest row the
    /// server had then: the server may have answered them while the phone was offline.
    private var unsure: [Int: [String: Int]] = [:]
    /// Bumped whenever a turn starts or is cut off; a task of an older turn writes nothing.
    private var turnToken = 0
    /// The newest row of the last read.
    private var lastStoredSeq = 0
    /// Text that came to the phone for an answer the server stored empty, by message id.
    private var heardText: [Int: String] = [:]
    private var dictationChanges: AnyCancellable?
    private var drafts: [Int: String] = [:]
    private var applyKeys: [Int: String] = [:]

    /// Primary init: the provider is re-evaluated on every call, so Settings changes
    /// (server address / API key) apply without an app restart.
    init(
        apiProvider: @escaping () -> ChatAPI?, dictation: Dictation? = nil,
        settleDelays: [Duration] = ChatViewModel.settleDelays, stuckDelay: Duration = ChatViewModel.stuckDelay,
        server: @escaping () -> String = { ServerScopedCacheStore.storedServer() }
    ) {
        self.apiProvider = apiProvider
        self.server = server
        self.shownServer = server()
        self.dictation = dictation ?? .live()
        self.settleDelays = settleDelays
        self.stuckDelay = stuckDelay
        self.dictation.onPhrase = { [weak self] phrase in
            guard let self else { return }
            self.draft = VoiceText.join(self.draft, phrase)
        }
        // A dictated phrase can be sent before it lands in the draft, so the send button follows it.
        dictationChanges = self.dictation.objectWillChange.sink { [weak self] in self?.objectWillChange.send() }
    }

    /// One per process: the Face ID lock takes the tab bar away with every model it owns, and the words
    /// typed or dictated before it must be there after it. Memory only, nothing of it is on the disk.
    private static let shared = ChatViewModel(apiProvider: { APIClient.live() })

    static func live() -> ChatViewModel { shared }

    /// A model that goes closes its connection, and the server keeps what it had as `interrupted`.
    deinit {
        turnTask?.cancel()
        settleTask?.cancel()
        stuckTask?.cancel()
    }

    // MARK: - Derived state

    var isTurnRunning: Bool { turn?.isRunning ?? false }

    /// The server holds a stored answer open: it is still being written there, or its worker died with it.
    var isStuck: Bool { messages.contains(where: \.isStreaming) }

    var isBusy: Bool { isTurnRunning || isStuck }

    var isReady: Bool {
        if case .ready = screen { return true }
        return false
    }

    var canSend: Bool {
        isReady && !isBusy && !Self.trimmed(VoiceText.join(draft, dictation.interim)).isEmpty
    }

    var feed: [ChatFeed.Row] {
        ChatFeed.rows(messages: messages, turns: earlierTurns + (turn.map { [$0] } ?? []))
    }

    var isConversationEmpty: Bool { messages.isEmpty && earlierTurns.isEmpty && turn == nil }

    /// The last question when its answer failed or was cut off: "Повторить" sends it again.
    var repeatableQuestion: String? {
        guard isReady, !isBusy else { return nil }
        if let turn { return turn.isAnswered ? nil : turn.question }
        let failed = [ChatMessageDTO.failedStatus, ChatMessageDTO.interruptedStatus]
        guard let last = messages.last, last.role == ChatMessageDTO.assistantRole, failed.contains(last.status) else {
            return nil
        }
        return messages.last { $0.role == ChatMessageDTO.userRole }?.content
    }

    private static func trimmed(_ text: String) -> String {
        text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var openConversationID: Int? { openID }

    // MARK: - The server in Settings

    private var isOfAnotherServer: Bool { shownServer != server() }

    /// The client for what is on screen: none when Settings name no server, or already another one.
    private func ownAPI() -> ChatAPI? { isOfAnotherServer ? nil : apiProvider() }

    /// Leaves the first server and opens the latest conversation of the one in Settings; false when they are
    /// the same. Whatever the person was doing here was about the first server, so it is not done.
    private func movedToAnotherServer() async -> Bool {
        guard isOfAnotherServer else { return false }
        await open(conversationID: nil)
        return true
    }

    private func forgetServer() {
        // The phrase still forming goes with the draft it lands in.
        dictation.commitNow()
        cancelTurn()
        shownServer = server()
        openID = nil
        retryID = nil
        messages = []
        lastStoredSeq = 0
        draft = ""
        drafts = [:]
        unsure = [:]
        notice = nil
        announcement = nil
        conversations = []
        historyState = .idle
        historyNotice = nil
        plans = [:]
        planDrafts = [:]
        planNotices = [:]
        planBusy = []
        appliedOperations = [:]
        applyKeys = [:]
    }

    // MARK: - Opening

    /// Screen appeared: load on first show, otherwise re-read what the server stores. A running answer
    /// is left alone, it kept arriving while another tab was open.
    func refresh() async {
        if await movedToAnotherServer() { return }
        switch screen {
        case .ready(let id):
            guard !isTurnRunning else { return }
            await reloadMessages(id: id)
        case .empty:
            return
        case .loading, .failed:
            await retry()
        }
    }

    /// Loads again what the last attempt was after, not whatever is the latest now.
    func retry() async {
        await open(conversationID: retryID)
    }

    /// Opens one conversation; `nil` means the latest one, or a new one when there is none.
    func open(conversationID asked: Int?) async {
        var conversationID = asked
        if isOfAnotherServer {
            forgetServer()
            // A number of the first server names nothing on this one: its latest conversation is opened.
            conversationID = nil
        }
        // Already on screen: switching to it would cut the running answer short.
        if let conversationID, conversationID == openID, isReady { return }
        // A phrase still forming belongs to the conversation it was said in.
        dictation.commitNow()
        stashDraft()
        cancelTurn()
        generation += 1
        let mine = generation
        openID = nil
        retryID = conversationID
        messages = []
        notice = nil
        screen = .loading
        guard let api = apiProvider() else {
            screen = .failed(Self.notConfiguredMessage)
            return
        }
        do {
            let id: Int
            if let conversationID {
                id = conversationID
            } else if let latest = try await api.fetchConversations(limit: 1).first {
                id = latest.id
            } else {
                id = try await api.createConversation().id
            }
            guard mine == generation else { return }
            retryID = id
            let detail = try await api.fetchConversation(id: id)
            guard mine == generation else { return }
            draft = drafts[id] ?? ""
            openID = id
            show(detail.messages)
            screen = .ready(conversationID: id)
            await loadPlans(api: api, for: detail.messages)
        } catch {
            // Leaving the screen cancels the load; coming back loads again.
            guard mine == generation, !Task.isCancelled else { return }
            screen = .failed(Self.message(for: error))
        }
    }

    func startNewConversation() async {
        if await movedToAnotherServer() { return }
        notice = nil
        guard let api = apiProvider() else {
            notice = Self.notConfiguredMessage
            return
        }
        let asked = shownServer
        do {
            let created = try await api.createConversation()
            guard asked == shownServer else { return }
            await open(conversationID: created.id)
        } catch {
            guard asked == shownServer else { return }
            notice = Self.message(for: error)
        }
    }

    private func stashDraft() {
        if let openID { drafts[openID] = draft.isEmpty ? nil : draft }
    }

    private func reloadMessages(id: Int, isQuiet: Bool = false, takesOpenTurns: Bool = false) async {
        guard let api = ownAPI() else { return }
        let mine = generation
        do {
            try await readMessages(id: id, from: api, takesOpenTurns: takesOpenTurns)
        } catch {
            guard mine == generation, !Task.isCancelled, !isQuiet else { return }
            notice = Self.message(for: error)
        }
    }

    private func readMessages(id: Int, from api: ChatAPI, takesOpenTurns: Bool) async throws {
        let mine = generation
        let detail = try await api.fetchConversation(id: id)
        // Not the number: another server may have a conversation of its own under it.
        guard mine == generation else { return }
        show(detail.messages, takesOpenTurns: takesOpenTurns)
        await loadPlans(api: api, for: detail.messages)
    }

    /// Puts the stored rows on screen and lets go of the ended turns they now hold. A turn the server has
    /// not closed yet stays as the phone saw it, and its half-made rows wait for the next read — unless
    /// `takesOpenTurns`: then the open row is the news, it is why the server refuses the next question.
    private func show(_ stored: [ChatMessageDTO], takesOpenTurns: Bool = false) {
        resolveUnsure(by: stored, takesOpenTurns: takesOpenTurns)
        var rows = stored[...]
        var kept: [Turn] = []
        var searchFrom = 0
        for ended in earlierTurns + (turn.map { [$0] } ?? []) where !ended.isRunning {
            if ended.end == .unread {
                kept = []
                continue
            }
            guard let question = Self.storedQuestion(of: ended, in: stored, from: searchFrom) else {
                kept.append(ended)
                continue
            }
            searchFrom = question + 1
            let answer = stored.indices.contains(question + 1) ? stored[question + 1] : nil
            if answer?.isStreaming ?? true, !takesOpenTurns {
                rows = rows.prefix(question)
                kept.append(ended)
                continue
            }
            // Rows are in order: a turn before a stored one will not appear any more.
            kept = []
            if let answer, answer.content.isEmpty, !ended.text.isEmpty { heardText[answer.id] = ended.text }
        }
        if let current = turn {
            if !current.isRunning {
                turn = kept.last { $0.id == current.id }
            } else if let question = Self.storedQuestion(of: current, in: stored, from: searchFrom) {
                // The bubble on screen is this very answer: its half-made row is not a stuck one.
                rows = rows.prefix(question)
            }
        }
        earlierTurns = kept.filter { $0.id != turn?.id }
        lastStoredSeq = stored.last?.seq ?? 0
        messages = rows.map { row in
            guard row.content.isEmpty, let heard = heardText[row.id] else { return row }
            return row.withContent(heard)
        }
        if isStuck {
            followOpenRow()
        } else if turn?.failure == Self.turnInFlightText {
            // The answer that was in the way is closed: there is nothing left to wait for or to reset.
            turn?.end = .failed(Self.notSentText)
        }
    }

    /// The stored rows tell what became of the questions nobody has read the end of. An answered one leaves
    /// the field, and its repeat that has not left — waiting, or refused by a dead network — is dropped: the
    /// answer is what it was after.
    private func resolveUnsure(by stored: [ChatMessageDTO], takesOpenTurns: Bool) {
        guard let id = openID else { return }
        let arriving = turn.flatMap { $0.isRunning && $0.sentAfterSeq != nil ? $0.question : nil }
        for (question, sentAfterSeq) in unsure[id] ?? [:] where question != arriving {
            let answers = Self.answers(to: question, after: sentAfterSeq, in: stored)
            guard !answers.isEmpty else { continue }
            let whole = answers.last { $0.status == ChatMessageDTO.completeStatus }
            let isOpen = whole == nil && answers.contains(where: \.isStreaming)
            if isOpen, !takesOpenTurns { continue }
            if !isOpen { unsure[id]?[question] = nil }
            guard isOpen || whole != nil else { continue }
            if let turn, turn.sentAfterSeq == nil, turn.question == question {
                turnToken += 1
                self.turn = nil
            }
            guard let whole else { continue }
            if Self.trimmed(draft) == question { draft = "" }
            announceAnswer(whole.content)
        }
    }

    private static func answers(to question: String, after seq: Int, in stored: [ChatMessageDTO]) -> [ChatMessageDTO] {
        zip(stored, stored.dropFirst()).compactMap { asked, answer in
            asked.role == ChatMessageDTO.userRole && asked.seq > seq && asked.content == question ? answer : nil
        }
    }

    /// The field is shut while the server holds a row open, so the moment it closes must not wait for a tap.
    private func followOpenRow() {
        guard isWatched, stuckTask == nil, let id = openID else { return }
        stuckTask = Task { [weak self, stuckDelay] in
            for _ in 0..<Self.stuckReads {
                guard (try? await Task.sleep(for: stuckDelay)) != nil else { return }
                guard let self, self.openID == id, self.isStuck else { break }
                await self.reloadMessages(id: id, isQuiet: true, takesOpenTurns: true)
            }
            guard !Task.isCancelled else { return }
            self?.stuckTask = nil
        }
    }

    private static func storedQuestion(of turn: Turn, in stored: [ChatMessageDTO], from start: Int) -> Int? {
        guard let sentAfterSeq = turn.sentAfterSeq else { return nil }
        return stored.indices.dropFirst(start).first {
            stored[$0].role == ChatMessageDTO.userRole && stored[$0].seq > sentAfterSeq
                && stored[$0].content == turn.question
        }
    }

    // MARK: - Turn

    /// Sends the draft, with the phrase still being dictated. The turn runs in a task of its own;
    /// `awaitTurn()` joins it.
    func send() {
        guard case .ready(let id) = screen, canSend else { return }
        dictation.commitNow()
        dictation.clearProblem()
        let question = Self.trimmed(draft)
        // The draft goes now, not when the turn ends: putting an answered question back would offer to
        // send it twice. Only a question that never left comes back.
        draft = ""
        drafts[id] = nil
        startTurn(question)
    }

    /// Sends one of the ready questions of an empty chat; what the person was typing stays.
    func ask(_ question: String) {
        startTurn(question)
    }

    /// Asks the last question again after its answer failed or was cut off.
    func repeatQuestion() {
        guard let question = repeatableQuestion else { return }
        if Self.trimmed(draft) == question { draft = "" }
        startTurn(question)
    }

    /// A question that has left once is looked up on the server before it leaves again.
    private func startTurn(_ question: String) {
        guard !isOfAnotherServer else {
            Task { [weak self] in await self?.refresh() }
            return
        }
        guard case .ready(let id) = screen, !isBusy else { return }
        notice = nil
        if let last = turn, staysAbove(last, next: question) { earlierTurns.append(last) }
        turnTask?.cancel()
        turnToken += 1
        let token = turnToken
        turn = Turn(id: token, question: question)
        let settling = settleTask
        turnTask = Task { [weak self] in
            // The server refuses a question while it still holds the answer before it open.
            await settling?.value
            guard
                await self?.mayLeave(question, id: id, token: token) == true,
                let events = self?.openTurn(id: id, token: token, question: question)
            else { return }
            do {
                for try await event in events {
                    // Held only for one event at a time, so the model can go while an answer is running.
                    guard let self, self.isCurrent(id: id, token: token) else { return }
                    self.fold(event)
                }
                await self?.closeTurn(id: id, token: token)
            } catch {
                await self?.failTurn(id: id, token: token, error: error)
            }
        }
    }

    /// An ended turn stays above the next question while it says something of its own: not when its text
    /// went back to the field, and not when the next question only repeats an attempt that brought nothing.
    private func staysAbove(_ ended: Turn, next question: String) -> Bool {
        guard ended.isDelivered || ended.end == .stopped else { return false }
        return !ended.text.isEmpty || ended.question != question
    }

    func awaitTurn() async {
        await turnTask?.value
    }

    /// The person stopped the answer: what came stays on screen, the connection is closed.
    func stopTurn() {
        guard isTurnRunning, case .ready(let id) = screen else { return }
        turnTask?.cancel()
        turnTask = nil
        turnToken += 1
        turn?.end = .stopped
        settle(id: id, closesOpenTurn: true)
    }

    /// Closes the connection and forgets the turns of this conversation: another one is taking the screen.
    func cancelTurn() {
        turnTask?.cancel()
        turnTask = nil
        settleTask?.cancel()
        settleTask = nil
        stuckTask?.cancel()
        stuckTask = nil
        turnToken += 1
        turn = nil
        earlierTurns = []
        heardText = [:]
    }

    /// The turn of this conversation is still the one on screen.
    private func isCurrent(id: Int, token: Int) -> Bool {
        openID == id && turnToken == token
    }

    /// `false` when the question must stay on the phone: the server has answered it or is writing the answer
    /// (`show` puts that on screen and drops the turn), or the server cannot be asked about it.
    private func mayLeave(_ question: String, id: Int, token: Int) async -> Bool {
        guard isCurrent(id: id, token: token) else { return false }
        guard unsure[id]?[question] != nil else { return true }
        guard let api = ownAPI() else {
            endTurn(failure: noServerText, isStored: false)
            return false
        }
        do {
            try await readMessages(id: id, from: api, takesOpenTurns: true)
        } catch {
            guard isCurrent(id: id, token: token) else { return false }
            endTurn(failure: "\(Self.message(for: error)). \(Self.uncheckedText)", isStored: false)
            return false
        }
        return isCurrent(id: id, token: token)
    }

    private var noServerText: String { isOfAnotherServer ? Self.notSentText : Self.notConfiguredMessage }

    private func openTurn(
        id: Int, token: Int, question: String
    ) -> AsyncThrowingStream<ChatStreamEvent, Error>? {
        guard isCurrent(id: id, token: token) else { return nil }
        guard let api = ownAPI() else {
            endTurn(failure: noServerText, isStored: false)
            return nil
        }
        turn?.sentAfterSeq = lastStoredSeq
        unsure[id, default: [:]][question] = lastStoredSeq
        return api.streamMessage(conversationID: id, content: question)
    }

    private func closeTurn(id: Int, token: Int) async {
        guard isCurrent(id: id, token: token), !Task.isCancelled else { return }
        guard let ended = turn else { return }
        if let failure = ended.failure {
            announce(failure)
            settle(id: id, closesOpenTurn: false)
            return
        }
        guard ended.isWhole else {
            endTurn(failure: Self.cutText, isStored: true)
            settle(id: id, closesOpenTurn: false)
            return
        }
        unsure[id]?[ended.question] = nil
        announceAnswer(ended.text)
        // The stored rows are the conversation: re-read them instead of gluing in memory. Until then the
        // answer stays on screen, and if the read fails it is the only place it is.
        turn?.end = .unread
        await reloadMessages(id: id)
    }

    private func failTurn(id: Int, token: Int, error: Error) async {
        guard isCurrent(id: id, token: token), let ended = turn else { return }
        // The server had said its last word before the connection broke.
        if ended.isWhole || ended.failure != nil { return await closeTurn(id: id, token: token) }
        guard let refusal = error as? ChatTurnRefusal else {
            endTurn(failure: Self.message(for: error), isStored: true)
            settle(id: id, closesOpenTurn: false)
            return
        }
        endTurn(failure: Self.text(for: refusal), isStored: refusal.isStored)
        if refusal.isStored { settle(id: id, closesOpenTurn: false) } else { unsure[id]?[ended.question] = nil }
        // A 409 means a stored row nobody closes: it shows in the feed after a re-read.
        if refusal.status == 409 { await reloadMessages(id: id, takesOpenTurns: true) }
    }

    /// `isStored`: the server may hold a copy of this turn.
    private func endTurn(failure: String, isStored: Bool) {
        guard var ended = turn else { return }
        ended.end = .failed(failure)
        if !isStored { ended.sentAfterSeq = nil }
        turn = ended
        // Nothing came back, so nobody read it: the words return to the field unless it is in use.
        if !ended.isDelivered, Self.trimmed(draft).isEmpty, !dictation.isLive { draft = ended.question }
        announce(failure)
    }

    private func announceAnswer(_ answer: String) {
        announce([Self.answerReadyText, ChatMarkdown.plainText(of: answer)].joined(separator: " "))
    }

    private func announce(_ text: String) {
        announcement = Announcement(id: (announcement?.id ?? 0) + 1, text: text)
    }

    /// Reads an ended turn back once the server has closed its row. The server notices a closed connection
    /// a moment later, and before the first word it does not notice at all: after Stop the row is then
    /// closed by hand, or the next question would be refused.
    private func settle(id: Int, closesOpenTurn: Bool) {
        settleTask?.cancel()
        settleTask = Task { [weak self, settleDelays] in
            for delay in settleDelays {
                guard (try? await Task.sleep(for: delay)) != nil else { return }
                guard let self, self.openID == id else { return }
                await self.reloadMessages(id: id, isQuiet: true)
                if !self.hasUnreadTurns { return }
            }
            guard closesOpenTurn, !Task.isCancelled, let self, let api = self.ownAPI() else { return }
            // A failure needs no word here: the server says 409 to the next question, and the reset button appears.
            guard (try? await api.resetConversation(id: id)) != nil, !Task.isCancelled else { return }
            await self.reloadMessages(id: id, isQuiet: true)
        }
    }

    private var hasUnreadTurns: Bool {
        !earlierTurns.isEmpty || turn.map { !$0.isRunning } ?? false
    }

    private func fold(_ event: ChatStreamEvent) {
        guard var current = turn else { return }
        current.isDelivered = true
        switch event {
        case .delta(let text):
            current.text += text
        case .retrieval:
            // Text before a retrieval frame was addressed to the server, not to the person;
            // the server leaves it out of the stored message and the live bubble must match.
            current.text = ""
            current.retrievalCount += 1
        case .thinking:
            current.activity = .thinking
        case .writing:
            current.activity = .writing
        case .acting(let tool):
            current.activity = .acting(tool: tool)
        case .stepEnd:
            current.activity = .waiting
        case .error(let code):
            current.end = .failed(Self.turnErrorText[code] ?? Self.turnFailedFallback)
        case .done:
            current.isWhole = true
        case .usage, .stop:
            break
        }
        turn = current
    }

    /// Unsticks a dialogue whose turn nobody will close.
    func reset() async {
        if await movedToAnotherServer() { return }
        guard case .ready(let id) = screen, let api = apiProvider() else { return }
        let mine = generation
        do {
            _ = try await api.resetConversation(id: id)
            guard mine == generation else { return }
            notice = nil
            await reloadMessages(id: id)
        } catch {
            guard mine == generation, !Task.isCancelled else { return }
            notice = Self.message(for: error)
        }
    }

    // MARK: - History

    func loadHistory() async {
        _ = await movedToAnotherServer()
        historyNotice = nil
        guard let api = apiProvider() else {
            historyState = .failure(Self.notConfiguredMessage)
            return
        }
        historyState = .loading
        let asked = shownServer
        do {
            let list = try await api.fetchConversations(limit: Self.historyLimit)
            guard asked == shownServer else { return }
            conversations = list
            historyState = .loaded
        } catch {
            guard asked == shownServer else { return }
            historyState = .failure(Self.message(for: error))
        }
    }

    /// Why this conversation cannot be deleted right now, or `nil` when it can.
    func deleteBlockedReason(for id: Int) -> String? {
        id == openID && isBusy ? Self.deleteRunningText : nil
    }

    /// The notice with the conversation it is about, so a list of many says what it means.
    var historyNoticeLine: String? {
        guard let notice = historyNotice else { return nil }
        let title = conversations.first { $0.id == notice.conversationID }?.title
        return "«\(title ?? "Разговор \(notice.conversationID)")»: \(notice.text)"
    }

    /// A running-answer notice lasts exactly as long as that answer.
    private func dropFinishedRunningNotice() {
        guard let notice = historyNotice, notice.reason == .answerRunning else { return }
        if deleteBlockedReason(for: notice.conversationID) == nil { historyNotice = nil }
    }

    func deleteConversation(id: Int) async {
        // The row was of the first server: the list is read again instead.
        if isOfAnotherServer { return await loadHistory() }
        if let reason = deleteBlockedReason(for: id) {
            historyNotice = HistoryNotice(conversationID: id, reason: .answerRunning, text: reason)
            return
        }
        guard let api = apiProvider() else {
            historyNotice = HistoryNotice(conversationID: id, reason: .other, text: Self.notConfiguredMessage)
            return
        }
        let asked = shownServer
        var problem: String?
        do {
            try await api.deleteConversation(id: id)
        } catch APIClientError.unexpectedStatus(404) {
            // Already gone: the list only needs to catch up.
        } catch APIClientError.unexpectedStatus(409) {
            problem = Self.deleteConflictText
        } catch {
            problem = Self.message(for: error)
        }
        guard asked == shownServer else { return }
        if let problem {
            historyNotice = HistoryNotice(conversationID: id, reason: .other, text: problem)
            return
        }
        if historyNotice?.conversationID == id { historyNotice = nil }
        conversations.removeAll { $0.id == id }
        // Decided by what is open now: the person may have switched while the request ran.
        if id == openID {
            cancelTurn()
            generation += 1
            openID = nil
            messages = []
            drafts[id] = nil
            unsure[id] = nil
            dictation.commitNow()
            draft = ""
            screen = .empty
        }
    }

    // MARK: - Plans

    private func loadPlans(api: ChatAPI, for messages: [ChatMessageDTO]) async {
        let mine = generation
        for planID in messages.compactMap(\.planId) where plans[planID] == nil {
            do {
                let plan = try await api.fetchPlan(id: planID)
                guard mine == generation else { return }
                plans[planID] = plan
                planDrafts[planID] = ChatPlanDraft(plan: plan.plan)
            } catch {
                guard mine == generation, !Task.isCancelled else { return }
                notice = Self.planLoadFailedText + Self.message(for: error)
            }
        }
    }

    func togglePlanItem(_ item: ChatPlanDraft.Item, planID: Int) {
        planDrafts[planID]?.toggle(item)
    }

    func applyPlan(id planID: Int) async {
        if await movedToAnotherServer() { return }
        guard
            let plan = plans[planID], plan.status == ChatPlanDTO.proposedStatus,
            let draft = planDrafts[planID], !draft.isEmpty,
            !planBusy.contains(planID), let api = apiProvider()
        else { return }
        let asked = shownServer
        planBusy.insert(planID)
        defer { if asked == shownServer { planBusy.remove(planID) } }
        // One key per card until the server answers definitively: a retry after a lost
        // answer then returns the original result instead of writing twice.
        let key = applyKeys[planID] ?? UUID().uuidString
        applyKeys[planID] = key
        do {
            let result = try await api.applyPlan(
                id: planID, selection: draft.selection(of: plan.plan), idempotencyKey: key
            )
            guard asked == shownServer else { return }
            plans[planID] = result.plan
            appliedOperations[planID] = result.appliedOperations
            planNotices[planID] = nil
            applyKeys[planID] = nil
        } catch {
            guard asked == shownServer else { return }
            if case .unexpectedStatus(let status)? = error as? APIClientError {
                applyKeys[planID] = nil
                planNotices[planID] = status == 409 ? Self.planConflictText
                    : (status == 422 || status == 400) ? Self.planRejectedText : Self.message(for: error)
                if status == 409 { await refreshPlan(id: planID, api: api) }
            } else {
                planNotices[planID] = Self.message(for: error)
            }
        }
    }

    func dismissPlan(id planID: Int) async {
        if await movedToAnotherServer() { return }
        guard
            let plan = plans[planID], plan.status == ChatPlanDTO.proposedStatus,
            !planBusy.contains(planID), let api = apiProvider()
        else { return }
        let asked = shownServer
        planBusy.insert(planID)
        defer { if asked == shownServer { planBusy.remove(planID) } }
        var isConflict = false
        do {
            try await api.dismissPlan(id: planID)
        } catch APIClientError.unexpectedStatus(409) {
            isConflict = true
        } catch {
            if asked == shownServer { planNotices[planID] = Self.message(for: error) }
            return
        }
        guard asked == shownServer else { return }
        planNotices[planID] = isConflict ? Self.planConflictText : nil
        // The server owns the status: take it from there rather than guess.
        await refreshPlan(id: planID, api: api)
    }

    /// Takes the stored plan; if that fails the card keeps its old state and says so,
    /// next to whatever the card already had to say.
    private func refreshPlan(id planID: Int, api: ChatAPI) async {
        let asked = shownServer
        do {
            let plan = try await api.fetchPlan(id: planID)
            guard asked == shownServer else { return }
            plans[planID] = plan
        } catch {
            guard asked == shownServer else { return }
            let failure = Self.planRefreshFailedText + Self.message(for: error)
            planNotices[planID] = [planNotices[planID], failure].compactMap { $0 }.joined(separator: " ")
        }
    }

    // MARK: - Texts

    static func text(for refusal: ChatTurnRefusal) -> String {
        if refusal.status == 409 { return turnInFlightText }
        return refusal.code.flatMap { turnErrorText[$0] } ?? turnFailedFallback
    }

    static func message(for error: Error) -> String {
        guard let error = error as? APIClientError else { return "Не получилось связаться с сервером" }
        switch error {
        case .invalidBaseURL: return "Неверный адрес сервера: проверьте его в Настройках"
        case .unauthorized: return "Сервер не принял ключ API: проверьте его в Настройках"
        case .timeout: return "Сервер не ответил вовремя"
        case .transport: return "Нет связи с сервером"
        case .unexpectedStatus(let status): return "Сервер ответил ошибкой \(status)"
        case .invalidResponse: return "Сервер вернул непонятный ответ"
        }
    }

    /// Why a stored answer is not whole: the failure code of a failed turn, or its status.
    static func note(for message: ChatMessageDTO) -> String? {
        switch message.status {
        case ChatMessageDTO.failedStatus:
            return message.errorCode.flatMap { turnErrorText[$0] } ?? turnFailedFallback
        case ChatMessageDTO.interruptedStatus:
            return message.content.isEmpty ? interruptedEmptyText : interruptedText
        default:
            // An open row has its own banner under the feed.
            return nil
        }
    }
}
