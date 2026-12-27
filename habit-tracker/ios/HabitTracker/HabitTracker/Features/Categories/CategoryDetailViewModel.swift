// [review:need-review] PHASE-01/36-ios-category-charts, PHASE-01/208
// summary: Single-category detail state — entries + quick-add + shared mutation surface, plus chart state (table history, period/mode toggles, line series, checklist bars, streaks)
// [review:need-review] PHASE-03/310
// summary: PHASE-03/310 — the entry list and the chart are read side by side, the chart asks the table of its own category only
// [review:need-review] PHASE-03/332, PHASE-03/336, PHASE-03/339
// summary: PHASE-03/332 — the chart shows one metric of the category at a time, the first with data to begin with; PHASE-03/336 — a record added, edited or deleted here is on the chart at once; PHASE-03/339 — the quick add sends a value in the server's form only
import Combine
import Foundation
import os

@MainActor
final class CategoryDetailViewModel: ObservableObject, EntryMutating {
    private nonisolated static let logger = Logger(
        subsystem: "com.habittracker.app", category: "CategoryDetailViewModel"
    )

    /// The category this screen is scoped to; drives the header and field labels.
    /// Replaced when its fields are edited, here or on another screen.
    @Published private(set) var category: CategoryDTO

    @Published private(set) var state: EntryLoadState = .idle
    @Published var entries: [EntryDTO] = [] {
        didSet {
            guard state == .loaded, !isTakingAnswer else { return }
            let days = Self.daysThatDiffer(oldValue, entries)
            guard !days.isEmpty else { return }
            changedDays.formUnion(days)
            changesMade += 1
            changes.announceRecords(of: category.id)
        }
    }
    /// Aggregated per-day history behind the chart, ascending by date. Loaded
    /// from `GET /table` alongside the entry list; empty until the first load.
    @Published private(set) var tableDays: [TableDayDTO] = []
    /// Days whose records were changed on this screen after the table was read: the chart takes them from
    /// the records.
    private var changedDays: Set<String> = []
    /// Changes of the records made on this screen, counted: a read sent before one of them does not hold it.
    private var changesMade = 0
    private var isTakingAnswer = false
    private var loadsSent = 0
    /// The metric the person chose; nil until they do.
    @Published var selectedMetricID: String?
    /// Chart controls (bound to the on-screen toggles).
    @Published var selectedPeriod: ChartPeriod = .thirtyDays
    @Published var chartMode: ChartMode = .perDay
    /// Raw text bound to the quick-add field (the category's first field).
    @Published var quickAddValue: String = ""
    /// The entry currently open in the edit form; `nil` when no form is shown.
    /// A failed save leaves it intact so the user's input is never lost.
    @Published var editDraft: EntryEditDraft?
    @Published var saveErrorMessage: String?

    private let apiProvider: () -> CategoryChartAPI?
    private let dateFormatter: DateFormatter
    private let now: () -> Date
    private let changes: CategoryChanges
    private var subscription: AnyCancellable?

    /// Primary init: the provider is re-evaluated on every call, so Settings
    /// changes (server address / API key) take effect without an app restart.
    init(
        category: CategoryDTO,
        apiProvider: @escaping () -> CategoryChartAPI?,
        timeZone: TimeZone = .current,
        now: @escaping () -> Date = Date.init,
        changes: CategoryChanges? = nil
    ) {
        self.category = category
        self.apiProvider = apiProvider
        self.now = now
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = timeZone
        formatter.dateFormat = "yyyy-MM-dd"
        self.dateFormatter = formatter
        self.changes = changes ?? .shared
        subscription = self.changes.changed
            .filter { $0.id == category.id }
            .sink { [weak self] changed in
                MainActor.assumeIsolated { self?.adopt(changed) }
            }
    }

    /// The values of a deleted field leave the records and the open form: the server has dropped them.
    private func adopt(_ changed: CategoryDTO) {
        let gone = FieldRules.deleted(from: category, to: changed)
        category = changed
        guard !gone.isEmpty else { return }
        take(entries.map { $0.dropping(gone) })
        if let values = editDraft?.values { editDraft?.values = values.filter { !gone.contains($0.key) } }
    }

    /// Puts records on screen that are the server's and not a change made here.
    private func take(_ records: [EntryDTO]) {
        isTakingAnswer = true
        entries = records
        isTakingAnswer = false
    }

    /// Convenience init with a fixed API (used by unit tests).
    convenience init(
        category: CategoryDTO,
        api: CategoryChartAPI,
        timeZone: TimeZone = .current,
        now: @escaping () -> Date = Date.init
    ) {
        self.init(category: category, apiProvider: { api }, timeZone: timeZone, now: now)
    }

    /// Builds the production view model for a category from stored Settings.
    static func live(category: CategoryDTO) -> CategoryDetailViewModel {
        CategoryDetailViewModel(
            category: category, apiProvider: { APIClient.live() }
        )
    }

    func mutationAPI() -> EntryMutationAPI? { apiProvider() }

    // MARK: - Derived state

    /// Today's date in the backend's `YYYY-MM-DD` format.
    var todayString: String {
        dateFormatter.string(from: now())
    }

    /// The field the quick-add box writes to: the category's first field by order.
    var quickAddField: FieldDTO? {
        category.orderedFields.first
    }

    /// The quick add holds something the server can store.
    var canQuickAdd: Bool {
        let value = quickAddValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty, let field = quickAddField else { return false }
        return FieldInputValue.isValid(value, type: field.fieldType)
    }

    // MARK: - Chart

    /// The table as the screen knows it: a day changed here is computed from its records.
    private var chartDays: [TableDayDTO] {
        guard !changedDays.isEmpty else { return tableDays }
        let fields = Dictionary(category.fields.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let byDay = Dictionary(grouping: entries, by: \.entryDate)
        return changedDays.reduce(tableDays) { days, date in
            DayCells.replacing(date, in: days, with: DayCells.cells(of: byDay[date] ?? [], fields: fields))
        }
    }

    /// Everything the chart can show; more than one gets a row of chips.
    var chartMetrics: [ChartMetric] { CategoryChart.metrics(of: category) }

    /// The chosen metric; before a choice, the first one with something recorded.
    var activeMetric: ChartMetric? {
        let metrics = chartMetrics
        if let chosen = metrics.first(where: { $0.id == selectedMetricID }) { return chosen }
        return CategoryChart.firstMetric(of: metrics, days: chartDays, category: category)
    }

    /// The line on screen, or nil when the chart shows ticks or has nothing to show.
    var activeSeries: ChartSeries? {
        guard case .field(let series)? = activeMetric else { return nil }
        return series
    }

    /// Whether the chart renders as a checklist "X of N" bar with streaks instead of a value line.
    var isChecklistChart: Bool {
        guard case .marks? = activeMetric else { return false }
        return true
    }

    /// Per-day (or cumulative) line points for the selected period. The window
    /// is sliced first, then optionally folded into a running total, so the
    /// cumulative curve starts from zero within the visible range. A time of day is never folded.
    var linePoints: [ChartPoint] {
        let base = CategoryChart.buildChartData(
            days: chartDays, categoryId: category.id, fields: category.fields
        )
        let sliced = CategoryChart.sliceByPeriod(base, period: selectedPeriod)
        let folds = chartMode == .cumulative && activeSeries?.kind.addsUp != false
        return folds ? CategoryChart.cumulate(sliced) : sliced
    }

    /// "X of N" bars for the selected period (checklist categories).
    var checklistBarPoints: [ChecklistBarPoint] {
        let base = CategoryChart.buildChecklistBarData(
            days: chartDays, categoryId: category.id, fields: category.fields
        )
        return CategoryChart.sliceByPeriod(base, period: selectedPeriod)
    }

    /// Current streak per boolean field, computed over the full loaded history
    /// (not the sliced window), in field order.
    var fieldStreaks: [(field: FieldDTO, streak: Int)] {
        let days = chartDays
        return CategoryChart.booleanFields(category.fields).map { field in
            (
                field: field,
                streak: CategoryChart.currentStreak(
                    days: days,
                    categoryId: category.id,
                    fieldId: field.id,
                    today: todayString
                )
            )
        }
    }

    // MARK: - Loading

    /// Loads this category's entry history (server-side filtered by category id)
    /// and the aggregated table history that backs the chart. The entry list
    /// drives the screen's load state; a table failure only leaves the chart
    /// empty (secondary content) rather than failing the whole screen.
    func load() async {
        // A repeated read keeps what is on screen until its answer.
        if state != .loaded { state = .loading }
        loadsSent += 1
        let load = loadsSent
        guard let api = apiProvider() else {
            state = .failure(Self.notConfiguredMessage)
            return
        }
        do {
            // Side by side: the chart does not wait for the list.
            let range = CategoryChart.chartDateRange(today: now())
            let categoryId = category.id
            var isCurrent = false
            while !isCurrent {
                let changesBefore = changesMade
                async let chart = Self.chartDays(api: api, categoryId: categoryId, range: range)
                let records = try await api.fetchEntries(categoryId: categoryId)
                let days = await chart
                guard load == loadsSent else { return }
                // A record written meanwhile is not in this answer: it would vanish from the screen.
                isCurrent = changesMade == changesBefore
                guard isCurrent else { continue }
                take(records)
                tableDays = days
                changedDays = []
                state = .loaded
            }
        } catch let error as APIClientError {
            if load == loadsSent { state = .failure(error.userMessage) }
        } catch {
            if load == loadsSent { state = .failure("Что-то пошло не так") }
        }
    }

    /// Fetches the widest chart window of the category, ascending by date so period
    /// slicing keeps the most recent days and lines read left-to-right in time.
    private nonisolated static func chartDays(
        api: CategoryChartAPI, categoryId: Int, range: (from: String, to: String)
    ) async -> [TableDayDTO] {
        do {
            let response = try await api.fetchTable(dateFrom: range.from, dateTo: range.to, categoryId: categoryId)
            return response.days.sorted { $0.date < $1.date }
        } catch {
            // Chart is secondary content: a table failure must not fail the
            // whole screen. Drop to an empty chart and log (no PII).
            logger.error("Chart table load failed: \(String(describing: error))")
            return []
        }
    }

    /// Days on which the two lists hold different records.
    private static func daysThatDiffer(_ old: [EntryDTO], _ new: [EntryDTO]) -> Set<String> {
        let before = Dictionary(grouping: old, by: \.entryDate)
        let after = Dictionary(grouping: new, by: \.entryDate)
        return Set(before.keys).union(after.keys).filter { before[$0] != after[$0] }
    }

    // MARK: - Quick-add

    /// Records today's value for the category's first field via generic POST.
    /// A blank value or a category without fields is a no-op. On success the new
    /// entry is inserted at the top of the list and the input is cleared. Returns
    /// true on success.
    func quickAdd() async -> Bool {
        saveErrorMessage = nil
        let trimmed = quickAddValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let field = quickAddField,
              FieldInputValue.isValid(trimmed, type: field.fieldType) else { return false }
        guard let api = requireAPI() as? CategoryDetailAPI else { return false }
        let payload = EntryCreateDTO(
            categoryId: category.id,
            entryDate: todayString,
            notes: nil,
            values: [EntryValueDTO(fieldId: field.id, value: trimmed)]
        )
        do {
            let created = try await api.createEntry(payload)
            // A read that ended first may hold it already.
            entries = [created] + entries.filter { $0.id != created.id }
            quickAddValue = ""
            return true
        } catch let error as APIClientError {
            saveErrorMessage = error.userMessage
            return false
        } catch {
            saveErrorMessage = "Что-то пошло не так"
            return false
        }
    }
}
