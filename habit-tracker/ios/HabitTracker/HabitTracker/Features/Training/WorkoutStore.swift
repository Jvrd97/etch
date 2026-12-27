// [review:need-review] PHASE-03/328
// summary: what the process knows about the workouts — the newest plan of a day and the sets ticked and not sent yet, by server and day, with the movements they were made on — one for every screen, so neither a stepped day, nor another tab, nor the Face ID lock, nor another server loses or misplaces a set; memory only
import Foundation

@MainActor
final class WorkoutStore {
    /// A day of one server: the same date elsewhere is another workout.
    struct Key: Hashable {
        let server: String
        let day: String
    }

    /// The ticks of one day. They count only for the list they were made on.
    struct Entry: Equatable {
        private struct Movement: Equatable {
            let name: String
            let sets: Int
        }

        private let movements: [Movement]
        let doneSets: [Int]

        init(_ plan: WorkoutPlanDTO) {
            movements = Self.movements(of: plan)
            doneSets = plan.exercises.map(\.doneSets)
        }

        func belongs(to plan: WorkoutPlanDTO) -> Bool {
            plan.status == .accepted && hasMovements(of: plan)
        }

        func hasMovements(of plan: WorkoutPlanDTO) -> Bool {
            movements == Self.movements(of: plan)
        }

        private static func movements(of plan: WorkoutPlanDTO) -> [Movement] {
            plan.exercises.map { Movement(name: $0.name, sets: $0.sets) }
        }
    }

    private struct Known {
        let turn: Int
        let plan: WorkoutPlanDTO?
    }

    static let shared = WorkoutStore()

    var waiting: [Key: Entry] = [:]
    /// The send running for a day, whichever screen started it. True when the server took every tick.
    var sending: [Key: Task<Bool, Never>] = [:]
    private var known: [Key: Known] = [:]
    private var turns = 0

    /// Order of the answers: a read takes its turn when it leaves, a write when it is answered.
    func nextTurn() -> Int {
        turns += 1
        return turns
    }

    /// An answer older than the one already known changes nothing.
    func learn(_ plan: WorkoutPlanDTO?, of key: Key, turn: Int) {
        if let newest = known[key], newest.turn > turn { return }
        known[key] = Known(turn: turn, plan: plan)
    }

    /// The newest plan of the day with the ticks still waiting drawn over it; nil when the day was never read.
    /// Ticks made on another list of movements mean nothing any more and go.
    func current(_ key: Key) -> WorkoutPlanDTO?? {
        guard let newest = known[key] else { return nil }
        guard let ticks = waiting[key] else { return .some(newest.plan) }
        guard var plan = newest.plan, ticks.belongs(to: plan) else {
            waiting[key] = nil
            return .some(newest.plan)
        }
        for (index, done) in ticks.doneSets.enumerated() { plan.exercises[index].doneSets = done }
        return .some(plan)
    }
}
