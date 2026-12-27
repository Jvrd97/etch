// [review:need-review] PHASE-03/304
// summary: Dashboard screen by the accepted mock-up — the Неделя/Месяц switch, the window's dates, the cached-answer note, then the three rings, streaks, health state, bests, workout dynamics, insight and the nutrition placeholder; loading, a Russian error with «Повторить», pull to refresh in place
// [review:need-review] PHASE-03/327
// summary: PHASE-03/327 — the middle tab «Сводка»: the day of Today with its ring on top, then the period; the health card leads to the Health screen
// [review:need-review] PHASE-03/310
// summary: PHASE-03/310 — the cached period is drawn before the first frame and on the switch
import SwiftUI

struct DashboardView: View {
    @StateObject private var viewModel: DashboardViewModel
    @ObservedObject private var today: TodayViewModel
    @ObservedObject private var workout: WorkoutPlanViewModel

    /// The insight card leads to the reports under More.
    private let onNavigate: (AppDestination) -> Void
    @Environment(\.scenePhase) private var scenePhase

    init(viewModel: DashboardViewModel, today: TodayViewModel, workout: WorkoutPlanViewModel, onNavigate: @escaping (AppDestination) -> Void) {
        _viewModel = StateObject(wrappedValue: viewModel)
        self.today = today
        self.workout = workout
        self.onNavigate = onNavigate
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: DS.Spacing.lg) {
                todayCard
                WorkoutPlanCard(model: workout, day: today.todayString)
                DSSectionHeader(title: "За период")
                periodSwitch
                content
            }
            .padding(DS.Spacing.lg)
        }
        .refreshable {
            async let period: Void = viewModel.refresh()
            async let day: Void = today.load()
            async let training: Void = workout.show(date: today.todayString)
            _ = await (period, day, training)
        }
        .navigationTitle(AppTab.summary.title)
        .navigationBarTitleDisplayMode(.inline)
        .dsScreenBackground()
        .onAppear {
            viewModel.showCached()
            today.showCached()
        }
        .task {
            async let period: Void = viewModel.appear()
            async let day: Void = today.appear()
            _ = await (period, day)
        }
        .onChange(of: scenePhase) { old, new in
            if DayView.shouldReread(from: old, to: new) { Task { await viewModel.appear() } }
        }
    }

    /// The day as Today counts it; a tap leads there.
    @ViewBuilder
    private var todayCard: some View {
        if today.state == .loaded {
            Button { onNavigate(.tab(.today)) } label: {
                Card { TodayGlanceHeader(day: today.todayString, progress: today.progress) }
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityHint("Открыть «Сегодня»")
        }
    }

    private var periodSwitch: some View {
        Picker("Период", selection: Binding(
            get: { viewModel.period },
            set: { new in if viewModel.switchTo(new) { Task { await viewModel.appear() } } }
        )) {
            ForEach(DashboardPeriod.allCases, id: \.self) { period in
                Text(DashboardFormat.periodTitle(period)).tag(period)
            }
        }
        .pickerStyle(.segmented)
    }

    @ViewBuilder
    private var content: some View {
        switch viewModel.state {
        case .idle, .loading:
            NeonLoader(label: "Загружаю сводку")
                .frame(minHeight: 280)
        case .failure(let message):
            failure(message)
        case .loaded:
            if let summary = viewModel.summary {
                cards(summary)
            }
        }
    }

    private func failure(_ message: String) -> some View {
        VStack(spacing: DS.Spacing.lg) {
            Image(systemName: "wifi.exclamationmark")
                .font(.largeTitle)
                .foregroundStyle(DS.Palette.textSecondary)
                .accessibilityHidden(true)
            Text(message)
                .font(.body)
                .foregroundStyle(DS.Palette.textSecondary)
                .multilineTextAlignment(.center)
            Button(DashboardFormat.retryTitle) { Task { await viewModel.load() } }
                .buttonStyle(LimeButtonStyle())
                .fixedSize()
        }
        .frame(maxWidth: .infinity, minHeight: 280)
    }

    @ViewBuilder
    private func cards(_ summary: DashboardSummaryDTO) -> some View {
        statusLines(summary)
        DashboardRingsCard(scores: summary.scores)
        DashboardStreaksCard(streaks: summary.streaks)
        NavigationLink {
            HealthMetricsView(viewModel: .live())
        } label: {
            DashboardHealthCard(metrics: summary.health).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityHint("Открыть «Здоровье»")
        .accessibilityIdentifier("summary.health")
        DashboardBestsCard(bests: summary.bests, period: viewModel.period, today: summary.today)
        DashboardWorkoutsCard(workouts: summary.workouts)
        DashboardInsightCard(insight: summary.insight, period: viewModel.period) { onNavigate(.more(.insights)) }
        DashboardNutritionCard()
    }

    /// The window's dates, and an honest note when the numbers are an old copy or a refresh failed.
    private func statusLines(_ summary: DashboardSummaryDTO) -> some View {
        VStack(alignment: .leading, spacing: DS.Spacing.xs) {
            Text(DashboardFormat.rangeText(from: summary.from, to: summary.to))
                .font(.footnote)
                .foregroundStyle(DS.Palette.textSecondary)
            if let asOf = viewModel.offlineAsOf {
                Text(DashboardFormat.staleText(asOf))
                    .font(.footnote)
                    .foregroundStyle(DashboardPalette.amber)
            }
            if let problem = viewModel.refreshError {
                Text(problem)
                    .font(.footnote)
                    .foregroundStyle(DashboardPalette.amber)
            }
        }
    }
}
