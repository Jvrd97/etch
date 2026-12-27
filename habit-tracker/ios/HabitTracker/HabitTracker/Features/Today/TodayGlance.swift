// [review:need-review] PHASE-03/327
// summary: the answer to «what is left today» — how many habits have a record of the day out of all that expect one, the names of those left, the words of the date; and the header card of Today that shows it, reused by the summary
import SwiftUI

/// The phone's own day, `yyyy-MM-dd`.
enum DeviceDay {
    static func today(now: Date = Date(), timeZone: TimeZone = .current) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let parts = calendar.dateComponents([.year, .month, .day], from: now)
        return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }
}

struct TodayProgress: Equatable {
    let done: Int
    let total: Int
    /// Names of the habits without a record, in the order of the cards.
    let left: [String]

    private static let namesShown = 2

    /// An avoid category expects no record: a day without one is its success, so it is not counted.
    init(categories: [CategoryDTO], entries: [EntryDTO]) {
        let filled = Set(entries.filter(Self.isFilled).map(\.categoryId))
        let expected = categories.filter { !$0.isAvoid }
        total = expected.count
        left = expected.filter { !filled.contains($0.id) }.map(\.name)
        done = total - left.count
    }

    /// An unticked box is stored as an entry with «false»: it is not a done habit.
    private static func isFilled(_ entry: EntryDTO) -> Bool {
        entry.values.isEmpty || entry.values.contains { value in
            guard let raw = value.value?.trimmingCharacters(in: .whitespaces) else { return false }
            return !raw.isEmpty && raw != "false"
        }
    }

    var fraction: Double { total == 0 ? 0 : Double(done) / Double(total) }

    /// «Осталось 5: Вода, Йога и ещё 3».
    var line: String {
        if total == 0 { return "Привычек на сегодня нет" }
        if left.isEmpty { return "Всё отмечено" }
        let names = left.prefix(Self.namesShown).joined(separator: ", ")
        let more = left.count - Self.namesShown
        return "Осталось \(left.count): \(names)" + (more > 0 ? " и ещё \(more)" : "")
    }
}

/// «Воскресенье» and «27 декабря» of a `yyyy-MM-dd` day.
enum TodayDateText {
    private static func formatter(_ format: String) -> DateFormatter {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "ru_RU")
        formatter.timeZone = TimeZone(identifier: "UTC")
        formatter.dateFormat = format
        return formatter
    }

    private static let parser = formatter("yyyy-MM-dd")
    private static let weekdayFormatter = formatter("EEEE")
    private static let dayFormatter = formatter("d MMMM")

    static func weekday(_ day: String) -> String {
        guard let date = parser.date(from: day) else { return "" }
        let name = weekdayFormatter.string(from: date)
        return name.prefix(1).uppercased() + name.dropFirst()
    }

    static func dayMonth(_ day: String) -> String {
        parser.date(from: day).map(dayFormatter.string(from:)) ?? day
    }
}

/// Weekday, date, what is left, and the ring of the day.
struct TodayGlanceHeader: View {
    let day: String
    let progress: TodayProgress

    var body: some View {
        HStack(alignment: .center, spacing: DS.Spacing.lg) {
            VStack(alignment: .leading, spacing: DS.Spacing.xs) {
                Text(TodayDateText.weekday(day))
                    .font(DS.Typography.h1)
                    .foregroundStyle(DS.Palette.textPrimary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                    .accessibilityAddTraits(.isHeader)
                Text(TodayDateText.dayMonth(day))
                    .font(DS.Typography.body)
                    .foregroundStyle(DS.Palette.textSecondary)
                Text(progress.line)
                    .font(DS.Typography.caption)
                    .foregroundStyle(progress.left.isEmpty && progress.total > 0 ? DS.Palette.lime : DS.Palette.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, DS.Spacing.xs)
            }
            Spacer(minLength: 0)
            if progress.total > 0 {
                DSProgressRing(fraction: progress.fraction, label: "\(progress.done)/\(progress.total)", side: 76, lineWidth: 8)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(
            "\(TodayDateText.weekday(day)), \(TodayDateText.dayMonth(day)). Отмечено \(progress.done) из \(progress.total). \(progress.line)"
        )
        .accessibilityIdentifier("today.header")
    }
}
