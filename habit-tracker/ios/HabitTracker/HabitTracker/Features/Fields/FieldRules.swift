// [review:need-review] PHASE-03/335, PHASE-03/333
// summary: which field of a habit «Сорвался» writes to and what follows from it — a port of `relapse_field` and `_can_say_no` of the server's `crud/streak.py`: that field is not deleted, a new number or tick does not take its place, and a habit of texts only is not offered a kind that would turn its past relapses into clean days; plus the values a deleted field takes out of a record
import Foundation

enum FieldRules {
    /// Every kind a field can be created as, in the order they are offered.
    static let kinds: [FieldTypeDTO] = [.number, .text, .select, .boolean, .duration, .time, .date]
    /// The kinds by which a record can say «не было».
    private static let sayNo: Set<FieldTypeDTO> = [.boolean, .number, .duration]

    static func canSayNo(_ type: FieldTypeDTO) -> Bool { sayNo.contains(type) }

    static func title(of type: FieldTypeDTO) -> String {
        switch type {
        case .number: return "Число"
        case .text: return "Текст"
        case .select: return "Выбор из списка"
        case .boolean: return "Да или нет"
        case .duration: return "Сколько длилось"
        case .time: return "Время на часах"
        case .date: return "Дата"
        case .datetime: return "Дата и время"
        case .unknown(let raw): return raw
        }
    }

    /// The field a one-tap relapse is written to: the primary one when it is a box or a count, else the
    /// first box, else the first count; nil when the habit has neither, or is not an avoid one.
    static func relapseField(of category: CategoryDTO) -> FieldDTO? {
        guard category.isAvoid else { return nil }
        let fields = category.orderedFields
        if let primary = fields.first(where: { $0.id == category.primaryFieldId }),
           primary.fieldType == .boolean || primary.fieldType == .number {
            return primary
        }
        return fields.first { $0.fieldType == .boolean } ?? fields.first { $0.fieldType == .number }
    }

    /// Whether a record of an avoid habit says that it happened: one with no values does, one of a habit
    /// that can say «не было» needs a tick or an amount above zero.
    static func isRelapse(_ entry: EntryDTO, of category: CategoryDTO) -> Bool {
        isRelapse(entry.values, of: category)
    }

    static func isRelapse(_ values: [EntryValueDTO], of category: CategoryDTO) -> Bool {
        let kinds = Dictionary(category.fields.map { ($0.id, $0.fieldType) }, uniquingKeysWith: { first, _ in first })
        guard !values.isEmpty, kinds.values.contains(where: sayNo.contains) else { return true }
        return values.contains { value in
            switch kinds[value.fieldId] {
            case .boolean: return PlanFactLogic.isTrue(value.value ?? "")
            case .number, .duration: return (Double(value.value ?? "") ?? 0) > 0
            default: return false
            }
        }
    }

    /// The kinds a new field of the category may have.
    static func newKinds(for category: CategoryDTO) -> [FieldTypeDTO] {
        // Records of a habit without fields are empty, and an empty one is a relapse whatever is added.
        guard category.isAvoid, !category.fields.isEmpty,
              !category.fields.contains(where: { sayNo.contains($0.fieldType) }) else { return kinds }
        return kinds.filter { !sayNo.contains($0) }
    }

    /// The fields the category has lost.
    static func deleted(from old: CategoryDTO, to new: CategoryDTO) -> Set<Int> {
        Set(old.fields.map(\.id)).subtracting(new.fields.map(\.id))
    }
}

extension EntryDTO {
    /// The record without the values of deleted fields: the server has already dropped them, and a PATCH
    /// that brings one back fails.
    func dropping(_ fields: Set<Int>) -> EntryDTO {
        guard values.contains(where: { fields.contains($0.fieldId) }) else { return self }
        return EntryDTO(
            id: id, categoryId: categoryId, entryDate: entryDate, notes: notes,
            values: values.filter { !fields.contains($0.fieldId) }
        )
    }

    /// An unticked box is stored as an entry with «false»: it is not a done habit.
    var isFilled: Bool {
        values.isEmpty || values.contains { value in
            guard let raw = value.value?.trimmingCharacters(in: .whitespaces) else { return false }
            return !raw.isEmpty && raw != "false"
        }
    }
}
