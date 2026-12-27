// [review:need-review] PHASE-03/328
// summary: the words of the workout — a line of an exercise, the state of the day on the card, errors by status code — and the editable draft of a plan with its checks
import Foundation

enum WorkoutFormat {
    static let notConfiguredMessage = "Укажите адрес сервера: «Ещё» → «Настройки»"
    static let progressWaitsMessage = "Нет связи. Отметки на экране, отправлю при следующем нажатии."

    /// «3 × 6-8 · 40 кг».
    static func line(sets: Int, reps: String, weightKg: Double?) -> String {
        let base = "\(sets) × \(reps)"
        guard let weightKg, weightKg > 0 else { return base }
        return "\(base) · \(TrendText.number(weightKg)) кг"
    }

    /// The catalogue of the server is in lower case.
    static func name(_ name: String) -> String { name.prefix(1).uppercased() + name.dropFirst() }

    /// «RIR 1-2» of the server in words: repetitions left in reserve at the end of a set.
    static func reserve(_ rir: String) -> String? {
        let value = rir.replacingOccurrences(of: "RIR", with: "").trimmingCharacters(in: .whitespaces)
        return value.isEmpty ? nil : "запас повторов \(value)"
    }

    static func exercises(_ count: Int) -> String {
        "\(count) \(DashboardFormat.plural(count, one: "упражнение", few: "упражнения", many: "упражнений"))"
    }

    static func pattern(_ pattern: WorkoutPattern) -> String {
        switch pattern {
        case .pull: return "Тяга"
        case .push: return "Жим"
        case .legs: return "Ноги"
        case .core: return "Корпус"
        case .run: return "Бег"
        case .cardio: return "Кардио"
        }
    }

    static func icon(_ pattern: WorkoutPattern) -> String {
        switch pattern {
        case .pull: return "figure.climbing"
        case .push: return "dumbbell.fill"
        case .legs: return "figure.strengthtraining.functional"
        case .core: return "figure.core.training"
        case .run: return "figure.run"
        case .cardio: return "heart.fill"
        }
    }

    /// The second line of the card: where the day stands.
    static func cardLine(_ plan: WorkoutPlanDTO?) -> String {
        guard let plan else { return "Плана на этот день нет" }
        switch plan.status {
        case .proposed: return "AI предлагает · \(plan.minutes) мин · \(exercises(plan.exercises.count))"
        case .accepted: return "\(plan.minutes) мин · подходы \(plan.doneSets) из \(plan.totalSets)"
        case .done: return "Сделано · подходы \(plan.doneSets) из \(plan.totalSets)"
        case .skipped: return "День без тренировки"
        }
    }

    static func message(for error: Error) -> String {
        guard let error = error as? APIClientError else { return "Что-то пошло не так" }
        switch error {
        case .unexpectedStatus(409): return "План на этот день уже принят. Его можно изменить руками."
        case .unexpectedStatus(422): return "Сервер не принял план: одно из упражнений сегодня закрыто или в нём пустое поле."
        case .unexpectedStatus(502): return "AI ответил неудачно. Попробуйте ещё раз."
        case .unexpectedStatus(503): return "AI на сервере сейчас выключен. План можно составить самому."
        case .unexpectedStatus(404): return "На этот день плана нет."
        default: return error.userMessage
        }
    }
}

/// The plan as the person edits it. Text stays text until it is saved.
struct WorkoutDraft: Equatable {
    struct Line: Identifiable, Equatable {
        let id: UUID
        var name: String
        var pattern: WorkoutPattern
        var sets: Int
        var reps: String
        var weight: String
        var note: String?
    }

    static let setsRange = 1...10
    static let minutesRange = 10...180
    private static let defaultMinutes = 45
    private static let defaultSets = 3
    private static let defaultReps = "8-10"
    private static let defaultCardioReps = "20 мин"

    var title: String
    var minutes: Int
    var why: String
    var lines: [Line]

    init(plan: WorkoutPlanDTO?) {
        title = plan?.title ?? "Моя тренировка"
        minutes = min(max(plan?.minutes ?? Self.defaultMinutes, Self.minutesRange.lowerBound), Self.minutesRange.upperBound)
        why = plan?.why ?? ""
        lines = (plan?.exercises ?? []).map {
            Line(
                id: UUID(), name: $0.name, pattern: $0.pattern, sets: $0.sets, reps: $0.reps,
                weight: $0.weightKg.map(TrendText.number) ?? "", note: $0.note
            )
        }
    }

    mutating func add(_ movement: WorkoutMovementDTO) {
        let isTimed = movement.pattern == .run || movement.pattern == .cardio
        lines.append(Line(
            id: UUID(), name: movement.name, pattern: movement.pattern, sets: isTimed ? 1 : Self.defaultSets,
            reps: isTimed ? Self.defaultCardioReps : Self.defaultReps, weight: "", note: nil
        ))
    }

    /// Why the draft cannot be saved yet; nil when it can.
    var problem: String? {
        if title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return "Назовите тренировку" }
        if lines.isEmpty { return "Добавьте хотя бы одно упражнение" }
        if let line = lines.first(where: { $0.reps.trimmingCharacters(in: .whitespaces).isEmpty }) {
            return "\(WorkoutFormat.name(line.name)): сколько повторов?"
        }
        if let line = lines.first(where: { !$0.weight.trimmingCharacters(in: .whitespaces).isEmpty && Self.weight($0.weight) == nil }) {
            return "\(WorkoutFormat.name(line.name)): вес — это число"
        }
        return nil
    }

    var payload: WorkoutPlanWriteDTO {
        WorkoutPlanWriteDTO(
            title: title.trimmingCharacters(in: .whitespacesAndNewlines), minutes: minutes, why: why,
            exercises: lines.map {
                WorkoutExerciseWriteDTO(
                    name: $0.name, pattern: $0.pattern, sets: $0.sets, reps: $0.reps.trimmingCharacters(in: .whitespaces),
                    weightKg: Self.weight($0.weight), note: $0.note
                )
            }
        )
    }

    private static func weight(_ text: String) -> Double? {
        let value = Double(text.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: "."))
        return value.flatMap { $0.isFinite && $0 >= 0 ? $0 : nil }
    }
}
