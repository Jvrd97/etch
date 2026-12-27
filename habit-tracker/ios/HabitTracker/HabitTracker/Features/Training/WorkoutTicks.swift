// [review:need-review] PHASE-03/328
// summary: sets ticked and not on the server yet, by date, with the movements they were made on — one per process, so neither a stepped day, nor another tab, nor the Face ID lock loses them; memory only
import Foundation

@MainActor
final class WorkoutTicks {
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
            plan.status == .accepted && movements == Self.movements(of: plan)
        }

        private static func movements(of plan: WorkoutPlanDTO) -> [Movement] {
            plan.exercises.map { Movement(name: $0.name, sets: $0.sets) }
        }
    }

    static let shared = WorkoutTicks()

    var waiting: [String: Entry] = [:]
    /// The send running for a date, whichever screen started it.
    var sending: [String: Task<Void, Never>] = [:]
}
