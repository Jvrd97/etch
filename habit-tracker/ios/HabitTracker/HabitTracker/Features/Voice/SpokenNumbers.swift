// [review:need-review] PHASE-03/329
// summary: Russian numerals of a dictated phrase read as digits («двадцать пять» is 25, «2 500» is 2500), only to tell whether two phrases say the same words or one number said further; the text on screen is never rewritten
import Foundation

enum SpokenNumbers {
    private static let thousand = 1000
    private static let digitsInGroup = 3

    /// Whether `number` is `start` said further: 120 goes on to 125, 2000 to 2500.
    static func grows(_ start: String?, into number: String?) -> Bool {
        guard let start, let number, Int(start) != nil, Int(number) != nil, start.count == number.count else { return false }
        return number.hasPrefix(String(start.reversed().drop { $0 == "0" }.reversed()))
    }

    /// `words` (lowercase, no punctuation) with every run of numerals replaced by its digits.
    static func digits(in words: [String]) -> [String] {
        var result: [String] = []
        var number: Number?
        var canTakeGroup = false

        for word in words.map({ $0.replacingOccurrences(of: "ё", with: "е") }) {
            if let value = values[word] {
                if value == thousand, number == nil, canTakeGroup, let count = result.last.flatMap(Int.init), count > 0 {
                    // "5 тысяч": the recognizer writes only the count in digits.
                    result.removeLast()
                    number = Number(count)
                }
                if number?.take(value) != true {
                    if let number { result.append(number.text) }
                    number = Number(value)
                }
                canTakeGroup = false
                continue
            }
            if let ready = number { result.append(ready.text) }
            number = nil
            let isDigits = word.allSatisfy(\.isNumber)
            if isDigits, canTakeGroup, word.count == digitsInGroup, let last = result.popLast() {
                // "2 500": the recognizer writes thousands with a gap.
                result.append(last + word)
            } else {
                result.append(word)
                canTakeGroup = isDigits && word.count <= digitsInGroup
            }
        }
        if let number { result.append(number.text) }
        return result
    }

    /// A number said in words, growing from the big part to the small one.
    private struct Number {
        private var thousands = 0
        private var rest: Int
        /// The next part must be smaller than this: after "двадцать" comes "пять", after "десять" nothing.
        private var room: Int

        var text: String { String(thousands + rest) }

        init(_ value: Int) {
            rest = value
            room = Self.room(after: value)
        }

        /// `false` when `value` cannot continue this number and starts another one.
        mutating func take(_ value: Int) -> Bool {
            if value == thousand {
                guard thousands == 0, rest > 0, rest < thousand else { return false }
                thousands = rest * thousand
                rest = 0
                room = thousand
                return true
            }
            guard value > 0, value < room else { return false }
            rest += value
            room = Self.room(after: value)
            return true
        }

        private static func room(after value: Int) -> Int {
            switch value {
            case thousand: return thousand
            case 100...: return 100
            case 20...: return 10
            default: return 0
            }
        }
    }

    /// The forms a person counts in: "пять" and "около пяти". Other forms stay words, which only keeps
    /// two phrases apart that say the same.
    private static let values: [String: Int] = {
        let forms: [(Int, String)] = [
            (0, "ноль нуля"), (1, "один одна одно одного одной одну"), (2, "два две двух"), (3, "три трех"),
            (4, "четыре четырех"), (5, "пять пяти"), (6, "шесть шести"), (7, "семь семи"),
            (8, "восемь восьми"), (9, "девять девяти"), (10, "десять десяти"),
            (11, "одиннадцать одиннадцати"), (12, "двенадцать двенадцати"), (13, "тринадцать тринадцати"),
            (14, "четырнадцать четырнадцати"), (15, "пятнадцать пятнадцати"), (16, "шестнадцать шестнадцати"),
            (17, "семнадцать семнадцати"), (18, "восемнадцать восемнадцати"), (19, "девятнадцать девятнадцати"),
            (20, "двадцать двадцати"), (30, "тридцать тридцати"), (40, "сорок сорока"),
            (50, "пятьдесят пятидесяти"), (60, "шестьдесят шестидесяти"), (70, "семьдесят семидесяти"),
            (80, "восемьдесят восьмидесяти"), (90, "девяносто девяноста"), (100, "сто ста"),
            (200, "двести двухсот"), (300, "триста трехсот"), (400, "четыреста четырехсот"),
            (500, "пятьсот пятисот"), (600, "шестьсот шестисот"), (700, "семьсот семисот"),
            (800, "восемьсот восьмисот"), (900, "девятьсот девятисот"), (thousand, "тысяча тысячи тысяч тысячу"),
        ]
        var values: [String: Int] = [:]
        for (value, words) in forms {
            for word in words.split(separator: " ") { values[String(word)] = value }
        }
        return values
    }()
}
