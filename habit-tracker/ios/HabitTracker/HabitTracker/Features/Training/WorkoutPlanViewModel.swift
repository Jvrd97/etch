// [review:need-review] PHASE-03/328
// summary: the workout of one date — read, proposal by the AI (long timeout, the earlier plan stays on a failure, a cut link reads what the server made meanwhile), accept, skip, own version, sets ticked on screen at once and sent as a whole list (a lost send waits in `WorkoutTicks` and goes with the next one, before any other write), finish; the day does not change under an open sheet; an old server without the endpoint hides the feature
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
    /// Dates the AI is working on: stepping to another day and back must not start a second ask.
    @Published private var proposing: Set<String> = []

    /// The open sheet of the workout. Weak, so a sheet that is torn down without closing lets the day go.
    weak var openSheet: AnyObject?

    private let apiProvider: () -> WorkoutPlanAPI?
    private let proposeAPIProvider: () -> WorkoutPlanAPI?
    private let ticks: WorkoutTicks
    private var generation = 0
    private var stamp: ReadStamp?
    /// The line a failed re-read wrote, so a read that works takes back that line and no other.
    private var rereadFailure: String?

    init(
        apiProvider: @escaping () -> WorkoutPlanAPI?,
        proposeAPIProvider: (() -> WorkoutPlanAPI?)? = nil,
        ticks: WorkoutTicks? = nil
    ) {
        self.apiProvider = apiProvider
        self.proposeAPIProvider = proposeAPIProvider ?? apiProvider
        self.ticks = ticks ?? .shared
    }

    static func live() -> WorkoutPlanViewModel {
        WorkoutPlanViewModel(
            apiProvider: { APIClient.live() },
            proposeAPIProvider: { APIClient.live(timeout: proposeTimeout) }
        )
    }

    var isProposing: Bool { proposing.contains(date) }
    var hasUnsentSets: Bool { ticks.waiting[date] != nil }

    // MARK: Reading

    /// The card of `day` came on, or its day changed. An open sheet keeps its own day: past midnight the
    /// workout must not vanish from under the hand.
    func follow(day: String) async {
        let wanted = openSheet == nil || date.isEmpty ? day : date
        if wanted == date, stamp?.isRecent() == true, ticks.waiting.isEmpty { return }
        await show(date: wanted)
    }

    /// Shows the workout of `day`. The same day again is read in place, another one starts from the loader.
    func show(date day: String) async {
        if day != date {
            date = day
            plan = nil
            allowed = []
            message = nil
            stamp = nil
            state = .loading
        } else if state != .loaded, state != .unsupported {
            state = .loading
        }
        await read(day)
        for waitingDay in ticks.waiting.keys.sorted() { await sendSets(waitingDay) }
    }

    private func read(_ day: String) async {
        generation += 1
        let mine = generation
        guard let api = apiProvider() else {
            fail(WorkoutFormat.notConfiguredMessage)
            return
        }
        let sent = ReadStamp()
        do {
            let answer = try await api.fetchWorkoutPlan(date: day)
            guard day == date else { return }
            allowed = answer.allowedExercises
            // A write answered meanwhile: its plan is the newer one.
            guard mine == generation else { return }
            put(answer.plan)
            state = .loaded
            stamp = sent
            if message == rereadFailure { message = nil }
            rereadFailure = nil
        } catch APIClientError.unexpectedStatus(404) {
            guard mine == generation else { return }
            state = .unsupported
            stamp = sent
        } catch {
            guard mine == generation, !Task.isCancelled else { return }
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

    /// Ticks not sent yet are newer than the answer; on another list of movements they mean nothing.
    private func put(_ answer: WorkoutPlanDTO?) {
        plan = answer
        guard let waiting = ticks.waiting[date] else { return }
        guard let answer, waiting.belongs(to: answer) else {
            ticks.waiting[date] = nil
            return
        }
        for (index, done) in waiting.doneSets.enumerated() { plan?.exercises[index].doneSets = done }
    }

    /// The answer of a write: newer than any read still on its way.
    private func take(_ answer: WorkoutPlanDTO) {
        generation += 1
        plan = answer
        state = .loaded
        stamp = ReadStamp()
    }

    // MARK: Deciding

    func propose(wish: String, minutes: Int?) async {
        let day = date
        guard !proposing.contains(day) else { return }
        guard let api = proposeAPIProvider() else {
            message = WorkoutFormat.notConfiguredMessage
            return
        }
        let text = wish.trimmingCharacters(in: .whitespacesAndNewlines)
        let before = plan
        proposing.insert(day)
        message = nil
        defer { proposing.remove(day) }
        do {
            let proposed = try await api.proposeWorkout(
                date: day, WorkoutProposeDTO(wish: text.isEmpty ? nil : text, minutes: minutes)
            )
            if day == date { take(proposed) }
        } catch {
            guard day == date else { return }
            guard (error as? APIClientError)?.isConnectivity == true else {
                message = WorkoutFormat.message(for: error)
                return
            }
            // The phone slept or the link broke, and the server may have finished without us.
            await read(day)
            guard day == date, plan == before else { return }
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
        return await write { try await $0.saveWorkoutPlan(date: $1, draft.payload) }
    }

    @discardableResult
    private func write(_ call: (WorkoutPlanAPI, String) async throws -> WorkoutPlanDTO) async -> Bool {
        guard !isSaving else { return false }
        guard let api = apiProvider() else {
            message = WorkoutFormat.notConfiguredMessage
            return false
        }
        let day = date
        isSaving = true
        message = nil
        defer { isSaving = false }
        do {
            let answer = try await call(api, day)
            if day == date { take(answer) }
            return true
        } catch {
            if day == date { message = WorkoutFormat.message(for: error) }
            return false
        }
    }

    // MARK: Doing

    /// A tap on dot `number` fills the sets up to it; on the last filled one it takes that one back.
    func tapSet(exercise index: Int, number: Int) async {
        guard !isSaving, var changed = plan, changed.status == .accepted, changed.exercises.indices.contains(index) else { return }
        let exercise = changed.exercises[index]
        guard (1...exercise.sets).contains(number) else { return }
        changed.exercises[index].doneSets = exercise.doneSets == number ? number - 1 : number
        await tick(changed)
    }

    /// Ends the workout. `markAll` ticks every set first.
    func finish(markAll: Bool) async {
        guard !isSaving, var changed = plan, changed.status == .accepted else { return }
        if markAll {
            for index in changed.exercises.indices { changed.exercises[index].doneSets = changed.exercises[index].sets }
            await tick(changed)
        }
        // The server counts the week's volume from the ticks, so it must have them before the end.
        guard await setsArrived() else { return }
        await write { try await $0.setWorkoutStatus(date: $1, .done) }
    }

    private func tick(_ changed: WorkoutPlanDTO) async {
        plan = changed
        ticks.waiting[date] = WorkoutTicks.Entry(changed)
        await sendSets(date)
    }

    /// Whether the server has every tick of the day on screen; says so when it does not.
    private func setsArrived() async -> Bool {
        await sendSets(date)
        guard hasUnsentSets else { return true }
        if message == nil { message = WorkoutFormat.progressWaitsMessage }
        return false
    }

    /// One send per date at a time: ticks made meanwhile go with the next turn of the running loop, and
    /// whoever asks waits for it.
    private func sendSets(_ day: String) async {
        if let running = ticks.sending[day] {
            await running.value
            return
        }
        guard ticks.waiting[day] != nil else { return }
        let task = Task { await sendLoop(day: day) }
        ticks.sending[day] = task
        await task.value
    }

    private func sendLoop(day: String) async {
        defer { ticks.sending[day] = nil }
        while let waiting = ticks.waiting[day] {
            guard let api = apiProvider() else {
                if day == date { message = WorkoutFormat.notConfiguredMessage }
                return
            }
            do {
                // A day off the screen was not read since its ticks: its plan may be another one by now.
                if day != date {
                    let current = try await api.fetchWorkoutPlan(date: day).plan
                    guard let current, waiting.belongs(to: current) else {
                        if ticks.waiting[day] == waiting { ticks.waiting[day] = nil }
                        continue
                    }
                }
                let answer = try await api.putWorkoutProgress(date: day, doneSets: waiting.doneSets)
                guard ticks.waiting[day] == waiting else { continue }
                ticks.waiting[day] = nil
                if day == date {
                    take(answer)
                    message = nil
                }
            } catch {
                await sendFailed(error, day: day)
                return
            }
        }
    }

    private func sendFailed(_ error: Error, day: String) async {
        if WorkoutFormat.isRefusal(error) {
            // The plan was replaced elsewhere: sending the same ticks again can only be refused again.
            ticks.waiting[day] = nil
            guard day == date else { return }
            await read(day)
            if day == date { message = WorkoutFormat.progressRefusedMessage }
        } else if day == date {
            let isOffline = (error as? APIClientError)?.isConnectivity ?? false
            message = isOffline ? WorkoutFormat.progressWaitsMessage : WorkoutFormat.message(for: error)
        }
    }
}
