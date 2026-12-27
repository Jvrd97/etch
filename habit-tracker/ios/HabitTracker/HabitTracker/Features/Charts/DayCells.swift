// [review:need-review] PHASE-03/336
// summary: the table cells of one day computed on the phone from the day's records, by the server's rule (`crud/table.py`): numbers and durations add up, a box is ticked when any record ticks it, everything else keeps the last value — so a chart shows a new record before the server is asked
import Foundation

enum DayCells {
    /// Cells of the records given, one per category and field. Every record must be of the same day.
    /// `fields` holds the fields of the categories; a value of an unknown field is left out.
    static func cells(of entries: [EntryDTO], fields: [Int: FieldDTO]) -> [TableCellDTO] {
        struct Key: Hashable { let category: Int, field: Int }
        var order: [Key] = []
        var values: [Key: [String?]] = [:]
        for entry in entries.sorted(by: recordedEarlier) {
            for value in entry.values where fields[value.fieldId] != nil {
                let key = Key(category: entry.categoryId, field: value.fieldId)
                if values[key] == nil { order.append(key) }
                values[key, default: []].append(value.value)
            }
        }
        return order.map { key in
            let raw = values[key] ?? []
            return TableCellDTO(
                categoryId: key.category, fieldId: key.field,
                aggregatedValue: aggregate(raw, type: fields[key.field]?.fieldType ?? .text), entryCount: raw.count
            )
        }
    }

    /// The days with the one of `date` replaced by the cells of its records; a day the table did not have
    /// is put in its place.
    static func replacing(_ date: String, in days: [TableDayDTO], with cells: [TableCellDTO]) -> [TableDayDTO] {
        var result = days
        if let index = result.firstIndex(where: { $0.date == date }) {
            result[index] = TableDayDTO(date: date, cells: cells)
        } else {
            let index = result.firstIndex { $0.date > date } ?? result.endIndex
            result.insert(TableDayDTO(date: date, cells: cells), at: index)
        }
        return result
    }

    /// The order of recording: server ids grow, and the rows still waiting on the phone (-1, -2, …) come after them.
    private static func recordedEarlier(_ lhs: EntryDTO, _ rhs: EntryDTO) -> Bool {
        lhs.isPending == rhs.isPending ? abs(lhs.id) < abs(rhs.id) : rhs.isPending
    }

    private static func aggregate(_ raw: [String?], type: FieldTypeDTO) -> String? {
        let filled = raw.compactMap { $0 }.filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
        switch type {
        case .number, .duration:
            let numbers = filled.compactMap(Double.init).filter(\.isFinite)
            return numbers.isEmpty ? nil : TodayQuickAdd.formatAmount(numbers.reduce(0, +))
        case .boolean:
            return filled.contains(where: PlanFactLogic.isTrue) ? "true" : "false"
        case .text, .date, .datetime, .time, .select, .unknown:
            return filled.last
        }
    }
}
