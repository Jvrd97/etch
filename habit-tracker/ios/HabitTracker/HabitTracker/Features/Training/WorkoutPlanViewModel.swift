// [review:need-review] PHASE-03/328
// summary: the workout of one date — read, proposal by the AI (long timeout, the earlier plan stays on a failure), accept, skip, own version, sets ticked on screen at once and sent as a whole list (a lost send waits in memory and goes with the next one), finish; an old server without the endpoint hides the feature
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

    @Published private(set) var state: LoadState = .idle
    @Published private(set) var date = ""
    @Published private(set) var plan: WorkoutPlanDTO?
    @Published private(set) var allowed: [WorkoutMovementDTO] = []
    @Published private(set) var isProposing = false
    @Published private(set) var isSaving = false
    @Published var message: String?

    private let apiProvider: () -> WorkoutPlanAPI?
    private let proposeAPIProvider: () -> WorkoutPlanAPI?
    /// Sets ticked and not on the server yet, by date: stepping to another day keeps them.
    private var unsentSets: [String: [Int]] = [:]
    private var sending: Task<Void, Never>?
    private var generation = 0

    init(apiProvider: @escaping () -> WorkoutPlanAPI?, proposeAPIProvider: (() -> WorkoutPlanAPI?)? = nil) {
        self.apiProvider = apiProvider
        self.proposeAPIProvider = proposeAPIProvider ?? apiProvider
    }

    static func live() -> WorkoutPlanViewModel {
        WorkoutPlanViewModel(
            apiProvider: { APIClient.live() },
            proposeAPIProvider: { APIClient.live(timeout: proposeTimeout) }
        )
    }

    var hasUnsentSets: Bool { unsentSets[date] != nil }

    // MARK: Reading

    /// Shows the workout of `day`. The same day again is read in place, another one starts from the loader.
    func show(date day: String) async {
        if day != date {
            date = day
            plan = nil
            allowed = []
            message = nil
            isProposing = false
            state = .loading
        } else if state == .idle {
            state = .loading
        }
        generation += 1
        let mine = generation
        guard let api = apiProvider() else {
            fail(WorkoutFormat.notConfiguredMessage)
            return
        }
        do {
            let answer = try await api.fetchWorkoutPlan(date: day)
            guard mine == generation else { return }
            allowed = answer.allowedExercises
            // A proposal on its way will replace the plan; ticks not sent yet are newer than this answer.
            put(answer.plan)
            state = .loaded
        } catch APIClientError.unexpectedStatus(404) {
            guard mine == generation else { return }
            state = .unsupported
        } catch {
            guard mine == generation, !Task.isCancelled else { return }
            fail(WorkoutFormat.message(for: error))
        }
        if state == .loaded { await sendSets() }
    }

    private func fail(_ text: String) {
        if state == .loaded { message = text } else { state = .failure(text) }
    }

    private func put(_ answer: WorkoutPlanDTO?) {
        plan = answer
        guard let waiting = unsentSets[date] else { return }
        guard waiting.count == plan?.exercises.count, plan?.status == .accepted else {
            // The plan was replaced elsewhere: the ticks belong to a list that is gone.
            unsentSets[date] = nil
            return
        }
        for index in waiting.indices { plan?.exercises[index].doneSets = waiting[index] }
    }

    // MARK: Deciding

    func propose(wish: String, minutes: Int?) async {
        guard !isProposing else { return }
        guard let api = proposeAPIProvider() else {
            message = WorkoutFormat.notConfiguredMessage
            return
        }
        let day = date
        let text = wish.trimmingCharacters(in: .whitespacesAndNewlines)
        isProposing = true
        message = nil
        do {
            let proposed = try await api.proposeWorkout(
                date: day, WorkoutProposeDTO(wish: text.isEmpty ? nil : text, minutes: minutes)
            )
            guard day == date else { return }
            generation += 1
            plan = proposed
            state = .loaded
        } catch {
            guard day == date else { return }
            message = WorkoutFormat.message(for: error)
        }
        isProposing = false
    }

    func accept() async { await write { try await $0.setWorkoutStatus(date: $1, .accepted) } }

    func skip() async { await write { try await $0.setWorkoutStatus(date: $1, .skipped) } }

    /// Saves the person's own version; it is accepted at once. False keeps the editor open.
    func save(_ draft: WorkoutDraft) async -> Bool {
        await write { try await $0.saveWorkoutPlan(date: $1, draft.payload) }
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
            guard day == date else { return true }
            generation += 1
            unsentSets[day] = nil
            plan = answer
            return true
        } catch {
            if day == date { message = WorkoutFormat.message(for: error) }
            return false
        }
    }

    // MARK: Doing

    /// A tap on dot `number` fills the sets up to it; on the last filled one it takes that one back.
    func tapSet(exercise index: Int, number: Int) async {
        guard let current = plan, current.status == .accepted, current.exercises.indices.contains(index) else { return }
        let exercise = current.exercises[index]
        guard (1...exercise.sets).contains(number) else { return }
        plan?.exercises[index].doneSets = exercise.doneSets == number ? number - 1 : number
        unsentSets[date] = plan?.exercises.map(\.doneSets)
        await sendSets()
    }

    /// Ends the workout. `markAll` ticks every set first.
    func finish(markAll: Bool) async {
        guard plan?.status == .accepted else { return }
        if markAll, let exercises = plan?.exercises {
            for index in exercises.indices { plan?.exercises[index].doneSets = exercises[index].sets }
            unsentSets[date] = plan?.exercises.map(\.doneSets)
        }
        await sendSets()
        // The server counts the week's volume from the ticks, so it must have them before the end.
        guard !hasUnsentSets else { return }
        await write { try await $0.setWorkoutStatus(date: $1, .done) }
    }

    /// One send at a time: ticks made meanwhile go with the next turn of the running loop, and whoever asks
    /// waits for it.
    private func sendSets() async {
        if let sending {
            await sending.value
            return
        }
        guard unsentSets[date] != nil else { return }
        let task = Task {
            defer { sending = nil }
            await sendLoop(day: date)
        }
        sending = task
        await task.value
    }

    private func sendLoop(day: String) async {
        while let sets = unsentSets[day] {
            guard let api = apiProvider() else {
                message = WorkoutFormat.notConfiguredMessage
                return
            }
            do {
                let answer = try await api.putWorkoutProgress(date: day, doneSets: sets)
                guard unsentSets[day] == sets else { continue }
                unsentSets[day] = nil
                if day == date {
                    generation += 1
                    plan = answer
                    message = nil
                }
            } catch {
                if day == date {
                    let isOffline = (error as? APIClientError)?.isConnectivity ?? false
                    message = isOffline ? WorkoutFormat.progressWaitsMessage : WorkoutFormat.message(for: error)
                }
                return
            }
        }
    }
}
