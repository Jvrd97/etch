// [review:need-review] PHASE-03/335
// summary: the fields of one habit being edited — add, rename, reorder, remove; a removal says how many values go with it; the save reads the category again first, so what was added or changed meanwhile on another device is kept and a field created by a save whose answer was lost is not created twice, and sends the whole set in one request
import Foundation

/// What the editor asks the server: the category before and after, and the records that hold the values.
protocol FieldsEditorAPI {
    func fetchCategories() async throws -> [CategoryDTO]
    func updateCategory(id: Int, _ payload: CategoryUpdateDTO) async throws -> CategoryDTO
    func fetchEntries(categoryId: Int?) async throws -> [EntryDTO]
}

extension APIClient: FieldsEditorAPI {}

@MainActor
final class FieldsEditorViewModel: ObservableObject {
    /// One field on screen. `origin` is the field as the server holds it, nil for a new one.
    struct Row: Identifiable, Equatable {
        let id: UUID
        let origin: FieldDTO?
        var name: String
        var fieldType: FieldTypeDTO
        var isRequired: Bool
        var unit: String
        /// The answers of a list field, as typed: separated by commas or lines.
        var options: String
        /// An answer holds a comma («0,5 л»): only a line ends one.
        private let splitsByLine: Bool

        init(origin: FieldDTO) {
            id = UUID()
            self.origin = origin
            name = origin.name
            fieldType = origin.fieldType
            isRequired = origin.isRequired
            unit = origin.unit ?? ""
            let answers = FieldOptions.decode(origin.options)
            splitsByLine = answers.contains { $0.contains(",") }
            options = answers.joined(separator: splitsByLine ? "\n" : ", ")
        }

        init(kind: FieldTypeDTO) {
            id = UUID()
            origin = nil
            name = ""
            fieldType = kind
            isRequired = false
            unit = ""
            options = ""
            splitsByLine = false
        }

        fileprivate var answers: [String] {
            options.split(whereSeparator: { $0 == "\n" || $0 == "," && !splitsByLine }).map(FieldsEditorViewModel.trimmed).filter { !$0.isEmpty }
        }
    }

    static let notConfiguredMessage = "Укажите адрес сервера: «Ещё» → «Настройки»"
    static let saveFailedMessage = "Поля не сохранились"
    static let relapseFieldMessage = "По этому полю считаются срывы, его нельзя убрать."
    static let checklistNeedsBoxMessage = "В списке отметок нужно хотя бы одно поле «Да или нет»."
    static let goneMessage = "Этой привычки на сервере больше нет."

    let category: CategoryDTO
    @Published var rows: [Row]
    @Published private(set) var isSaving = false
    @Published var errorMessage: String?
    /// How many records hold a value of each field; nil until they are read or when the read fails.
    @Published private(set) var valueCounts: [Int: Int]?
    /// Clean days of an avoid habit that hold nothing but one field: without it they would read as relapses.
    private var cleanDaysLost: [Int: Int] = [:]

    private let apiProvider: () -> FieldsEditorAPI?
    private let changes: CategoryChanges

    init(category: CategoryDTO, apiProvider: @escaping () -> FieldsEditorAPI?, changes: CategoryChanges? = nil) {
        self.category = category
        self.apiProvider = apiProvider
        self.changes = changes ?? .shared
        rows = category.orderedFields.map(Row.init(origin:))
    }

    static func live(category: CategoryDTO) -> FieldsEditorViewModel {
        FieldsEditorViewModel(category: category, apiProvider: { APIClient.live() })
    }

    /// The kinds a new field may have; fewer for an avoid habit of texts only.
    var newKinds: [FieldTypeDTO] { FieldRules.newKinds(for: category) }

    /// Why some kinds are missing from the list.
    var newKindsNote: String? {
        newKinds.count == FieldRules.kinds.count ? nil
            : "Числа, «да или нет» и длительности здесь нет: с ними прошлые срывы стали бы чистыми днями."
    }

    var isChanged: Bool {
        rows.map(\.origin?.id) != category.orderedFields.map(\.id) || rows.contains { row in
            row.origin.map { Row(origin: $0) }.map { !Self.sameContent($0, row) } ?? true
        }
    }

    // MARK: Editing

    func add(_ kind: FieldTypeDTO) {
        errorMessage = nil
        rows.append(Row(kind: kind))
    }

    /// Why the row has to stay, or nil when it may go.
    func reasonToKeep(_ row: Row) -> String? {
        guard let origin = row.origin else { return nil }
        if FieldRules.relapseField(of: category)?.id == origin.id { return Self.relapseFieldMessage }
        // Without the last field that can say «не было» every clean day would read as a relapse.
        let isLastToSayNo = category.isAvoid && FieldRules.canSayNo(origin.fieldType)
            && !rows.contains { $0.id != row.id && $0.origin != nil && FieldRules.canSayNo($0.fieldType) }
        return isLastToSayNo ? Self.relapseFieldMessage : nil
    }

    /// What goes with the field: «Вместе с полем пропадут его значения: 37.»; nil when nothing does.
    func lossText(_ row: Row) -> String? {
        guard let origin = row.origin else { return nil }
        guard let valueCounts else { return "Вместе с полем пропадут все его значения." }
        let count = valueCounts[origin.id] ?? 0
        let turned = cleanDaysLost[origin.id] ?? 0
        let lines = [
            count == 0 ? nil : "Вместе с полем пропадут его значения: \(count).",
            turned == 0 ? nil : "Чистых дней станет срывами: \(turned).",
        ].compactMap { $0 }
        return lines.isEmpty ? nil : lines.joined(separator: " ")
    }

    func remove(_ row: Row) {
        guard reasonToKeep(row) == nil else {
            errorMessage = reasonToKeep(row)
            return
        }
        errorMessage = nil
        rows.removeAll { $0.id == row.id }
    }

    func move(from source: IndexSet, to destination: Int) {
        rows.move(fromOffsets: source, toOffset: destination)
    }

    // MARK: Server

    /// Counts the values before anybody deletes a field. A failure leaves the general words.
    func countValues() async {
        guard valueCounts == nil, let api = apiProvider(),
              let entries = try? await api.fetchEntries(categoryId: category.id) else { return }
        for entry in entries where category.isAvoid && !FieldRules.isRelapse(entry, of: category) {
            let fields = Set(entry.values.map(\.fieldId))
            if fields.count == 1, let only = fields.first { cleanDaysLost[only, default: 0] += 1 }
        }
        valueCounts = entries.reduce(into: [:]) { counts, entry in
            // A box is always stored, ticked or not: only a tick is something to lose.
            for value in entry.values where !(value.value ?? "").isEmpty && value.value != "false" {
                counts[value.fieldId, default: 0] += 1
            }
        }
    }

    /// The first thing that keeps the set from being saved.
    func problem() -> String? {
        for (index, row) in rows.enumerated() {
            if Self.trimmed(row.name).isEmpty { return "Назовите поле \(index + 1)." }
            if row.fieldType == .select, row.answers.isEmpty {
                return "Полю «\(Self.trimmed(row.name))» нужен хотя бы один вариант."
            }
        }
        var seen: Set<String> = []
        for row in rows where !seen.insert(Self.key(row.name)).inserted {
            return "Поле «\(Self.trimmed(row.name))» уже есть."
        }
        if category.isChecklist, !rows.contains(where: { $0.fieldType == .boolean }) {
            return Self.checklistNeedsBoxMessage
        }
        return nil
    }

    /// Saves the set and tells the open screens. True when the server took it.
    func save() async -> Bool {
        errorMessage = problem()
        guard errorMessage == nil, !isSaving else { return false }
        guard let api = apiProvider() else {
            errorMessage = Self.notConfiguredMessage
            return false
        }
        isSaving = true
        defer { isSaving = false }
        do {
            // The set replaces the server's one, and a field missing from it is deleted with its values:
            // one added elsewhere since the editor opened must be in it.
            guard let current = try await api.fetchCategories().first(where: { $0.id == category.id }) else {
                errorMessage = Self.goneMessage
                return false
            }
            let saved = try await api.updateCategory(id: category.id, payload(over: current))
            changes.announce(saved)
            return true
        } catch let error as APIClientError {
            errorMessage = "\(Self.saveFailedMessage): \(error.userMessage)"
        } catch {
            errorMessage = Self.saveFailedMessage
        }
        return false
    }

    private func payload(over current: CategoryDTO) -> CategoryUpdateDTO {
        let known = Set(category.fields.map(\.id))
        let currentByID = Dictionary(current.fields.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var added = current.orderedFields.filter { !known.contains($0.id) }
        var fields: [FieldUpsertDTO] = []
        for row in rows {
            var held = row.origin.flatMap { currentByID[$0.id] }
            // The save before this one created the field and its answer was lost: this is that field.
            if row.origin == nil,
               let index = added.firstIndex(where: { $0.fieldType == row.fieldType && Self.key($0.name) == Self.key(row.name) }) {
                held = added.remove(at: index)
            }
            // Deleted elsewhere: sent with its old id it would come back as an empty field.
            if let origin = row.origin, held == nil, Self.sameContent(Row(origin: origin), row) { continue }
            fields.append(Self.upsert(row, over: held, order: fields.count))
        }
        for field in added {
            fields.append(FieldUpsertDTO(
                id: field.id, name: field.name, fieldType: field.fieldType, isRequired: field.isRequired,
                defaultValue: field.defaultValue, options: field.options, order: fields.count,
                unit: field.unit, quickSteps: field.quickSteps
            ))
        }
        return CategoryUpdateDTO(
            name: nil, color: nil, icon: nil, displayMode: nil, fields: fields,
            primaryFieldId: pinnedRelapseField(of: current, after: fields)
        )
    }

    /// «Сорвался» keeps writing where it wrote: when a new box or another order would take its place, the
    /// field is made the primary one. Nil when the server picks it anyway.
    private func pinnedRelapseField(of current: CategoryDTO, after fields: [FieldUpsertDTO]) -> Int? {
        guard let field = FieldRules.relapseField(of: current) else { return nil }
        let next = CategoryDTO(
            id: current.id, name: current.name, icon: nil, color: nil, displayMode: current.displayMode,
            streakMode: current.streakMode, isActive: true,
            fields: fields.enumerated().map { index, item in
                FieldDTO(
                    id: item.id ?? -(index + 1), name: item.name, fieldType: item.fieldType, isRequired: false,
                    defaultValue: nil, options: nil, order: item.order
                )
            },
            primaryFieldId: current.primaryFieldId
        )
        return FieldRules.relapseField(of: next)?.id == field.id ? nil : field.id
    }

    /// The row as it is sent. What was not touched here goes as the server holds it now, not as it was when
    /// the editor opened.
    private static func upsert(_ row: Row, over held: FieldDTO?, order: Int) -> FieldUpsertDTO {
        let opened = row.origin.map(Row.init(origin:))
        let base = held ?? row.origin
        let unit = trimmed(row.unit)
        return FieldUpsertDTO(
            id: base?.id,
            name: opened?.name == row.name ? base?.name ?? row.name : trimmed(row.name),
            fieldType: row.fieldType,
            isRequired: opened?.isRequired == row.isRequired ? base?.isRequired ?? row.isRequired : row.isRequired,
            defaultValue: base?.defaultValue,
            options: opened?.options == row.options ? base?.options : encoded(row),
            order: order,
            unit: opened?.unit == row.unit ? base?.unit : unit.isEmpty ? nil : unit,
            quickSteps: base?.quickSteps
        )
    }

    /// A comma list, the form every client reads; JSON only for answers that hold a comma themselves.
    private static func encoded(_ row: Row) -> String? {
        guard row.fieldType == .select else { return row.origin?.options }
        guard row.answers.contains(where: { $0.contains(",") }) else { return row.answers.joined(separator: ",") }
        return (try? JSONEncoder().encode(row.answers)).flatMap { String(data: $0, encoding: .utf8) }
    }

    private static func sameContent(_ lhs: Row, _ rhs: Row) -> Bool {
        lhs.name == rhs.name && lhs.fieldType == rhs.fieldType && lhs.isRequired == rhs.isRequired
            && lhs.unit == rhs.unit && lhs.options == rhs.options
    }

    fileprivate nonisolated static func trimmed(_ text: some StringProtocol) -> String {
        text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func key(_ name: String) -> String {
        trimmed(name).folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
    }
}
