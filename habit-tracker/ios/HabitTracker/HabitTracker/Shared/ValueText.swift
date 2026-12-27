// [review:need-review] PHASE-03/339
// summary: PHASE-03/339 — a duration keeps its seconds («1 мин 5 с»), a date with a time shows the clock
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
            return Double(raw).map(FieldInputValue.durationText) ?? raw
        case .number:
            return Double(raw).map(number) ?? raw
        case .date:
            return DayFormat.isDay(raw) ? DayFormat.title(of: raw) : raw
        case .datetime:
            let parts = raw.split(separator: "T").map(String.init)
            return parts.count == 2 && DayFormat.isDay(parts[0]) ? String(parts[1].prefix(5)) : raw
        case .text, .time, .select, .unknown:
            return raw
        }
    }

    /// `today` tells which year goes without saying.
    static func day(_ iso: String, today: String = DeviceDay.today()) -> String {
        guard DayFormat.isDay(iso) else { return iso }
        return DayFormat.shortTitle(of: iso, withYear: iso.prefix(4) != today.prefix(4))
    }

    /// «20 дек — 26 дек».
    static func span(_ from: String, _ to: String, today: String = DeviceDay.today()) -> String {
        [from, to].map { day($0, today: today).prefix { $0 != "," } }.joined(separator: " — ")
    }

    /// A server's instant as the reader's own day and clock: «26 дек, сб, 23:40». A time without a zone keeps its day only.
    static func moment(_ iso: String, today: String = DeviceDay.today(), in timeZone: TimeZone = .current) -> String {
        guard let instant = DayFormat.parseTimestamp(iso), let clock = DayFormat.clock(iso, in: timeZone) else {
            return day(String(iso.prefix(10)), today: today)
        }
        return "\(day(DeviceDay.today(now: instant, timeZone: timeZone), today: today)), \(clock)"
    }

    /// `2026-Q4` as «4-й квартал 2026».
    static func quarter(_ code: String) -> String {
        let parts = code.split(separator: "-")
        guard parts.count == 2, parts[1].hasPrefix("Q"), let number = Int(parts[1].dropFirst()) else { return code }
        return "\(number)-й квартал \(parts[0])"
    }
}
