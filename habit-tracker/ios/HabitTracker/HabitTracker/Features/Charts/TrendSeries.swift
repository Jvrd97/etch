// [review:need-review] PHASE-03/327
// summary: one number per day and category out of `GET /table` — the first number field, else the time field in minutes, else how many boxes were ticked, else how many entries; a day without a record is nil, not zero; plus the words under a small chart
// [review:need-review] PHASE-03/336
// summary: PHASE-03/336 — a day of the table can be replaced by cells computed on the phone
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

    /// The same table with one day replaced for every category.
    func replacing(_ date: String, with dayCells: [TableCellDTO]) -> TrendTable {
        var copy = self
        for id in copy.cells.keys { copy.cells[id]?[date] = nil }
        for cell in dayCells { copy.cells[cell.categoryId, default: [:]][date, default: []].append(cell) }
        return copy
    }

    /// The last `days` days of the category, the oldest first and `today` last.
    func values(of category: CategoryDTO, today: String, days: Int) -> [Double?] {
        values(of: category, on: Self.dates(until: today, count: days))
    }

    /// One value per date. Many cards of one screen share the dates instead of each counting them again.
    func values(of category: CategoryDTO, on dates: [String]) -> [Double?] {
        let byDate = cells[category.id] ?? [:]
        let measure = Measure(category)
        return dates.map { byDate[$0].flatMap(measure.value(of:)) }
    }

    /// The average of a day in words: ticks and times of day have none worth saying.
    static func average(of category: CategoryDTO) -> TrendText.Average {
        guard case .field(let field) = Measure(category), CategoryChart.kind(of: field.fieldType)?.addsUp == true else { return .none }
        return field.fieldType == .duration ? .minutes : .number
    }

    /// The last `count` days, the oldest first and `today` last.
    static func dates(until today: String, count: Int) -> [String] {
        (0..<count).map { DayCalendar.day(today, plusDays: $0 - count + 1) }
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
    /// How the average of the days is said, if at all.
    enum Average: Equatable {
        case none
        case number
        case minutes
    }

    /// «18 из 30 дней · в среднем 2,1»; without a record the line says so.
    static func caption(_ values: [Double?], average: Average) -> String {
        let filled = values.compactMap { $0 }
        guard !filled.isEmpty else { return "нет записей" }
        let days = "\(filled.count) из \(values.count) дней"
        let mean = filled.reduce(0, +) / Double(filled.count)
        switch average {
        case .none: return days
        case .number: return "\(days) · в среднем \(number(mean))"
        case .minutes: return "\(days) · в среднем \(duration(minutes: mean))"
        }
    }

    /// «2 мин 12 с» as a record says it; from an hour on the seconds of an average are noise.
    static func duration(minutes: Double) -> String {
        FieldInputValue.durationText((minutes < 60 ? minutes : minutes.rounded()) * 60)
    }

    /// One decimal at most, with the Russian comma: «2,1», «40».
    static func number(_ value: Double) -> String {
        let rounded = (value * 10).rounded() / 10
        if rounded == rounded.rounded() { return String(Int(rounded)) }
        return String(format: "%.1f", rounded).replacingOccurrences(of: ".", with: ",")
    }
}
