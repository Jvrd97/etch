// [review:need-review] PHASE-03/327
// summary: one number per day and category out of `GET /table` — the first number field, else the time field in minutes, else how many boxes were ticked, else how many entries; a day without a record is nil, not zero; plus the words under a small chart
import Foundation

/// The table answer keyed by category and day, so many small charts read it without scanning it each time.
struct TrendTable {
    private var cells: [Int: [String: [TableCellDTO]]] = [:]

    init(_ table: TableResponseDTO) {
        for day in table.days {
            for cell in day.cells {
                cells[cell.categoryId, default: [:]][day.date, default: []].append(cell)
            }
        }
    }

    /// The last `days` days of the category, the oldest first and `today` last.
    func values(of category: CategoryDTO, today: String, days: Int) -> [Double?] {
        let byDate = cells[category.id] ?? [:]
        let measure = Measure(category)
        return (0..<days).map { index in
            let date = DayCalendar.day(today, plusDays: index - days + 1)
            return byDate[date].flatMap(measure.value(of:))
        }
    }

    /// What one day of a category is worth in one number.
    private enum Measure {
        case field(FieldDTO)
        case ticks(Set<Int>)
        case entries

        init(_ category: CategoryDTO) {
            let fields = category.fields.sorted { ($0.order, $0.id) < ($1.order, $1.id) }
            if let field = fields.first(where: { $0.fieldType == .number }) ?? CategoryChart.chartableFields(fields).first {
                self = .field(field)
            } else if case let ticks = CategoryChart.booleanFields(fields), !ticks.isEmpty {
                self = .ticks(Set(ticks.map(\.id)))
            } else {
                self = .entries
            }
        }

        func value(of cells: [TableCellDTO]) -> Double? {
            switch self {
            case .field(let field):
                let raw = cells.first { $0.fieldId == field.id }?.aggregatedValue
                return CategoryChart.parseCellValue(fieldType: field.fieldType, raw: raw)
            case .ticks(let ids):
                let done = cells.filter { ids.contains($0.fieldId) && $0.aggregatedValue == "true" }.count
                return done == 0 ? nil : Double(done)
            case .entries:
                let count = cells.map(\.entryCount).max() ?? 0
                return count == 0 ? nil : Double(count)
            }
        }
    }
}

enum TrendText {
    /// «18 из 30 дней · в среднем 2,1»; without a record the line says so.
    static func caption(_ values: [Double?], showsAverage: Bool) -> String {
        let filled = values.compactMap { $0 }
        guard !filled.isEmpty else { return "нет записей" }
        let days = "\(filled.count) из \(values.count) дней"
        guard showsAverage else { return days }
        return "\(days) · в среднем \(number(filled.reduce(0, +) / Double(filled.count)))"
    }

    /// One decimal at most, with the Russian comma: «2,1», «40».
    static func number(_ value: Double) -> String {
        let rounded = (value * 10).rounded() / 10
        if rounded == rounded.rounded() { return String(Int(rounded)) }
        return String(format: "%.1f", rounded).replacingOccurrences(of: ".", with: ",")
    }
}
