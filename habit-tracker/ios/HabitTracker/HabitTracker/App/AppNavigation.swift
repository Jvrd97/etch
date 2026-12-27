// [review:need-review] PHASE-03/327
// summary: PHASE-03/327 — the summary is the middle tab, Health moved behind it and under More, More is grouped, every title in Russian
// [review:need-review] PHASE-01/274
// [review:need-review] PHASE-01/270 — AppDestination.day/.week, Jump and weekStart
// [review:need-review] PHASE-01/265 — the «Жизнь» row under More (one case, one title, one icon)
// [review:need-review] PHASE-01/267 — the «Онбординг» row under More (one case, one title, one icon)
// [review:need-review] PHASE-01/208, PHASE-03/229, PHASE-03/230, PHASE-03/250
// [review:need-review] PHASE-03/240 — the «Добавки» row under More (one case, one title, one icon, one screen line)
// [review:need-review] PHASE-01/216 — the «Цели» row under More (one case, one title, one icon)
// summary: root navigation model — five tabs in mobile-web order, the screens behind More, and the routing of in-app jumps (+ the Неделя row under More, #229); More screens that hold an unconfirmed write block the system's pop to the root (a second tap on the selected tab), #230; the block is a set of holders, one token per screen instance, so an old screen going away cannot lift the block of the new one (#250)
import Foundation

/// Tabs of the root bar. The summary of everything stands in the middle.
enum AppTab: String, CaseIterable, Identifiable {
    case today
    case day
    case summary
    case chat
    case more

    var id: String { rawValue }

    var title: String {
        switch self {
        case .today: return "Сегодня"
        case .day: return "День"
        case .summary: return "Сводка"
        case .chat: return "Чат"
        case .more: return "Ещё"
        }
    }

    var systemImage: String {
        switch self {
        case .today: return "sun.max"
        case .day: return "calendar.badge.checkmark"
        case .chat: return "bubble.left.and.bubble.right"
        case .summary: return "circle.hexagongrid.fill"
        case .more: return "ellipsis.circle"
        }
    }
}

/// Screens listed under the More tab, in list order.
enum MoreDestination: String, CaseIterable, Identifiable, Hashable {
    case health
    case quickMarks
    case dailySummary
    case week
    case supplements
    case goals
    case roles
    case categories
    case table
    case entries
    case journal
    case insights
    case life
    case onboarding
    case settings

    var id: String { rawValue }

    var title: String {
        switch self {
        case .health: return "Здоровье"
        case .quickMarks: return "Быстрые отметки"
        case .dailySummary: return "Рассказать день"
        case .week: return "Неделя"
        case .supplements: return "Добавки"
        case .goals: return "Цели"
        case .roles: return "Роли"
        case .categories: return "Категории"
        case .table: return "Таблица"
        case .entries: return "История"
        case .journal: return "Дневник"
        case .insights: return "Разборы"
        case .life: return "Жизнь"
        case .onboarding: return "Онбординг"
        case .settings: return "Настройки"
        }
    }

    var systemImage: String {
        switch self {
        case .health: return "heart.text.square"
        case .quickMarks: return "bolt"
        case .dailySummary: return "square.and.pencil"
        case .week: return "calendar"
        case .supplements: return "pills"
        case .goals: return "flag.checkered"
        case .roles: return "person.2"
        case .categories: return "folder"
        case .table: return "tablecells"
        case .entries: return "clock.arrow.circlepath"
        case .journal: return "book"
        case .insights: return "sparkles"
        case .life: return "square.grid.3x3"
        case .onboarding: return "wand.and.stars"
        case .settings: return "gear"
        }
    }
}

/// The groups of the More list. Every screen stands in exactly one.
enum MoreGroup: String, CaseIterable, Identifiable {
    case records
    case plans
    case insight
    case setup

    var id: String { rawValue }

    var title: String {
        switch self {
        case .records: return "Записи"
        case .plans: return "Планы"
        case .insight: return "Что получается"
        case .setup: return "Настройка"
        }
    }

    var screens: [MoreDestination] {
        switch self {
        case .records: return [.dailySummary, .journal, .entries, .table]
        case .plans: return [.week, .goals, .roles, .supplements]
        case .insight: return [.health, .insights, .life]
        case .setup: return [.categories, .quickMarks, .onboarding, .settings]
        }
    }
}

/// Where an in-app jump lands: a tab of the bar, or a screen behind More.
enum AppDestination: Hashable {
    case tab(AppTab)
    case more(MoreDestination)
    /// The Day tab on a date, `yyyy-MM-dd`.
    case day(String)
    /// The Неделя screen on an ISO week, `2026-W44`.
    case week(String)
}

/// Root navigation state: the selected tab and the More stack. A value type, so the
/// routing rules are testable without a view.
struct AppNavigation: Equatable {
    var selectedTab: AppTab = .today
    /// The date the Day tab was sent to; `serial` changes on every jump, so the same date twice still fires.
    private(set) var dayJump: Jump?
    /// The week the Неделя screen opens on; cleared when that screen is left or opened from the list.
    private(set) var weekStart: String?
    private var jumps = 0

    struct Jump: Equatable {
        let value: String
        let serial: Int
    }
    private(set) var morePath: [MoreDestination] = []
    /// Pushed More screens that ask not to be left: each holds a write whose answer never came, and
    /// leaving drops the key that keeps a retry from writing the day twice. The screen has its own
    /// Back that asks first; this stops the way around it. One token per screen instance: the old
    /// instance going away after the new one appeared lifts only its own hold.
    private(set) var moreLeaveHolders: Set<UUID> = []
    var moreLeaveBlocked: Bool { !moreLeaveHolders.isEmpty }
    /// Counts the pops refused. The system has already popped its stack when it reports the new
    /// path, so a refusal must change this value for the stack to be drawn from the path again.
    private(set) var refusedPops = 0

    /// A More screen is pushed on top of what More already shows, so Back from a
    /// Journal opened off Goals returns to Goals.
    mutating func open(_ destination: AppDestination) {
        switch destination {
        case .tab(let tab):
            selectedTab = tab
        case .more(let screen):
            selectedTab = .more
            if screen == .week { weekStart = nil }
            morePath.append(screen)
        case .day(let date):
            guard LifeCalendar.parse(date) != nil else { return }
            jumps += 1
            dayJump = Jump(value: date, serial: jumps)
            selectedTab = .day
        case .week(let iso):
            guard Self.isWeekCode(iso) else { return }
            selectedTab = .more
            weekStart = iso
            morePath.append(.week)
        }
    }

    /// `2026-W44`: `\d{4}-W\d{2}`, the week from 01 to the last of that year (53 only in years that have it).
    static func isWeekCode(_ text: String) -> Bool {
        let parts = text.split(separator: "-", omittingEmptySubsequences: false)
        guard parts.count == 2, parts[0].count == 4, parts[0].allSatisfy(\.isASCII), let year = Int(parts[0]),
              parts[1].count == 3, parts[1].first == "W", parts[1].dropFirst().allSatisfy(\.isASCII),
              let week = Int(parts[1].dropFirst()) else { return false }
        return (1...LifeCalendar.isoWeeksInYear(year)).contains(week)
    }

    mutating func holdMoreLeave(_ token: UUID) {
        moreLeaveHolders.insert(token)
    }

    mutating func releaseMoreLeave(_ token: UUID) {
        moreLeaveHolders.remove(token)
    }

    /// The path as the system reports it. A second tap on the selected More tab pops the stack to
    /// its root without asking the screen on top; that, and any other pop, is refused while
    /// `moreLeaveBlocked`. Pushes pass.
    mutating func setMorePath(_ path: [MoreDestination]) {
        if moreLeaveBlocked, path.count < morePath.count {
            refusedPops += 1
            return
        }
        morePath = path
        if !path.contains(.week) { weekStart = nil }
    }
}
