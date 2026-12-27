// [review:need-review] PHASE-03/332
// summary: PHASE-03/332 — the average is said only for amounts, a duration in minutes and seconds
// [review:need-review] PHASE-03/327
// summary: state of the charts overview — active categories and 90 days of the table in two parallel reads, the period switch cuts the same answer without the network, categories with records first; nothing goes to the disk
import Foundation

/// What the charts overview reads; `APIClient` is the production implementation.
protocol ChartsAPI {
    func fetchCategories() async throws -> [CategoryDTO]
    func fetchTable(dateFrom: String, dateTo: String) async throws -> TableResponseDTO
}

extension APIClient: ChartsAPI {}

@MainActor
final class ChartsViewModel: ObservableObject {
    enum LoadState: Equatable {
        case loading
        case loaded
        case failure(String)
    }

    struct Row: Identifiable, Equatable {
        let category: CategoryDTO
        let values: [Double?]
        let caption: String

        var id: Int { category.id }
        var hasRecords: Bool { values.contains { $0 != nil } }
    }

    /// The periods offered; all of them fit in one answer of the table.
    static let periods: [ChartPeriod] = [.sevenDays, .thirtyDays, .ninetyDays]
    static let loadedDays = 90
    static let notConfiguredMessage = "Укажите адрес сервера в настройках"
    static let loadFailedMessage = "Не удалось загрузить графики"

    @Published private(set) var state: LoadState = .loading
    @Published private(set) var rows: [Row] = []
    @Published var period: ChartPeriod = .thirtyDays {
        didSet { if period != oldValue { rebuild() } }
    }

    private let apiProvider: () -> ChartsAPI?
    private let today: () -> String
    private var categories: [CategoryDTO] = []
    private var table: TrendTable?
    private var loadedDay = ""
    private var stamp: ReadStamp?

    init(apiProvider: @escaping () -> ChartsAPI?, today: @escaping () -> String) {
        self.apiProvider = apiProvider
        self.today = today
    }

    static func live() -> ChartsViewModel {
        ChartsViewModel(apiProvider: { APIClient.live() }, today: { DeviceDay.today() })
    }

    /// The screen came on, or a category's chart was closed: what was read a moment ago is not read again.
    func appear() async {
        if state == .loaded, loadedDay == today(), stamp?.isRecent() == true { return }
        await load()
    }

    /// Pull to refresh and the first read. Rows on screen stay when a later read fails.
    func load() async {
        guard let api = apiProvider() else {
            fail(Self.notConfiguredMessage)
            return
        }
        let day = today()
        let sent = ReadStamp()
        do {
            async let categoriesTask = api.fetchCategories()
            async let tableTask = api.fetchTable(
                dateFrom: DayCalendar.day(day, plusDays: 1 - Self.loadedDays), dateTo: day
            )
            let (fetched, answer) = try await (categoriesTask, tableTask)
            categories = fetched.filter(\.isActive)
            table = TrendTable(answer)
            loadedDay = day
            stamp = sent
            rebuild()
            state = .loaded
        } catch let error as APIClientError {
            guard !Task.isCancelled else { return }
            fail("\(Self.loadFailedMessage): \(error.userMessage)")
        } catch {
            guard !Task.isCancelled else { return }
            fail(Self.loadFailedMessage)
        }
    }

    private func fail(_ message: String) {
        if table == nil { state = .failure(message) }
    }

    private func rebuild() {
        guard let table else { return }
        let days = period.days ?? Self.loadedDays
        let all = categories.map { category in
            let values = table.values(of: category, today: loadedDay, days: days)
            return Row(
                category: category, values: values,
                caption: TrendText.caption(values, average: TrendTable.average(of: category))
            )
        }
        rows = all.filter(\.hasRecords) + all.filter { !$0.hasRecords }
    }
}
