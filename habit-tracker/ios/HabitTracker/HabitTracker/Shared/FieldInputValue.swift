// [review:need-review] PHASE-03/339
// summary: what a person types into a field against what the server stores — «1:30», «90» or «1 ч 5 мин» for seconds of a duration, «7:30» or «730» for HH:MM, a comma in a number — and the check that keeps anything else from being sent
import Foundation

enum FieldInputValue {
    static let secondsPerMinute = 60
    static let secondsPerHour = 3600
    private static let hoursPerDay = 24
    private static let minutesPerHour = 60

    /// The typed text as the server stores it: an empty text stays empty, nil when it cannot be read.
    static func stored(_ typed: String, type: FieldTypeDTO) -> String? {
        let text = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return "" }
        switch type {
        case .number:
            return number(text)
        case .duration:
            return seconds(text).map(String.init)
        case .time:
            return clock(text)
        case .datetime:
            return moment(text)
        case .text, .boolean, .date, .select, .unknown:
            return text
        }
    }

    /// The stored value as a person would type it: the text a form opens with.
    static func typed(_ stored: String, type: FieldTypeDTO) -> String {
        switch type {
        case .duration:
            guard let value = wholeSeconds(stored) else { return stored }
            return durationInput(value)
        case .number:
            return stored.replacingOccurrences(of: ".", with: ",")
        case .datetime:
            return stored.replacingOccurrences(of: "T", with: " ")
        case .text, .boolean, .date, .time, .select, .unknown:
            return stored
        }
    }

    /// True for a value the server can store as it is; an empty one is a field left out.
    static func isValid(_ value: String, type: FieldTypeDTO) -> Bool {
        let text = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return true }
        switch type {
        case .number:
            return Double(text)?.isFinite == true
        case .duration:
            return wholeSeconds(text) != nil
        case .time:
            return clock(text) != nil && text.contains(":")
        case .text, .boolean, .date, .datetime, .select, .unknown:
            return true
        }
    }

    /// The typed text as a form keeps it: the server's form, or the text itself while it cannot be read. A
    /// text that would pass for another value («40000000» minutes read as seconds) is kept with a question
    /// mark, which nothing accepts.
    static func kept(_ typed: String, type: FieldTypeDTO) -> String {
        stored(typed, type: type) ?? (isValid(typed, type: type) ? typed + "?" : typed)
    }

    // MARK: Number

    private static func number(_ text: String) -> String? {
        var plain = text.replacingOccurrences(of: ",", with: ".").replacingOccurrences(of: " ", with: "")
        if plain.hasSuffix(".") { plain.removeLast() }
        guard let value = Double(plain), value.isFinite else { return nil }
        return plain
    }

    // MARK: Duration

    /// Stored seconds as a whole number; nil for a text and for more than the server's integer holds.
    static func wholeSeconds(_ stored: String) -> Int? {
        Double(stored.trimmingCharacters(in: .whitespacesAndNewlines)).flatMap(whole)
    }

    /// «45» is minutes, «1:20» and «1.20» hours and minutes, «0:01:05» with seconds; with letters each
    /// number says what it is: «1 ч 5 мин», «65 с», «1m».
    static func seconds(_ typed: String) -> Int? {
        // Two digits after a point are minutes, as in a time of day; «1.5» and «1,25» are parts of one.
        let isClock = typed.range(of: #"^\d{1,2}\.[0-5]\d$"#, options: .regularExpression) != nil
        let text = isClock ? typed.replacingOccurrences(of: ".", with: ":") : typed
        if text.contains(":") {
            let parts = text.split(separator: ":", omittingEmptySubsequences: false).map { Int($0) }
            guard (2...3).contains(parts.count), !parts.contains(nil) else { return nil }
            let values = parts.compactMap { $0 }
            guard values.allSatisfy({ $0 >= 0 }), values.dropFirst().allSatisfy({ $0 < minutesPerHour }) else { return nil }
            let rest = values[1] * secondsPerMinute + (values.count == 3 ? values[2] : 0)
            return whole(Double(values[0]) * Double(secondsPerHour) + Double(rest))
        }
        if let minutes = Double(text.replacingOccurrences(of: ",", with: ".")) {
            return whole(minutes * Double(secondsPerMinute))
        }
        return worded(text.lowercased())
    }

    private static let units: [(names: Set<String>, seconds: Double)] = [
        (["ч", "час", "часа", "часов", "h"], Double(secondsPerHour)),
        (["м", "мин", "минут", "минута", "минуты", "m", "min"], Double(secondsPerMinute)),
        (["с", "сек", "секунд", "секунда", "секунды", "s", "sec"], 1),
    ]

    private static func worded(_ text: String) -> Int? {
        let scanner = Scanner(string: text)
        scanner.locale = Locale(identifier: "en_US_POSIX")
        var total = 0.0
        while !scanner.isAtEnd {
            guard let digits = scanner.scanCharacters(from: CharacterSet(charactersIn: "0123456789.,")),
                  let amount = Double(digits.replacingOccurrences(of: ",", with: ".")),
                  let word = scanner.scanCharacters(from: .letters),
                  let unit = units.first(where: { $0.names.contains(word) }) else { return nil }
            total += amount * unit.seconds
            _ = scanner.scanString(".")
        }
        return whole(total)
    }

    private static func whole(_ seconds: Double) -> Int? {
        guard seconds.isFinite, seconds >= 0, seconds < Double(Int32.max) else { return nil }
        return Int(seconds.rounded())
    }

    /// Minutes alone while there are no hours and no seconds, «ч:мм» or «ч:мм:сс» otherwise: each reads
    /// back as itself.
    static func durationInput(_ seconds: Int) -> String {
        let (hours, minutes, rest) = split(seconds)
        if rest > 0 { return String(format: "%d:%02d:%02d", hours, minutes, rest) }
        if hours > 0 { return String(format: "%d:%02d", hours, minutes) }
        return String(minutes)
    }

    /// Seconds as hours, minutes and seconds.
    static func split(_ seconds: Int) -> (hours: Int, minutes: Int, seconds: Int) {
        let total = max(0, seconds)
        return (total / secondsPerHour, total % secondsPerHour / secondsPerMinute, total % secondsPerMinute)
    }

    /// «1 ч 20 мин», «1 мин 5 с», «10 с»: a record keeps the seconds a plan can round away.
    static func durationText(_ seconds: Double) -> String {
        guard let whole = whole(seconds) else { return ValueText.empty }
        let (hours, minutes, rest) = split(whole)
        var parts: [String] = []
        if hours > 0 { parts.append("\(hours) ч") }
        if minutes > 0 { parts.append("\(minutes) мин") }
        if rest > 0 { parts.append("\(rest) с") }
        return parts.isEmpty ? "0 мин" : parts.joined(separator: " ")
    }

    // MARK: Time of day

    /// «7:30», «07.30» and «730» are 07:30; nil past 23:59.
    static func clock(_ text: String) -> String? {
        let parts = text.split(whereSeparator: { ":. ".contains($0) }).map(String.init)
        let hours: Int?
        let minutes: Int?
        switch parts.count {
        case 1:
            guard parts[0].allSatisfy(\.isNumber), (1...4).contains(parts[0].count) else { return nil }
            // One or two digits are an hour; more end with the minutes.
            hours = Int(parts[0].count <= 2 ? parts[0] : String(parts[0].dropLast(2)))
            minutes = parts[0].count <= 2 ? 0 : Int(parts[0].suffix(2))
        case 2, 3:
            hours = Int(parts[0])
            minutes = Int(parts[1])
        default:
            return nil
        }
        guard let hours, let minutes, (0..<hoursPerDay).contains(hours), (0..<minutesPerHour).contains(minutes) else { return nil }
        return clock(hours: hours, minutes: minutes)
    }

    static func clock(hours: Int, minutes: Int) -> String {
        String(format: "%02d:%02d", hours, minutes)
    }

    // MARK: Date and time

    /// A day with a time («2026-12-27 07:30») goes out with the `T` between them; any other text as it is.
    private static func moment(_ text: String) -> String? {
        let parts = text.split(whereSeparator: { "T ".contains($0) }).map(String.init)
        guard parts.count == 2, DayFormat.isDay(parts[0]), let time = clock(parts[1]) else { return text }
        return "\(parts[0])T\(time)"
    }
}
