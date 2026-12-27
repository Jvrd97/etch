// [review:need-review] PHASE-03/333
// summary: PHASE-03/333 — «Отметить дни» opens the calendar for several days at once; the latest relapses show what was written about them and open for a change
// [review:need-review] PHASE-01/210
// summary: relapse history of an avoid category (pushed from the streak card) — current and best streak, last relapse, relapse days in the last 7 and 30 days from the server's today, average gap, trend against the month before, a Swift Charts history for the chosen period, the weekday split and the latest relapse days
import Charts
import SwiftUI

struct RelapseHistoryView: View {
    /// The days the marking sheet opens with.
    private struct Marking: Identifiable {
        let days: Set<String>
        var id: String { days.sorted().joined() }
    }

    @StateObject private var viewModel: RelapseHistoryViewModel
    @State private var marking: Marking?

    init(viewModel: @autoclosure @escaping () -> RelapseHistoryViewModel) {
        _viewModel = StateObject(wrappedValue: viewModel())
    }

    var body: some View {
        content
            .navigationTitle(viewModel.category.name)
            .navigationBarTitleDisplayMode(.inline)
            .dsScreenBackground()
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Button { marking = Marking(days: []) } label: {
                        Label("Отметить дни", systemImage: "calendar.badge.plus")
                    }
                    .accessibilityIdentifier("relapses.mark.toolbar")
                }
            }
            .task { await viewModel.load() }
            .sheet(item: $marking) { marking in
                MarkDaysSheet(viewModel: .live(category: viewModel.category, days: marking.days)) {
                    Task { await viewModel.load() }
                }
            }
    }

    @ViewBuilder
    private var content: some View {
        switch viewModel.state {
        case .idle, .loading:
            NeonLoader(label: "Загружаю")
        case .failure(let message):
            DSErrorState(message: message) {
                Task { await viewModel.load() }
            }
        case .loaded:
            if let history = viewModel.history, let summary = viewModel.summary {
                ScrollView {
                    VStack(alignment: .leading, spacing: DS.Spacing.lg) {
                        statsCard(history: history, summary: summary)
                        Button { marking = Marking(days: []) } label: {
                            Label("Отметить дни", systemImage: "calendar.badge.plus")
                                .font(DS.Typography.card)
                                .foregroundStyle(DS.Palette.lime)
                                .frame(maxWidth: .infinity, minHeight: 48)
                                .background(DS.Palette.lime.opacity(0.12), in: Capsule())
                                .contentShape(Capsule())
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("relapses.mark")
                        trendLine(summary.trend)
                        chartCard
                        weekdayCard(summary: summary)
                        recentCard
                    }
                    .padding(DS.Spacing.lg)
                }
                .refreshable { await viewModel.load() }
            }
        }
    }

    // MARK: Numbers

    private func statsCard(history: RelapseHistoryDTO, summary: RelapseSummary) -> some View {
        let stats: [(String, String)] = [
            ("Текущая серия", RelapseAnalysis.formatDayCount(history.currentStreak)),
            ("Лучшая серия", RelapseAnalysis.formatDayCount(history.bestStreak)),
            (
                "Последний срыв",
                history.lastRelapseDate.map(RelapseAnalysis.formatDay) ?? "не было"
            ),
            ("Срывов за \(RelapseAnalysis.weekDays) дней", String(summary.lastWeek)),
            ("Срывов за \(RelapseAnalysis.monthDays) дней", String(summary.lastMonth)),
            (
                "Средний промежуток",
                summary.averageGapDays.map(RelapseAnalysis.formatGap) ?? "—"
            ),
        ]
        return Card {
            VStack(alignment: .leading, spacing: DS.Spacing.md) {
                LazyVGrid(
                    columns: [GridItem(.flexible()), GridItem(.flexible())],
                    alignment: .leading, spacing: DS.Spacing.lg
                ) {
                    ForEach(stats, id: \.0) { stat in
                        VStack(alignment: .leading, spacing: DS.Spacing.xs) {
                            Text(stat.0)
                                .font(DS.Typography.caption)
                                .foregroundStyle(DS.Palette.textSecondary)
                            Text(stat.1)
                                .font(DS.Typography.section)
                                .foregroundStyle(DS.Palette.textPrimary)
                                .monospacedDigit()
                        }
                    }
                }
                Text("Срыв считается по дням: несколько за один день — один день со срывом.")
                    .font(DS.Typography.caption)
                    .foregroundStyle(DS.Palette.textSecondary)
            }
        }
    }

    @ViewBuilder
    private func trendLine(_ trend: RelapseTrend) -> some View {
        switch trend {
        case .notEnoughData:
            Text("Тренд появится, когда история охватит \(RelapseAnalysis.monthDays * 2) дней.")
                .font(DS.Typography.body)
                .foregroundStyle(DS.Palette.textSecondary)
        case .fewer(let current, let previous):
            Label("Реже, чем месяц назад: \(current) против \(previous)", systemImage: "arrow.down.right")
                .foregroundStyle(DS.Palette.success)
        case .more(let current, let previous):
            Label("Чаще, чем месяц назад: \(current) против \(previous)", systemImage: "arrow.up.right")
                .foregroundStyle(DS.Palette.danger)
        case .same(let current, _):
            Label("Так же, как месяц назад: \(current)", systemImage: "equal")
                .foregroundStyle(DS.Palette.textSecondary)
        }
    }

    // MARK: Chart

    private var chartCard: some View {
        Card {
            VStack(alignment: .leading, spacing: DS.Spacing.md) {
                Picker("Период", selection: $viewModel.period) {
                    ForEach(RelapsePeriod.allCases) { period in
                        Text(period.title).tag(period)
                    }
                }
                .pickerStyle(.segmented)
                if let timeline = viewModel.timeline {
                    Chart(timeline.buckets) { bucket in
                        BarMark(
                            x: .value("Дата", Self.date(of: bucket.start), unit: unit(of: timeline)),
                            y: .value("Дней со срывом", bucket.relapseDays)
                        )
                        .foregroundStyle(DS.Palette.danger)
                    }
                    .chartYAxis {
                        AxisMarks(values: .automatic(desiredCount: 3)) { _ in
                            AxisGridLine()
                            AxisValueLabel()
                        }
                    }
                    .frame(height: 160)
                    .accessibilityLabel(chartSummary(timeline))
                }
            }
        }
    }

    private func unit(of timeline: RelapseTimeline) -> Calendar.Component {
        timeline.granularity == .day ? .day : .weekOfYear
    }

    private func chartSummary(_ timeline: RelapseTimeline) -> String {
        let total = timeline.buckets.map(\.relapseDays).reduce(0, +)
        return "График срывов, \(viewModel.period.title): \(total) дней со срывом"
    }

    /// A bucket's first day at UTC noon: the chart groups by calendar unit and noon keeps the day
    /// away from a midnight edge in any zone.
    private static func date(of iso: String) -> Date {
        let seconds = RelapseAnalysis.dayNumber(of: iso) * 86_400 + 43_200
        return Date(timeIntervalSince1970: TimeInterval(seconds))
    }

    // MARK: Weekdays and latest days

    private func weekdayCard(summary: RelapseSummary) -> some View {
        let busiest = max(1, summary.weekdays.max() ?? 1)
        return Card {
            VStack(alignment: .leading, spacing: DS.Spacing.md) {
                Text("По дням недели")
                    .font(DS.Typography.card)
                    .foregroundStyle(DS.Palette.textPrimary)
                ForEach(Array(RelapseAnalysis.weekdayLabels.enumerated()), id: \.offset) { index, label in
                    let count = summary.weekdays[index]
                    HStack(spacing: DS.Spacing.md) {
                        Text(label)
                            .font(DS.Typography.caption)
                            .foregroundStyle(DS.Palette.textSecondary)
                            .frame(width: 28, alignment: .leading)
                        GeometryReader { proxy in
                            Capsule()
                                .fill(DS.Palette.danger)
                                .frame(width: proxy.size.width * CGFloat(count) / CGFloat(busiest))
                        }
                        .frame(height: 8)
                        Text("\(count)")
                            .font(DS.Typography.caption)
                            .foregroundStyle(DS.Palette.textPrimary)
                            .monospacedDigit()
                            .frame(width: 28, alignment: .trailing)
                    }
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("\(label): \(count)")
                }
            }
        }
    }

    private var recentCard: some View {
        Card {
            VStack(alignment: .leading, spacing: DS.Spacing.sm) {
                Text("Последние срывы")
                    .font(DS.Typography.card)
                    .foregroundStyle(DS.Palette.textPrimary)
                if viewModel.recentDays.isEmpty {
                    Text("Срывов не было")
                        .foregroundStyle(DS.Palette.textSecondary)
                } else {
                    ForEach(viewModel.recentDays, id: \.self) { day in
                        Button { marking = Marking(days: [day]) } label: {
                            HStack(spacing: DS.Spacing.sm) {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("\(RelapseAnalysis.formatDay(day)), \(RelapseAnalysis.formatWeekday(day))")
                                        .font(DS.Typography.body)
                                        .foregroundStyle(DS.Palette.textPrimary)
                                    if let details = viewModel.details(of: day) {
                                        Text(details)
                                            .font(DS.Typography.caption)
                                            .foregroundStyle(DS.Palette.textSecondary)
                                            .multilineTextAlignment(.leading)
                                    }
                                }
                                Spacer(minLength: 0)
                                Image(systemName: "pencil")
                                    .foregroundStyle(DS.Palette.textDisabled)
                            }
                            .frame(minHeight: 44)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityHint("Открыть и поправить")
                        .accessibilityIdentifier("relapses.day.\(day)")
                    }
                }
            }
        }
    }
}
