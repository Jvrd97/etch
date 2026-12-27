// [review:need-review] PHASE-03/294
// summary: the order of the Today cards by use — entries in the last 30 days (from the day table), the latest filled day on a tie, the server's order after that; PHASE-03/336 — the records made since the last load count too, and the cards move once the finger is off them
import Foundation

/// How much one category was filled in the window: the entries and the latest day with one.
struct CategoryUsage: Codable, Equatable {
    let entryCount: Int
    let lastEntryDate: String?
}

enum TodayOrdering {
    /// The window of the count, today included.
    static let windowDays = 30
    /// The days of bars on a card; they come out of the same read.
    static let trendDays = 14

    /// Entries per category over the table's days. The table counts entries per field cell, not per
    /// category, so a day takes the largest `entry_count` among the category's cells: a floor of the day's
    /// entries (an entry with no values in any field is not in the table), enough to rank the cards.
    static func usage(from table: TableResponseDTO) -> [Int: CategoryUsage] {
        var counts: [Int: Int] = [:]
        var lastDays: [Int: String] = [:]
        for day in table.days {
            var perCategory: [Int: Int] = [:]
            for cell in day.cells {
                perCategory[cell.categoryId] = max(perCategory[cell.categoryId] ?? 0, cell.entryCount)
            }
            for (categoryID, count) in perCategory where count > 0 {
                counts[categoryID, default: 0] += count
                if day.date > (lastDays[categoryID] ?? "") { lastDays[categoryID] = day.date }
            }
        }
        return counts.reduce(into: [:]) { result, item in
            result[item.key] = CategoryUsage(entryCount: item.value, lastEntryDate: lastDays[item.key])
        }
    }

    /// How many records of the day each category holds, counted the way the table counts them: a record
    /// without a value in any field is not in it.
    static func counts(of entries: [EntryDTO]) -> [Int: Int] {
        entries.reduce(into: [:]) { result, entry in
            if !entry.values.isEmpty { result[entry.categoryId, default: 0] += 1 }
        }
    }

    /// The usage a load brought, moved by the records of `today` made or deleted since: `then` is what the
    /// day held when the usage was read, `now` what it holds.
    static func usage(
        _ usage: [Int: CategoryUsage], movedFrom then: [Int: Int], to now: [Int: Int], today: String
    ) -> [Int: CategoryUsage] {
        guard then != now else { return usage }
        return Set(then.keys).union(now.keys).reduce(into: usage) { result, id in
            let change = (now[id] ?? 0) - (then[id] ?? 0)
            guard change != 0 else { return }
            let before = result[id]
            result[id] = CategoryUsage(
                entryCount: max(0, (before?.entryCount ?? 0) + change),
                lastEntryDate: (now[id] ?? 0) > 0 ? today : before?.lastEntryDate
            )
        }
    }

    /// Most used first, then the more recently filled. Equal categories keep the order they came in, and
    /// without a usage read the order is untouched.
    static func sorted(_ categories: [CategoryDTO], usage: [Int: CategoryUsage]?) -> [CategoryDTO] {
        guard let usage else { return categories }
        return categories.enumerated().sorted { lhs, rhs in
            let left = usage[lhs.element.id]
            let right = usage[rhs.element.id]
            if (left?.entryCount ?? 0) != (right?.entryCount ?? 0) {
                return (left?.entryCount ?? 0) > (right?.entryCount ?? 0)
            }
            if (left?.lastEntryDate ?? "") != (right?.lastEntryDate ?? "") {
                return (left?.lastEntryDate ?? "") > (right?.lastEntryDate ?? "")
            }
            return lhs.offset < rhs.offset
        }.map(\.element)
    }
}
