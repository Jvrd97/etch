// [review:need-review] PHASE-03/327
// summary: PHASE-03/327 — the summary is the middle tab and shares the model of Today; More is drawn by groups
// [review:need-review] PHASE-01/274
// [review:need-review] PHASE-01/270 — day jump to the Day model, week start, Life open closure
// [review:need-review] PHASE-01/265 — the «Жизнь» row under More (one screen line)
// [review:need-review] PHASE-01/267 — the «Онбординг» row under More (one screen line) and the first-launch gate (one modifier line)
// [review:need-review] PHASE-01/208, PHASE-03/229, PHASE-03/230, PHASE-03/250
// [review:need-review] PHASE-03/240 — the «Добавки» row under More (one case, one title, one icon, one screen line)
// [review:need-review] PHASE-01/216 — the Goals screen line under More
// [review:need-review] PHASE-01/268 — the Health tab opens the metrics list (the pump screen is one row away)
// summary: root tab bar (Today, Day, Chat, Health, More) — each tab owns one NavigationStack, More lists the remaining screens (+ the Неделя row under More, #229; the More stack hands its pushed screens a hold/release by token, so several instances of one screen cannot lift each other's block, #250)
import SwiftUI

/// The app's root: one `NavigationStack` per tab, screens never create their own.
struct RootView: View {
    @State private var navigation = AppNavigation()
    @State private var summaryRetainer = DailySummaryRetainer()
    /// Owned here so a jump from Life can send the Day tab to a date.
    @StateObject private var dayModel = DayViewModel.live()
    /// Owned here so an answer keeps arriving whatever happens to the Chat tab.
    @StateObject private var chatModel = ChatViewModel.live()
    /// Owned here because the summary shows the same day: a tap on Today is counted there at once.
    @StateObject private var todayModel = TodayViewModel.live()
    /// The workout of the phone's day, shared by Today and the summary; the Day tab reads its own date.
    @ObservedObject private var workoutModel = WorkoutPlanViewModel.today
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        TabView(selection: $navigation.selectedTab) {
            ForEach(AppTab.allCases) { tab in
                content(for: tab)
                    .tabItem { Label(tab.title, systemImage: tab.systemImage) }
                    .tag(tab)
            }
        }
        .tint(DS.Palette.lime)
        // The app speaks Russian whatever the phone does: dates of charts and pickers follow it.
        .environment(\.locale, Locale(identifier: "ru_RU"))
        .onChange(of: navigation.dayJump) { _, jump in
            if let jump, dayModel.select(date: jump.value) { Task { await dayModel.show(date: jump.value) } }
        }
        .onChange(of: scenePhase) { old, new in
            // The tabs stay alive in the background, so nothing else tells them that a night has passed.
            guard DayView.shouldReread(from: old, to: new) else { return }
            Task { await todayModel.appear() }
            Task { await workoutModel.follow(day: todayModel.todayString) }
        }
        .onboardingGate { navigation.open(.more(.categories)) }
    }

    @ViewBuilder
    private func content(for tab: AppTab) -> some View {
        switch tab {
        case .today:
            NavigationStack { TodayView(viewModel: todayModel, workout: workoutModel) }
        case .day:
            NavigationStack { DayView(viewModel: dayModel) }
        case .chat:
            NavigationStack { ChatView(viewModel: chatModel) }
        case .summary:
            NavigationStack { DashboardView(viewModel: .live(), today: todayModel, workout: workoutModel) { navigation.open($0) } }
        case .more:
            NavigationStack(path: Binding(get: { navigation.morePath }, set: { navigation.setMorePath($0) })) {
                MoreList()
                    .navigationDestination(for: MoreDestination.self) { screen(for: $0) }
            }
            .environment(
                \.moreLeaveHold,
                MoreLeaveHold(
                    // Only a real change touches the state: a write that changes nothing still redraws the root.
                    hold: { if !navigation.moreLeaveHolders.contains($0) { navigation.holdMoreLeave($0) } },
                    release: { if navigation.moreLeaveHolders.contains($0) { navigation.releaseMoreLeave($0) } }
                )
            )
        }
    }

    @ViewBuilder
    private func screen(for destination: MoreDestination) -> some View {
        switch destination {
        case .health:
            HealthMetricsView(viewModel: .live())
        case .quickMarks:
            QuickMarksView()
        case .dailySummary:
            DailySummaryView(retainer: summaryRetainer)
        case .week:
            WeekView(startIso: navigation.weekStart)
        case .supplements:
            SupplementsView()
        case .goals:
            GoalsView()
        case .roles:
            RolesView()
        case .categories:
            CategoriesView(viewModel: .live())
        case .table:
            TableView(viewModel: .live())
        case .entries:
            EntriesView(viewModel: .live())
        case .journal:
            JournalView(viewModel: .live())
        case .insights:
            InsightsView(viewModel: .live())
        case .life:
            LifeView { navigation.open($0) }
        case .onboarding:
            OnboardingView { navigation.open(.more(.categories)) }
        case .settings:
            SettingsView()
        }
    }
}

/// Root of the More tab: every screen that has no tab of its own.
private struct MoreList: View {
    var body: some View {
        List(MoreGroup.allCases) { group in
            Section(group.title) {
                ForEach(group.screens) { destination in
                    NavigationLink(value: destination) {
                        Label {
                            Text(destination.title).foregroundStyle(DS.Palette.textPrimary)
                        } icon: {
                            Image(systemName: destination.systemImage).foregroundStyle(DS.Palette.lime)
                        }
                    }
                }
            }
            .listRowBackground(DS.Palette.card)
        }
        .navigationTitle(AppTab.more.title)
        // Inline, and inherited by every screen pushed here: on the iOS 26 simulator a
        // large title of a scrolling screen that was not on screen at launch renders
        // blank (the baseline History tab shows the same); inline titles render.
        .navigationBarTitleDisplayMode(.inline)
        .dsScreenBackground()
    }
}
