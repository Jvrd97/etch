// [review:need-review] PHASE-03/328
// summary: the workout of one date — read, proposal by the AI (long timeout, the earlier plan stays on a failure, a cut link reads what the server made meanwhile), accept, skip, own version, sets ticked on screen at once and sent as a whole list (a lost send waits in `WorkoutStore` and goes with the next one, before any other write), finish; a write stops when the plan turned out to be another one; every model of a day draws the newest plan the store knows, and another server is another day; the day does not change under an open sheet; an old server without the endpoint hides the feature
import Foundation

@MainActor
final class WorkoutPlanViewModel: ObservableObject {
    enum LoadState: Equatable {
        case idle
        case loading
        case loaded
        /// The server is older than the feature: nothing to show.
        case unsupported
        case failure(String)
    }

    static let proposeTimeout: TimeInterval = 180

    /// The workout of the phone's day. It lives as long as the app: the Face ID lock takes the screens away,
    /// and a proposal on its way must not go with them.
    static let today = live()

    @Published private(set) var state: LoadState = .idle
    @Published private(set) var date = ""
    @Published private(set) var plan: WorkoutPlanDTO?
    @Published private(set) var allowed: [WorkoutMovementDTO] = []
    @Published private(set) var isSaving = false
    @Published var message: String?
    /// Days the AI is working on: stepping to another day and back must not start a second ask.
    @Published private var proposing: Set<WorkoutStore.Key> = []

    /// The open sheet of the workout. Weak, so a sheet that is torn down without closing lets the day go.
    weak var openSheet: AnyObject?

    private let apiProvider: () -> WorkoutPlanAPI?
    private let proposeAPIProvider: () -> WorkoutPlanAPI?
    private let store: WorkoutStore
    /// The address in Settings right now.
    private let server: () -> String
    /// The server and the day of what is on screen.
    private var shown = WorkoutStore.Key(server: "", day: "")
    private var readsSent = 0
    private var stamp: ReadStamp?
    /// The line a failed re-read wrote, so a read that works takes back that line and no other.
    private var rereadFailure: String?

    init(
        apiProvider: @escaping () -> WorkoutPlanAPI?,
        proposeAPIProvider: (() -> WorkoutPlanAPI?)? = nil,
        store: WorkoutStore? = nil,
        server: @escaping () -> String = { ServerScopedCacheStore.storedServer() }
    ) {
        self.apiProvider = apiProvider
        self.proposeAPIProvider = proposeAPIProvider ?? apiProvider
        self.store = store ?? .shared
        self.server = server
    }

    static func live() -> WorkoutPlanViewModel {
        WorkoutPlanViewModel(
            apiProvider: { APIClient.live() },
            proposeAPIProvider: { APIClient.live(timeout: proposeTimeout) }
        )
    }

    var isProposing: Bool { proposing.contains(shown) }
    var hasUnsentSets: Bool { store.waiting[shown] != nil }

    // MARK: Reading

    /// The card of `day` came on, or its day changed. An open sheet keeps its own day: past midnight the
    /// workout must not vanish from under the hand.
    func follow(day: String) async {
        let wanted = openSheet == nil || date.isEmpty ? day : date
        let key = WorkoutStore.Key(server: server(), day: wanted)
        let isWaiting = store.waiting.keys.contains { $0.server == key.server }
        if shown == key, stamp?.isRecent() == true, !isWaiting { return }
        await show(date: wanted)
    }

    /// Shows the workout of `day`. The same day again is read in place, another one, or the same day of another
    /// server, starts from the loader.
    func show(date day: String) async {
        let key = WorkoutStore.Key(server: server(), day: day)
        if key != shown {
            shown = key
            date = day
            plan = nil
            allowed = []
            message = nil
            stamp = nil
            state = .loading
        } else if state != .loaded, state != .unsupported {
            state = .loading
        } else {
            // Another tab may have ticked or written since: what it knows is drawn before the server answers.
            drawNewest()
        }
        await read(key)
        for waiting in store.waiting.keys.sorted(by: { $0.day < $1.day }) where waiting.server == key.server {
            await sendSets(waiting)
        }
    }

    private func read(_ key: WorkoutStore.Key) async {
        // After a long ask the address may be another one: its answer is not this key's.
        guard key.server == server() else { return }
        readsSent += 1
        let mine = readsSent
        guard let api = apiProvider() else {
            fail(WorkoutFormat.notConfiguredMessage)
            return
        }
        let sent = ReadStamp()
        let turn = store.nextTurn()
        do {
            let answer = try await api.fetchWorkoutPlan(date: key.day)
            store.learn(answer.plan, of: key, turn: turn)
            guard key == shown else { return }
            allowed = answer.allowedExercises
            drawNewest()
            state = .loaded
            guard mine == readsSent else { return }
            stamp = sent
            let isSettled = message == WorkoutFormat.progressWaitsMessage && !hasUnsentSets
            if message == rereadFailure || isSettled { message = nil }
            rereadFailure = nil
        } catch APIClientError.unexpectedStatus(404) {
            guard key == shown, mine == readsSent else { return }
            state = .unsupported
            stamp = sent
        } catch {
            guard key == shown, mine == readsSent, !Task.isCancelled else { return }
            fail(WorkoutFormat.message(for: error))
        }
    }

    private func fail(_ text: String) {
        switch state {
        case .loaded:
            message = text
            rereadFailure = text
        case .unsupported:
            break
        case .idle, .loading, .failure:
            state = .failure(text)
        }
    }

    private func drawNewest() {
        let waited = hasUnsentSets
        guard let newest = store.current(shown) else { return }
        plan = newest
        // The store let the ticks go with the list they were made on: silence would read as «sent».
        if waited, !hasUnsentSets { message = WorkoutFormat.progressRefusedMessage }
    }

    /// The answer of a write: newer than any read still on its way.
    private func take(_ answer: WorkoutPlanDTO, of key: WorkoutStore.Key) {
        store.learn(answer, of: key, turn: store.nextTurn())
        guard key == shown else { return }
        drawNewest()
        state = .loaded
        stamp = ReadStamp()
    }

    /// The address in Settings changed and nothing was read from the new one yet: what is on screen is not its plan.
    private var isOfAnotherServer: Bool { shown.server != server() }

    // MARK: Deciding

    func propose(wish: String, minutes: Int?) async {
        let day = date
        let key = shown
        guard !isOfAnotherServer, !proposing.contains(key) else { return }
        guard let api = proposeAPIProvider() else {
            message = WorkoutFormat.notConfiguredMessage
            return
        }
        let text = wish.trimmingCharacters(in: .whitespacesAndNewlines)
        let before = plan
        proposing.insert(key)
        message = nil
        defer { proposing.remove(key) }
        do {
            let proposed = try await api.proposeWorkout(
                date: day, WorkoutProposeDTO(wish: text.isEmpty ? nil : text, minutes: minutes)
            )
            take(proposed, of: key)
        } catch {
            guard key == shown else { return }
            guard (error as? APIClientError)?.isConnectivity == true else {
                message = WorkoutFormat.message(for: error)
                return
            }
            // The phone slept or the link broke, and the server may have finished without us.
            await read(key)
            guard key == shown, plan == before else { return }
            message = WorkoutFormat.proposalCutMessage
            rereadFailure = message
        }
    }

    func accept() async { await write { try await $0.setWorkoutStatus(date: $1, .accepted) } }

    func skip() async {
        guard await setsArrived() else { return }
        await write { try await $0.setWorkoutStatus(date: $1, .skipped) }
    }

    /// Saves the person's own version; it is accepted at once. False keeps the editor open. The server keeps
    /// the sets of the movements that stay, so it must have them first.
    func save(_ draft: WorkoutDraft) async -> Bool {
        guard await setsArrived() else { return false }
        let key = shown
        return await write { api, day in
            do {
                return try await api.saveWorkoutPlan(date: day, draft.payload)
            } catch APIClientError.unexpectedStatus(409) {
                // The server refuses an edit only over a finished workout: it was closed on another device.
                await self.read(key)
                throw FinishedElsewhere()
            }
        }
    }

    private struct FinishedElsewhere: Error {}

    @discardableResult
    private func write(_ call: (WorkoutPlanAPI, String) async throws -> WorkoutPlanDTO) async -> Bool {
        guard !isSaving, !isOfAnotherServer else { return false }
        guard let api = apiProvider() else {
            message = WorkoutFormat.notConfiguredMessage
            return false
        }
        let key = shown
        isSaving = true
        message = nil
        defer { isSaving = false }
        do {
            take(try await call(api, key.day), of: key)
            return true
        } catch {
            if key == shown {
                message = error is FinishedElsewhere ? WorkoutFormat.finishedElsewhereMessage : WorkoutFormat.message(for: error)
            }
            return false
        }
    }

    // MARK: Doing

    /// A tap on dot `number` fills the sets up to it; on the last filled one it takes that one back.
    func tapSet(exercise index: Int, number: Int) async {
        guard let seen = plan, seen.exercises.indices.contains(index), (1...seen.exercises[index].sets).contains(number),
              var changed = newestToTick() else { return }
        changed.exercises[index].doneSets = seen.exercises[index].doneSets == number ? number - 1 : number
        keep(changed)
        await sendSets(shown)
    }

    /// Ends the workout. `markAll` ticks every set first.
    func finish(markAll: Bool) async {
        guard var changed = newestToTick() else { return }
        if markAll {
            for index in changed.exercises.indices { changed.exercises[index].doneSets = changed.exercises[index].sets }
            keep(changed)
        }
        // The server counts the week's volume from the ticks, so it must have them before the end.
        guard await setsArrived() else { return }
        await write { try await $0.setWorkoutStatus(date: $1, .done) }
    }

    /// The accepted plan on screen with every set known by now, whichever tab ticked it. Nil when nothing can be
    /// ticked, or when the newest plan is not the list the person is looking at: that one is drawn instead.
    private func newestToTick() -> WorkoutPlanDTO? {
        guard !isSaving, !isOfAnotherServer, let seen = plan, seen.status == .accepted else { return nil }
        drawNewest()
        guard let plan, WorkoutStore.Entry(seen).belongs(to: plan) else {
            message = WorkoutFormat.progressRefusedMessage
            return nil
        }
        return plan
    }

    /// Ticks go on screen at once and wait for the server.
    private func keep(_ changed: WorkoutPlanDTO) {
        plan = changed
        store.waiting[shown] = WorkoutStore.Entry(changed)
    }

    /// Whether the server has every tick of the plan on screen, and that plan is still the one the person saw:
    /// a write after ticks that were refused would land on a plan nobody has read. Says so when it is not.
    private func setsArrived() async -> Bool {
        guard !isOfAnotherServer else { return false }
        // A day without a plan has no sets the server could miss.
        guard let seen = plan else { return true }
        let key = shown
        let isTaken = await sendSets(key)
        guard key == shown else { return false }
        if hasUnsentSets {
            if message == nil { message = WorkoutFormat.progressWaitsMessage }
            return false
        }
        guard isTaken, let plan, plan.status == seen.status, WorkoutStore.Entry(seen).hasMovements(of: plan) else {
            message = WorkoutFormat.progressRefusedMessage
            return false
        }
        return true
    }

    /// One send per day at a time: ticks made meanwhile go with the next turn of the running loop, and
    /// whoever asks waits for it. True when nothing was refused, dropped or left waiting.
    @discardableResult
    private func sendSets(_ key: WorkoutStore.Key) async -> Bool {
        if let running = store.sending[key] { return await running.value }
        guard store.waiting[key] != nil else { return true }
        let task = Task { await sendLoop(key) }
        store.sending[key] = task
        return await task.value
    }

    private func sendLoop(_ key: WorkoutStore.Key) async -> Bool {
        defer { store.sending[key] = nil }
        var isRefused = false
        while let waiting = store.waiting[key] {
            guard key.server == server() else { return false }
            guard let api = apiProvider() else {
                if key == shown { message = WorkoutFormat.notConfiguredMessage }
                return false
            }
            do {
                // A day off the screen was not read since its ticks: its plan may be another one by now.
                if key != shown {
                    let turn = store.nextTurn()
                    store.learn(try await api.fetchWorkoutPlan(date: key.day).plan, of: key, turn: turn)
                    _ = store.current(key)
                    if store.waiting[key] == nil { isRefused = true }
                    guard store.waiting[key] == waiting else { continue }
                }
                let answer = try await api.putWorkoutProgress(date: key.day, doneSets: waiting.doneSets)
                guard store.waiting[key] == waiting else { continue }
                store.waiting[key] = nil
                take(answer, of: key)
                if key == shown, !isRefused { message = nil }
            } catch where WorkoutFormat.isRefusal(error) {
                // The plan was replaced elsewhere: sending the same ticks again can only be refused again.
                isRefused = true
                if store.waiting[key] == waiting { store.waiting[key] = nil }
                guard key == shown else { continue }
                await read(key)
                if key == shown { message = WorkoutFormat.progressRefusedMessage }
            } catch {
                if key == shown {
                    let isOffline = (error as? APIClientError)?.isConnectivity ?? false
                    message = isOffline ? WorkoutFormat.progressWaitsMessage : WorkoutFormat.message(for: error)
                }
                return false
            }
        }
        return !isRefused
    }
}
