// [review:need-review] PHASE-03/333
// summary: marking several days of one habit at once — the days chosen on the calendar, each with its own answers to the habit's fields and a note; a day already marked opens with what it holds and is changed in place; the days are written from the oldest, a save cut short goes on from the day it stopped at without a second record, and no detail turns a relapse into a clean day
import Combine
import Foundation

/// What the sheet asks the server.
protocol MarkDaysAPI {
    func fetchEntries(categoryId: Int?) async throws -> [EntryDTO]
    /// Names the server's today, which starts later than the calendar's.
    func fetchRelapseHistory(categoryId: Int) async throws -> RelapseHistoryDTO
    func recordRelapse(categoryId: Int, entryDate: String?, idempotencyKey: String) async throws -> RelapseRecordedDTO
    func createEntry(_ entry: EntryCreateDTO, idempotencyKey: String?) async throws -> EntryDTO
    func upsertChecklistEntry(_ payload: ChecklistUpsertDTO) async throws -> EntryDTO
    func updateEntry(id: Int, _ payload: EntryUpdateDTO) async throws -> EntryDTO
    func deleteEntry(id: Int) async throws
}

extension APIClient: MarkDaysAPI {}

@MainActor
final class MarkDaysViewModel: ObservableObject {
    enum LoadState: Equatable {
        case loading
        case loaded
        case failure(String)
    }

    /// One chosen day as it is being filled.
    struct Draft: Equatable {
        /// The record the day already holds; nil for a day not marked yet.
        var entry: EntryDTO?
        var values: [Int: String]
        var notes: String

        /// Something was typed that the record does not hold.
        func differs(from entry: EntryDTO) -> Bool {
            let stored = Dictionary(entry.values.map { ($0.fieldId, $0.value ?? "") }, uniquingKeysWith: { _, last in last })
            return notes.trimmed != (entry.notes ?? "").trimmed
                || values.contains { $0.value.trimmed != (stored[$0.key] ?? "").trimmed }
        }
    }

    static let saveFailedMessage = "Не удалось сохранить"
    static let deleteFailedMessage = "Не удалось снять отметку"
    /// How many earlier answers a text field offers.
    static let suggestionsShown = 6

    @Published private(set) var state: LoadState = .loading
    /// Replaced when its fields are edited from the sheet: a new question appears in every chosen day.
    @Published private(set) var category: CategoryDTO
    @Published private(set) var drafts: [String: Draft] = [:]
    @Published private(set) var isSaving = false
    @Published var errorMessage: String?
    /// True once the server took anything: the screen under the sheet has to read again.
    var hasWritten: Bool { writes > 0 }
    private var writes = 0

    /// The last day that can be marked: the calendar's, and for an avoid habit the server's — at one in the
    /// morning that is still yesterday, and a relapse of a later day is refused.
    @Published private(set) var today: String
    @Published private var history: [EntryDTO] = [] {
        didSet { readHistory() }
    }
    /// The records of each day that a mark stands for, the newest first.
    private var marks: [String: [EntryDTO]] = [:]
    private var earlierAnswers: [Int: [String]] = [:]
    private var preselected: Set<String>
    /// One Idempotency-Key per day for the life of the sheet: a day chosen again after a lost answer is the
    /// same request.
    private var keys: [String: String] = [:]
    private let apiProvider: () -> MarkDaysAPI?
    private let changes: CategoryChanges
    private var subscription: AnyCancellable?

    init(
        category: CategoryDTO, days: Set<String> = [], today: String = DeviceDay.today(),
        apiProvider: @escaping () -> MarkDaysAPI?, changes: CategoryChanges? = nil
    ) {
        self.category = category
        self.today = today
        self.apiProvider = apiProvider
        self.changes = changes ?? .shared
        preselected = days
        subscription = self.changes.changed
            .filter { $0.id == category.id }
            .sink { [weak self] changed in
                MainActor.assumeIsolated { self?.adopt(changed) }
            }
    }

    /// A new question appears in every chosen day; a deleted one leaves the records and what was typed for it.
    private func adopt(_ changed: CategoryDTO) {
        let gone = FieldRules.deleted(from: category, to: changed)
        category = changed
        drafts = drafts.mapValues { draft in
            Draft(entry: draft.entry?.dropping(gone), values: draft.values.filter { !gone.contains($0.key) }, notes: draft.notes)
        }
        history = history.map { $0.dropping(gone) }
    }

    static func live(category: CategoryDTO, days: Set<String> = []) -> MarkDaysViewModel {
        MarkDaysViewModel(category: category, days: days, apiProvider: { APIClient.live() })
    }

    // MARK: What is on screen

    /// The chosen days, the oldest first.
    var days: [String] { drafts.keys.sorted() }

    /// Days that hold a mark, chosen or not. A record with nothing but an unticked box is none.
    var markedDays: Set<String> {
        Set(marks.filter { category.isAvoid || $0.value.contains { $0.isFilled || !($0.notes ?? "").trimmed.isEmpty } }.keys)
    }

    /// The questions of a day. The box «Сорвался» ticks is not one: a chosen day answers it.
    var questions: [FieldDTO] {
        let ticked = FieldRules.relapseField(of: category).flatMap { $0.fieldType == .boolean ? $0.id : nil }
        return category.orderedFields.filter { $0.id != ticked }
    }

    var newDays: [String] { days.filter { drafts[$0]?.entry == nil } }

    private var changedDays: [String] {
        days.filter { day in drafts[day].flatMap { draft in draft.entry.map(draft.differs) } ?? false }
    }

    var isDirty: Bool { !newDays.isEmpty || !changedDays.isEmpty }

    var canSave: Bool { isDirty && !isSaving && days.allSatisfy { problem(on: $0) == nil } }

    /// «Отметить 3 дня», or «Сохранить» when only marked days change.
    var saveTitle: String {
        newDays.isEmpty ? "Сохранить" : "Отметить \(RelapseAnalysis.formatDayCount(newDays.count))"
    }

    /// Records of the day beside the one its card edits.
    func otherRecords(on day: String) -> Int { max(0, (marks[day]?.count ?? 0) - 1) }

    /// What keeps the day from being saved, or nil.
    func problem(on day: String) -> String? {
        guard let draft = drafts[day] else { return nil }
        for field in category.fields where !FieldInputValue.isValid(draft.values[field.id] ?? "", type: field.fieldType) {
            return "Проверьте «\(field.name)»."
        }
        if category.isAvoid { return cleanDayProblem(draft) }
        let empty = questions.filter { $0.isRequired && (draft.values[$0.id] ?? "").trimmed.isEmpty }
        if !empty.isEmpty { return "Заполните: " + empty.map(\.name).joined(separator: ", ") }
        let hasAnswer = category.fields.contains { field in
            let value = (draft.values[field.id] ?? "").trimmed
            return !value.isEmpty && !(field.fieldType == .boolean && value == Self.unticked)
        }
        return category.fields.isEmpty || hasAnswer || !draft.notes.trimmed.isEmpty ? nil : "Заполните хотя бы одно поле."
    }

    /// What would leave the day clean although it is being marked as a relapse.
    private func cleanDayProblem(_ draft: Draft) -> String? {
        if let field = FieldRules.relapseField(of: category) {
            guard field.fieldType == .number, let amount = Double((draft.values[field.id] ?? "").trimmed), amount <= 0 else { return nil }
            return "«\(field.name)» — больше нуля, иначе день останется чистым."
        }
        // Only a duration can say it happened, and no tap can guess how long it lasted.
        guard let field = category.orderedFields.first(where: { FieldRules.canSayNo($0.fieldType) }),
              let values = merged(draft, over: draft.entry), !FieldRules.isRelapse(values, of: category) else { return nil }
        return "Укажите «\(field.name)»: без этого день останется чистым."
    }

    /// Earlier answers of a text field, the most frequent first: «пиво» is typed once.
    func suggestions(for field: FieldDTO) -> [String] { earlierAnswers[field.id] ?? [] }

    private static func answers(for field: FieldDTO, in history: [EntryDTO]) -> [String] {
        var seen: [String: (text: String, count: Int, last: String)] = [:]
        for entry in history {
            for value in entry.values where value.fieldId == field.id {
                let text = (value.value ?? "").trimmed
                guard !text.isEmpty else { continue }
                let known = seen[text.lowercased()]
                let isNewer = entry.entryDate >= known?.last ?? ""
                seen[text.lowercased()] = (
                    isNewer ? text : known?.text ?? text, (known?.count ?? 0) + 1, max(entry.entryDate, known?.last ?? "")
                )
            }
        }
        return seen.values.sorted { ($0.count, $0.last, $1.text) > ($1.count, $1.last, $0.text) }
            .prefix(suggestionsShown).map(\.text)
    }

    // MARK: Editing

    /// A tap on the calendar: chooses the day, or lets it go together with what was typed for it.
    func toggle(_ day: String) {
        guard day <= today, !isSaving else { return }
        errorMessage = nil
        if drafts[day] != nil {
            drafts[day] = nil
        } else {
            drafts[day] = draft(for: day)
        }
    }

    func setValue(_ value: String, field: Int, on day: String) {
        guard !isSaving else { return }
        drafts[day]?.values[field] = value
    }

    func setNotes(_ notes: String, on day: String) {
        guard !isSaving else { return }
        drafts[day]?.notes = notes
    }

    /// Copies the answers of one day to the other chosen ones, only into what is still empty there.
    func copyToOthers(from day: String) {
        guard let source = drafts[day], !isSaving else { return }
        for other in days where other != day {
            guard var draft = drafts[other] else { continue }
            for field in questions where (draft.values[field.id] ?? "").trimmed.isEmpty || isUntouchedBox(field, draft) {
                draft.values[field.id] = source.values[field.id]
            }
            if draft.notes.trimmed.isEmpty { draft.notes = source.notes }
            drafts[other] = draft
        }
    }

    /// The day has something to copy and another chosen day to copy it to.
    func canCopy(from day: String) -> Bool {
        guard drafts.count > 1, let draft = drafts[day] else { return false }
        return !draft.notes.trimmed.isEmpty
            || questions.contains { !["", Self.unticked].contains((draft.values[$0.id] ?? "").trimmed) }
    }

    // MARK: Server

    /// The records come first: without them a marked day would be marked a second time.
    func load() async {
        guard let api = apiProvider() else {
            state = .failure(TodayViewModel.notConfiguredMessage)
            return
        }
        state = .loading
        do {
            async let records = api.fetchEntries(categoryId: category.id)
            if category.isAvoid { today = try await api.fetchRelapseHistory(categoryId: category.id).today }
            history = try await records
            state = .loaded
            for day in preselected where drafts[day] == nil && day <= today { drafts[day] = draft(for: day) }
            preselected = []
        } catch let error as APIClientError {
            state = .failure(error.userMessage)
        } catch {
            state = .failure("Что-то пошло не так")
        }
    }

    /// Writes the chosen days one by one, the oldest first. A failure stops there: the days before it are
    /// saved and gone from the choice, the rest stay as typed. True when every day is saved.
    func save() async -> Bool {
        guard canSave else { return false }
        guard let api = apiProvider() else {
            errorMessage = TodayViewModel.notConfiguredMessage
            return false
        }
        let writesBefore = writes
        isSaving = true
        errorMessage = nil
        defer { finishWriting(since: writesBefore) }
        for day in days {
            do {
                try await write(day, api: api)
                drafts[day] = nil
            } catch {
                let reason = (error as? APIClientError)?.userMessage
                errorMessage = "\(Self.saveFailedMessage) \(ValueText.day(day, today: today))"
                    + (reason.map { ": \($0)" } ?? "")
                return false
            }
        }
        return true
    }

    /// Takes the mark off a day: every record that marks it is deleted.
    func unmark(_ day: String) async {
        guard let api = apiProvider(), !isSaving else { return }
        let writesBefore = writes
        isSaving = true
        errorMessage = nil
        defer { finishWriting(since: writesBefore) }
        for entry in marks[day] ?? [] {
            do {
                try await api.deleteEntry(id: entry.id)
            } catch APIClientError.unexpectedStatus(404) {
                // Deleted elsewhere already: the day is as asked.
            } catch {
                let reason = (error as? APIClientError)?.userMessage
                errorMessage = Self.deleteFailedMessage + (reason.map { ": \($0)" } ?? "")
                return
            }
            writes += 1
            history.removeAll { $0.id == entry.id }
            // The card must not go on editing a record that is gone.
            if drafts[day] != nil { drafts[day] = draft(for: day) }
        }
        // A new mark of the day is a new request.
        keys[day] = nil
        drafts[day] = nil
    }

    private func finishWriting(since writesBefore: Int) {
        isSaving = false
        if writes > writesBefore { changes.announceRecords(of: category.id) }
    }

    private func write(_ day: String, api: MarkDaysAPI) async throws {
        guard var draft = drafts[day] else { return }
        let entry: EntryDTO
        if let held = draft.entry {
            entry = held
        } else {
            entry = try await create(day, draft: draft, api: api)
            // From here on a retry only adds the details.
            draft.entry = entry
            drafts[day] = draft
            remember(entry)
        }
        guard draft.differs(from: entry) else { return }
        let notes = draft.notes.trimmed
        let updated = try await api.updateEntry(id: entry.id, EntryUpdateDTO(
            entryDate: nil,
            // A nil note is "leave it" to PATCH; an emptied note is cleared with an empty one.
            notes: notes.isEmpty && (entry.notes ?? "").isEmpty ? nil : notes,
            values: merged(draft, over: entry)
        ))
        remember(updated)
    }

    private func create(_ day: String, draft: Draft, api: MarkDaysAPI) async throws -> EntryDTO {
        let key = keys[day] ?? UUID().uuidString
        keys[day] = key
        if category.isAvoid {
            // The server decides what a relapse writes. The day is always named: its own today moves at night.
            return try await api.recordRelapse(categoryId: category.id, entryDate: day, idempotencyKey: key).entry
        }
        if category.isChecklist {
            let boxes = category.fields.filter { $0.fieldType == .boolean }
            return try await api.upsertChecklistEntry(ChecklistUpsertDTO(
                categoryId: category.id, entryDate: day,
                values: Dictionary(uniqueKeysWithValues: boxes.map {
                    (String($0.id), PlanFactLogic.isTrue(draft.values[$0.id] ?? ""))
                })
            ))
        }
        let notes = draft.notes.trimmed
        return try await api.createEntry(EntryCreateDTO(
            categoryId: category.id, entryDate: day, notes: notes.isEmpty ? nil : notes,
            values: TodayViewModel.editedValues(draft.values, original: [], fields: category.fields) ?? []
        ), idempotencyKey: key)
    }

    /// PATCH replaces the whole list, so what the record holds goes back with the typed values. The amount
    /// that makes the day a relapse is changed, never emptied; a record that had none gets the mark of a tap,
    /// or its details alone would make the day a clean one.
    private func merged(_ draft: Draft, over entry: EntryDTO?) -> [EntryValueDTO]? {
        var typed = draft.values
        let mark = FieldRules.relapseField(of: category)
        if let mark, (typed[mark.id] ?? "").trimmed.isEmpty { typed[mark.id] = nil }
        guard var values = TodayViewModel.editedValues(typed, original: entry?.values ?? [], fields: category.fields) else { return nil }
        if let mark, !FieldRules.isRelapse(values, of: category) {
            values.removeAll { $0.fieldId == mark.id }
            values.append(EntryValueDTO(fieldId: mark.id, value: mark.fieldType == .boolean ? "true" : "1"))
        }
        return values
    }

    // MARK: Records

    /// Sorts the records once per change of them, not once per card and letter typed.
    private func readHistory() {
        marks = Dictionary(grouping: history.filter { !category.isAvoid || FieldRules.isRelapse($0, of: category) }, by: \.entryDate)
            .mapValues { $0.sorted { $0.id > $1.id } }
        earlierAnswers = Dictionary(uniqueKeysWithValues: category.fields.filter { $0.fieldType == .text }.map {
            ($0.id, Self.answers(for: $0, in: history))
        })
    }

    private func remember(_ entry: EntryDTO) {
        writes += 1
        history = history.filter { $0.id != entry.id } + [entry]
    }

    private func draft(for day: String) -> Draft {
        if let entry = marks[day]?.first {
            let known = Set(category.fields.map(\.id))
            let values = entry.values.filter { known.contains($0.fieldId) }.map { ($0.fieldId, $0.value ?? "") }
            return Draft(entry: entry, values: Dictionary(values, uniquingKeysWith: { _, last in last }), notes: entry.notes ?? "")
        }
        // A relapse starts empty: the server writes the mark, the rest is up to the person.
        guard !category.isAvoid else { return Draft(entry: nil, values: [:], notes: "") }
        guard case .check(let box) = TodayQuickAdd.plan(for: category) else {
            return Draft(entry: nil, values: TodayQuickAdd.defaultValues(for: category, except: 0), notes: "")
        }
        var values = TodayQuickAdd.defaultValues(for: category, except: box)
        values[box] = "true"
        return Draft(entry: nil, values: values, notes: "")
    }

    private static let unticked = "false"

    private func isUntouchedBox(_ field: FieldDTO, _ draft: Draft) -> Bool {
        field.fieldType == .boolean && draft.entry == nil && draft.values[field.id] == Self.unticked
    }
}

private extension String {
    var trimmed: String { trimmingCharacters(in: .whitespacesAndNewlines) }
}
