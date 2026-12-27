// [review:need-review] PHASE-03/333
// summary: PHASE-03/333 — the latest relapses carry what was written about them
// [review:need-review] PHASE-01/210
// summary: state of the relapse history screen of one avoid category — one read of the server's history, then the analysis and the chart for the chosen period are computed locally from the server's today
import Combine
import Foundation

@MainActor
final class RelapseHistoryViewModel: ObservableObject {
    enum LoadState: Equatable {
        case idle
        case loading
        case loaded
        case failure(String)
    }

    /// How many of the latest relapse days the list spells out.
    static let recentDaysShown = 10

    @Published private(set) var state: LoadState = .idle
    @Published private(set) var history: RelapseHistoryDTO?
    @Published var period: RelapsePeriod = .days30

    /// Replaced when its fields are edited.
    @Published private(set) var category: CategoryDTO
    /// The records behind the relapse days; empty when their read fails, and the days stand without details.
    @Published private var entries: [EntryDTO] = []
    private let apiProvider: () -> RelapseHistoryAPI?
    private var subscription: AnyCancellable?

    init(category: CategoryDTO, apiProvider: @escaping () -> RelapseHistoryAPI?, changes: CategoryChanges? = nil) {
        self.category = category
        self.apiProvider = apiProvider
        subscription = (changes ?? .shared).changed
            .filter { $0.id == category.id }
            .sink { [weak self] changed in
                MainActor.assumeIsolated { self?.category = changed }
            }
    }

    static func live(category: CategoryDTO) -> RelapseHistoryViewModel {
        RelapseHistoryViewModel(category: category, apiProvider: { APIClient.live() })
    }

    func load() async {
        guard let api = apiProvider() else {
            state = .failure(TodayViewModel.notConfiguredMessage)
            return
        }
        if history == nil { state = .loading }
        do {
            async let records = try? api.fetchEntries(categoryId: category.id)
            history = try await api.fetchRelapseHistory(categoryId: category.id)
            entries = await records ?? []
            state = .loaded
        } catch let error as APIClientError {
            state = .failure(error.userMessage)
        } catch {
            state = .failure("Что-то пошло не так")
        }
    }

    /// Week and month windows end on the server's today: the day may end at 04:00, not at midnight.
    var summary: RelapseSummary? {
        history.map {
            RelapseAnalysis.summarize(
                relapseDates: $0.relapseDates, trackedSince: $0.trackedSince, today: $0.today
            )
        }
    }

    var timeline: RelapseTimeline? {
        history.map {
            RelapseAnalysis.timeline(
                relapseDates: $0.relapseDates, trackedSince: $0.trackedSince, today: $0.today,
                period: period
            )
        }
    }

    /// What was written about a relapse day besides the relapse itself — «Что пил: пиво, Сколько: 3» and
    /// the note; nil when there is nothing.
    func details(of day: String) -> String? {
        let mark = FieldRules.relapseField(of: category)?.id
        let lines = entries.filter { $0.entryDate == day && FieldRules.isRelapse($0, of: category) }
            .sorted { $0.id < $1.id }
            .compactMap { entry -> String? in
                // A tick or a bare «1» only repeats that the day is in this list.
                let told = entry.values.filter { value in
                    !(value.value ?? "").isEmpty && value.value != "false"
                        && !(value.fieldId == mark && ["1", "true"].contains(value.value))
                }
                let answers = told.isEmpty ? nil : EntrySummary.line(
                    for: EntryDTO(id: entry.id, categoryId: entry.categoryId, entryDate: day, values: told), category: category
                )
                let line = [answers, entry.notes.flatMap { $0.isEmpty ? nil : $0 }].compactMap { $0 }.joined(separator: " · ")
                return line.isEmpty ? nil : line
            }
        return lines.isEmpty ? nil : lines.joined(separator: "\n")
    }

    /// The latest relapse days, newest first.
    var recentDays: [String] {
        Array((history?.relapseDates ?? []).suffix(Self.recentDaysShown).reversed())
    }
}
