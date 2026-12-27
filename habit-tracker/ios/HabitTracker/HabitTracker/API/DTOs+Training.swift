// [review:need-review] PHASE-03/328
// summary: wire types of the workout of a date (`/training/plan/{date}`): the plan with the sets done per movement, the movements allowed that day, and the bodies of the ask, the write, the status and the progress
import Foundation

enum WorkoutStatus: String, Codable {
    case proposed
    case accepted
    case done
    case skipped
}

enum WorkoutPattern: String, Codable, CaseIterable {
    case pull
    case push
    case legs
    case core
    case run
    case cardio
}

struct WorkoutExerciseDTO: Codable, Equatable {
    var name: String
    var pattern: WorkoutPattern
    var sets: Int
    /// «6-8», «30 сек», «20 мин».
    var reps: String
    var weightKg: Double?
    var note: String?
    var doneSets: Int
}

/// A movement the gates of the day leave open.
struct WorkoutMovementDTO: Codable, Equatable, Hashable {
    let name: String
    let pattern: WorkoutPattern
}

struct WorkoutExcludedDTO: Codable, Equatable {
    let exercise: String
    let gate: String
    let reason: String
}

struct WorkoutGateDTO: Codable, Equatable {
    let code: String
    let reason: String
}

struct WorkoutPlanDTO: Codable, Equatable {
    let date: String
    var status: WorkoutStatus
    let source: String
    let title: String
    let minutes: Int
    let why: String
    let rir: String
    let volumeFactor: Double
    var exercises: [WorkoutExerciseDTO]
    let excluded: [WorkoutExcludedDTO]
    let gates: [WorkoutGateDTO]

    var totalSets: Int { exercises.reduce(0) { $0 + $1.sets } }
    var doneSets: Int { exercises.reduce(0) { $0 + $1.doneSets } }
}

struct WorkoutPlanDayDTO: Codable, Equatable {
    let date: String
    let plan: WorkoutPlanDTO?
    let allowedExercises: [WorkoutMovementDTO]
}

struct WorkoutProposeDTO: Codable, Equatable {
    let wish: String?
    let minutes: Int?
}

struct WorkoutExerciseWriteDTO: Codable, Equatable {
    let name: String
    let pattern: WorkoutPattern
    let sets: Int
    let reps: String
    let weightKg: Double?
    let note: String?
}

struct WorkoutPlanWriteDTO: Codable, Equatable {
    let title: String
    let minutes: Int
    let why: String
    let exercises: [WorkoutExerciseWriteDTO]
}

struct WorkoutStatusDTO: Codable, Equatable {
    let status: WorkoutStatus
}

struct WorkoutProgressDTO: Codable, Equatable {
    let doneSets: [Int]
}
