// [review:need-review] PHASE-03/328
// summary: WorkoutPlanAPI — read, ask for a proposal, write, status and progress of the workout of a date; APIClient implements it on the shared request helpers
import Foundation

/// What the workout screen needs; `APIClient` is the production implementation.
protocol WorkoutPlanAPI {
    func fetchWorkoutPlan(date: String) async throws -> WorkoutPlanDayDTO
    /// The server asks a model and answers when it is done: tens of seconds, so the client needs a long timeout.
    func proposeWorkout(date: String, _ ask: WorkoutProposeDTO) async throws -> WorkoutPlanDTO
    func saveWorkoutPlan(date: String, _ plan: WorkoutPlanWriteDTO) async throws -> WorkoutPlanDTO
    func setWorkoutStatus(date: String, _ status: WorkoutStatus) async throws -> WorkoutPlanDTO
    /// The whole list every time, so a later answer covers a lost one.
    func putWorkoutProgress(date: String, doneSets: [Int]) async throws -> WorkoutPlanDTO
}

extension APIClient: WorkoutPlanAPI {
    private static func planPath(_ date: String) -> String { "/training/plan/\(date)" }

    func fetchWorkoutPlan(date: String) async throws -> WorkoutPlanDayDTO {
        try await getJSON(path: Self.planPath(date), query: [])
    }

    func proposeWorkout(date: String, _ ask: WorkoutProposeDTO) async throws -> WorkoutPlanDTO {
        try await sendJSON(path: Self.planPath(date) + "/propose", method: "POST", body: ask)
    }

    func saveWorkoutPlan(date: String, _ plan: WorkoutPlanWriteDTO) async throws -> WorkoutPlanDTO {
        try await sendJSON(path: Self.planPath(date), method: "PUT", body: plan)
    }

    func setWorkoutStatus(date: String, _ status: WorkoutStatus) async throws -> WorkoutPlanDTO {
        try await sendJSON(path: Self.planPath(date) + "/status", method: "POST", body: WorkoutStatusDTO(status: status))
    }

    func putWorkoutProgress(date: String, doneSets: [Int]) async throws -> WorkoutPlanDTO {
        try await sendJSON(path: Self.planPath(date) + "/progress", method: "PUT", body: WorkoutProgressDTO(doneSets: doneSets))
    }
}
