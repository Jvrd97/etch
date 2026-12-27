// [review:need-review] PHASE-03/327
// summary: a stored value as a person reads it — a comma in numbers, «да»/«нет», hours and minutes — and a day of a list as «27 дек, вс» (with the year when it is not this one); one place for the table, the history and the buttons
import Foundation

enum ValueText {
    static let empty = "—"
    /// More digits than this are noise of the sums, not something a person wrote down.
    private static let maxFraction = 3
    private static let russian = Locale(identifier: "ru_RU")

    static func number(_ value: Double) -> String {
        value.formatted(.number.precision(.fractionLength(0...maxFraction)).grouping(.never).locale(russian))
    }

    static func value(_ raw: String?, type: FieldTypeDTO) -> String {
        guard let raw, !raw.isEmpty else { return empty }
        switch type {
        case .boolean:
            return PlanFactLogic.isTrue(raw) ? "да" : "нет"
        case .duration:
            return Double(raw).map { PlanFactLogic.durationText(seconds: $0) } ?? raw
        case .number:
            return Double(raw).map(number) ?? raw
        case .date:
            return DayFormat.isDay(raw) ? DayFormat.title(of: raw) : raw
        case .text, .datetime, .time, .select, .unknown:
            return raw
        }
    }

    /// `today` tells which year goes without saying.
    static func day(_ iso: String, today: String) -> String {
        guard DayFormat.isDay(iso) else { return iso }
        return DayFormat.shortTitle(of: iso, withYear: iso.prefix(4) != today.prefix(4))
    }
}
