// [review:need-review] PHASE-01/36-ios-category-charts
// [review:need-review] PHASE-03/327 — period and mode labels in Russian
// [review:need-review] PHASE-03/332, PHASE-03/336
// summary: PHASE-03/332 — a category has metrics (each number, each kind of time, the ticks) and shows one at a time, so a tick field no longer hides the numbers; a duration is charted in minutes; PHASE-03/336 — a day of the table can be replaced by the records on the phone
// summary: pure category-chart helpers (parity with web chart-data/chart-utils) — series/axes/units, cell parsing, per-day points, period slicing, cumulative folding, checklist "X of N" bars, per-field streaks
import Foundation

/// Which slice of history the chart shows.
enum ChartPeriod: String, CaseIterable, Identifiable {
    case sevenDays
    case thirtyDays
    case ninetyDays
    case all

    var id: String { rawValue }

    /// Short label for the period picker.
    var label: String {
        switch self {
        case .sevenDays: return "7 дней"
        case .thirtyDays: return "30 дней"
        case .ninetyDays: return "90 дней"
        case .all: return "Всё"
        }
    }

    /// Number of trailing days the period keeps; `nil` means "everything".
    var days: Int? {
        switch self {
        case .sevenDays: return 7
        case .thirtyDays: return 30
        case .ninetyDays: return 90
        case .all: return nil
        }
    }
}

/// Per day vs. running-total rendering of the line chart.
enum ChartMode: String, CaseIterable, Identifiable {
    case perDay
    case cumulative

    var id: String { rawValue }

    var label: String {
        switch self {
        case .perDay: return "По дням"
        case .cumulative: return "Нарастающим"
        }
    }
}

/// What a chartable field measures: how its axis is worded and whether its days add up.
enum ChartValueKind: Equatable {
    /// A plain number.
    case amount
    /// Time spent, in minutes.
    case minutes
    /// A time of day, in minutes since midnight: two of them have no sum.
    case clock

    var addsUp: Bool { self != .clock }

    /// «40», «45 мин», «07:30».
    func label(_ value: Double) -> String {
        switch self {
        case .amount:
            return ValueText.number(value)
        case .minutes:
            return "\(ValueText.number(value)) мин"
        case .clock:
            let total = max(0, Int(value.rounded()))
            return String(format: "%02d:%02d", total / 60, total % 60)
        }
    }
}

/// One thing the chart of a category can show. They are shown one at a time: a number and a tick have no
/// common scale.
enum ChartMetric: Identifiable, Equatable {
    case field(ChartSeries)
    /// How many of the category's boxes were ticked, out of `total`.
    case marks(title: String, total: Int)

    var id: String {
        switch self {
        case .field(let series): return "field-\(series.fieldId)"
        case .marks: return "marks"
        }
    }

    var title: String {
        switch self {
        case .field(let series): return series.name
        case .marks(let title, _): return title
        }
    }
}

/// Which Y axis a series is drawn against (two axes max, per web #20).
enum ChartAxis: Equatable {
    case left
    case right
}

/// One plotted line: a chartable field with its unit, axis, and color.
struct ChartSeries: Identifiable, Equatable {
    let fieldId: Int
    let name: String
    let unit: String
    let axis: ChartAxis
    let colorHex: String
    var kind: ChartValueKind = .amount

    var id: Int { fieldId }
}

/// One day's plottable values, keyed by field id. A present key whose value is
/// `nil` is a gap in that line (missing cell); the key is always present for
/// every plottable field so lines stay aligned across days.
struct ChartPoint: Equatable {
    let date: String
    var values: [Int: Double?]
}

/// One bar of a checklist category's "X out of N" chart.
struct ChecklistBarPoint: Identifiable, Equatable {
    let date: String
    let done: Int

    var id: String { date }
}

/// Pure, side-effect-free helpers that turn a `GET /table` response into the
/// series/points/bars the category chart draws. Kept UI-free so the whole
/// mapping is unit-tested in parity with the web implementation.
enum CategoryChart {
    /// Dark-surface categorical palette in the Lime Tech idiom; validated for
    /// distinctness against the near-black chart surface.
    static let seriesColors: [String] = [
        "#B8FF36", // lime
        "#60A5FA", // info blue
        "#FACC15", // warning amber
        "#69E76A", // green
    ]

    private static let timeUnit = "мин"
    private static let marksTitle = "Отметки"
    private static let minutesPerHour = 60.0
    private static let secondsPerMinute = 60.0
    private static let trueValue = "true"
    /// Backend caps `GET /table` at 366 days; fetch a year and slice client-side.
    static let maxChartDays = 365

    // MARK: - Line series

    /// What the field measures on a chart, or nil for a field with nothing to plot as a line.
    static func kind(of type: FieldTypeDTO) -> ChartValueKind? {
        switch type {
        case .number: return .amount
        case .duration: return .minutes
        case .time: return .clock
        case .text, .boolean, .date, .datetime, .select, .unknown: return nil
        }
    }

    /// Fields that can be plotted as lines (a number, time spent, a time of day), in field order.
    static func chartableFields(_ fields: [FieldDTO]) -> [FieldDTO] {
        fields
            .filter { kind(of: $0.fieldType) != nil }
            .sorted { ($0.order, $0.id) < ($1.order, $1.id) }
    }

    /// Boolean fields of a checklist category, in field order.
    static func booleanFields(_ fields: [FieldDTO]) -> [FieldDTO] {
        fields
            .filter { $0.fieldType == .boolean }
            .sorted { ($0.order, $0.id) < ($1.order, $1.id) }
    }

    /// Everything the chart of a category can show: its lines in field order, then its ticks. A checklist
    /// is a list of boxes first, so its ticks lead.
    static func metrics(of category: CategoryDTO) -> [ChartMetric] {
        let lines = buildSeries(category.fields).map(ChartMetric.field)
        let boxes = booleanFields(category.fields)
        guard !boxes.isEmpty else { return lines }
        let marks = ChartMetric.marks(title: boxes.count == 1 ? boxes[0].name : marksTitle, total: boxes.count)
        return category.isChecklist ? [marks] + lines : lines + [marks]
    }

    /// The metric to open with: the first one with something recorded, else the first.
    static func firstMetric(
        of metrics: [ChartMetric], days: [TableDayDTO], category: CategoryDTO
    ) -> ChartMetric? {
        let filled = metrics.first { metric in
            switch metric {
            case .field(let series):
                guard let field = category.fields.first(where: { $0.id == series.fieldId }) else { return false }
                return days.contains { day in
                    day.cells.contains {
                        $0.categoryId == category.id && $0.fieldId == field.id
                            && parseCellValue(fieldType: field.fieldType, raw: $0.aggregatedValue) != nil
                    }
                }
            case .marks:
                return buildChecklistBarData(days: days, categoryId: category.id, fields: category.fields)
                    .contains { $0.done > 0 }
            }
        }
        return filled ?? metrics.first
    }

    /// Unit label: time fields are minutes; number fields use a trailing
    /// "(unit)" from the name if present, otherwise the whole name.
    private static func fieldUnit(_ field: FieldDTO) -> String {
        if field.fieldType == .time || field.fieldType == .duration { return timeUnit }
        if let range = field.name.range(of: #"\(([^)]+)\)\s*$"#, options: .regularExpression) {
            let matched = field.name[range]
            let inner = matched
                .trimmingCharacters(in: .whitespaces)
                .dropFirst()  // "("
                .dropLast()   // ")"
            return inner.trimmingCharacters(in: .whitespaces)
        }
        return field.name
    }

    /// Build one line series per chartable field. The first distinct unit takes
    /// the left Y axis; every other unit shares the right one (two axes max).
    static func buildSeries(_ fields: [FieldDTO]) -> [ChartSeries] {
        let plottable = chartableFields(fields)
        var leftUnit: String?
        return plottable.enumerated().map { index, field in
            let unit = fieldUnit(field)
            if leftUnit == nil { leftUnit = unit }
            return ChartSeries(
                fieldId: field.id,
                name: field.name,
                unit: unit,
                axis: unit == leftUnit ? .left : .right,
                colorHex: seriesColors[index % seriesColors.count],
                kind: kind(of: field.fieldType) ?? .amount
            )
        }
    }

    /// Parse an aggregated cell value into a plottable number (time and seconds -> minutes).
    static func parseCellValue(fieldType: FieldTypeDTO, raw: String?) -> Double? {
        guard let raw else { return nil }
        if fieldType == .number || fieldType == .duration {
            let trimmed = raw.trimmingCharacters(in: .whitespaces)
            guard !trimmed.isEmpty, let value = Double(trimmed), value.isFinite else { return nil }
            return fieldType == .duration ? value / secondsPerMinute : value
        }
        // time: HH:MM[:SS]
        guard let match = raw.range(of: #"^(\d{1,2}):(\d{2})(:(\d{2}))?$"#, options: .regularExpression),
              match == raw.startIndex..<raw.endIndex else {
            return nil
        }
        let parts = raw.split(separator: ":").map { Double($0) ?? 0 }
        let hours = parts[0]
        let minutes = parts[1]
        let seconds = parts.count > 2 ? parts[2] : 0
        return hours * minutesPerHour + minutes + seconds / secondsPerMinute
    }

    /// One chart point per day; missing cells become a null gap in the line.
    static func buildChartData(
        days: [TableDayDTO], categoryId: Int, fields: [FieldDTO]
    ) -> [ChartPoint] {
        let plottable = chartableFields(fields)
        return days.map { day in
            var values: [Int: Double?] = [:]
            for field in plottable {
                let cell = day.cells.first {
                    $0.categoryId == categoryId && $0.fieldId == field.id
                }
                values.updateValue(
                    parseCellValue(fieldType: field.fieldType, raw: cell?.aggregatedValue),
                    forKey: field.id
                )
            }
            return ChartPoint(date: day.date, values: values)
        }
    }

    /// Running (prefix) sum per series, computed independently for each line.
    /// Null cells stay null (gap) and leave the running total untouched, so the
    /// drawn curve is monotonically non-decreasing. Input is not mutated.
    static func cumulate(_ points: [ChartPoint]) -> [ChartPoint] {
        var totals: [Int: Double] = [:]
        return points.map { point in
            var out: [Int: Double?] = [:]
            for (key, value) in point.values {
                if let value {
                    let total = (totals[key] ?? 0) + value
                    totals[key] = total
                    out.updateValue(total, forKey: key)
                } else {
                    out.updateValue(nil, forKey: key)
                }
            }
            return ChartPoint(date: point.date, values: out)
        }
    }

    // MARK: - Checklist bars & streaks

    /// One bar per day: how many boolean fields of the category were checked
    /// ("X out of N"). Missing cells and non-"true" values count as not done.
    static func buildChecklistBarData(
        days: [TableDayDTO], categoryId: Int, fields: [FieldDTO]
    ) -> [ChecklistBarPoint] {
        let boolIds = Set(booleanFields(fields).map(\.id))
        return days.map { day in
            let done = day.cells.filter {
                $0.categoryId == categoryId
                    && boolIds.contains($0.fieldId)
                    && $0.aggregatedValue == trueValue
            }.count
            return ChecklistBarPoint(date: day.date, done: done)
        }
    }

    /// Consecutive days with a true value for one boolean field, counted from
    /// today backwards. A day without a true value breaks the streak, except
    /// today itself: an unchecked today is treated as pending, so a streak
    /// ending yesterday still counts until the day is over.
    static func currentStreak(
        days: [TableDayDTO], categoryId: Int, fieldId: Int, today: String
    ) -> Int {
        let doneDates = Set(
            days
                .filter { day in
                    day.cells.contains {
                        $0.categoryId == categoryId
                            && $0.fieldId == fieldId
                            && $0.aggregatedValue == trueValue
                    }
                }
                .map(\.date)
        )
        var cursor = doneDates.contains(today) ? today : previousDay(today)
        var streak = 0
        while doneDates.contains(cursor) {
            streak += 1
            cursor = previousDay(cursor)
        }
        return streak
    }

    // MARK: - Ranges & slicing

    /// Widest fetch window: `maxChartDays` ending today (backend caps at 366).
    static func chartDateRange(today: Date) -> (from: String, to: String) {
        let from = utcCalendar.date(byAdding: .day, value: -(maxChartDays - 1), to: today) ?? today
        return (from: isoString(from), to: isoString(today))
    }

    /// Keep the last N per-day items for the period (`all` keeps everything).
    static func sliceByPeriod<T>(_ items: [T], period: ChartPeriod) -> [T] {
        guard let days = period.days else { return items }
        return items.count <= days ? items : Array(items.suffix(days))
    }

    // MARK: - Date helpers (UTC)

    private static let utcCalendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }()

    private static let isoFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "UTC")
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter
    }()

    private static func isoString(_ date: Date) -> String {
        isoFormatter.string(from: date)
    }

    /// Previous calendar day of an ISO date string (UTC arithmetic). Falls back
    /// to the input on an unparseable string, which cannot extend a streak.
    private static func previousDay(_ isoDate: String) -> String {
        guard let date = isoFormatter.date(from: isoDate),
              let previous = utcCalendar.date(byAdding: .day, value: -1, to: date) else {
            return isoDate
        }
        return isoString(previous)
    }
}
