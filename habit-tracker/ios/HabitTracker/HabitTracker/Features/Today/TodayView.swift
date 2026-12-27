// [review:need-review] PHASE-03/333, PHASE-03/336, PHASE-03/338
// summary: PHASE-03/333 — an avoid card marks any number of days and opens the recorded relapse in the same sheet; PHASE-03/336, PHASE-03/338 — a card glides to its new place over the others when a record changes the order; a search line over the habits leaves only what it found
// [review:need-review] PHASE-01/32-ios-lime-tech-design-pass, PHASE-01/38-ios-avoid-streaks, PHASE-01/11-ios-read-cache, PHASE-01/12-ios-offline-queue, PHASE-01/208, PHASE-01/210, PHASE-01/213, PHASE-03/227, PHASE-03/225, PHASE-03/263, PHASE-03/294
// summary: PHASE-03/294 round 3 — the plus is never disabled (a switched-off button hands its touch to the card and the second tap of a quick double press opened the form), a ticked box shows «сделано» and a second tap writes nothing, the row body is one VoiceOver button
// summary: PHASE-03/294 — the plus of a habit row is its own button (adds the step, ticks the box, or opens the one-field sheet) and the row body still opens the form; «Когда?» on an avoid card records a relapse on a chosen day
// summary: PHASE-03/263 — the empty screen shows the refresh failure line
// summary: Today screen — quick-mark buttons first (they take over the legacy cards of their categories), avoid streak cards with a one-tap Happened that leads to the relapse history, habit cards with the quick-entry sheet, a card opens the day's sets and records; offline banner atop when data came from the read cache, and the shared offline-queue strip (waiting and not-sent writes of every screen)
// [review:need-review] PHASE-03/310
// summary: PHASE-03/310 — the cached day and buttons are drawn before the first frame, and coming back to the tab reads again only what is not recent
// [review:need-review] PHASE-03/327
// [review:need-review] PHASE-03/328 — the workout of the day under the voice button
// summary: PHASE-03/327 — the date, what is left and the ring of the day on top; every card carries two weeks of bars that open its chart, the toolbar opens all charts; one card language with an icon tile; a ticked box goes quiet; words in Russian
// [review:need-review] PHASE-03/316
// summary: PHASE-03/316 — the plus is never dimmed (every press counts), the card's «ждёт» tag follows writes that wait
import SwiftUI

/// What a card of Today opened: the day of one category — its sets (when a button answers for it)
/// and its records. The category is nil for a button whose category is not an active one: there are
/// sets to show and no category to add a record to.
struct DaySheetTarget: Identifiable {
    let categoryID: Int
    let title: String
    let category: CategoryDTO?
    let mark: QuickMarkDTO?

    var id: Int { categoryID }
}

/// The habit whose days are being marked and the days the sheet opens with.
private struct DayMarking: Identifiable {
    let category: CategoryDTO
    let days: Set<String>

    var id: Int { category.id }
}

struct TodayView: View {
    @StateObject private var viewModel: TodayViewModel
    @StateObject private var quickMarks: QuickMarksViewModel
    @ObservedObject private var workout: WorkoutPlanViewModel
    @State private var selectedCategory: CategoryDTO?
    @State private var daySheet: DaySheetTarget?
    @State private var fieldCategory: CategoryDTO?
    @State private var marking: DayMarking?
    @State private var query = ""
    @State private var isSearching = false
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(viewModel: TodayViewModel, workout: WorkoutPlanViewModel, quickMarks: QuickMarksViewModel? = nil) {
        self.workout = workout
        _viewModel = StateObject(wrappedValue: viewModel)
        _quickMarks = StateObject(wrappedValue: quickMarks ?? .live())
    }

    var body: some View {
        VStack(spacing: 0) {
            if let offlineAsOf = viewModel.offlineAsOf {
                OfflineBanner(updatedAt: offlineAsOf)
            }
            OutboxQueueBar(queue: OutboxLive.shared)
            content
        }
        .navigationTitle(AppTab.today.title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                NavigationLink {
                    ChartsView(viewModel: .live())
                } label: {
                    Label("Графики", systemImage: "chart.bar.xaxis")
                }
                .accessibilityIdentifier("today.charts")
            }
        }
        .dsScreenBackground()
        .onAppear {
            // Before the first frame: the cached day is drawn instead of the loader.
            viewModel.showCached()
            quickMarks.showCached()
        }
        .task {
            // A tap or an undo moved the day of a category: read its records and streak again.
            quickMarks.onDayChanged = { [weak viewModel] categoryID in
                Task { await viewModel?.reloadAfterMark(categoryID: categoryID) }
            }
            async let today: Void = viewModel.appear()
            async let marks: Void = quickMarks.appear()
            _ = await (today, marks)
            await viewModel.loadTrendsIfMissing()
        }
        .onReturnFromBackground {
            // The day and the workout are read by the root, which shares them with the summary.
            Task { await quickMarks.appear() }
        }
        .sheet(item: $selectedCategory) { category in
            QuickEntrySheet(category: category, viewModel: viewModel)
        }
        .sheet(item: $daySheet) { target in
            TodayDaySheet(target: target, viewModel: viewModel, quickMarks: quickMarks)
        }
        .sheet(item: $fieldCategory) { category in
            QuickFieldSheet(category: category, viewModel: viewModel)
        }
        .sheet(item: $marking) { marking in
            MarkDaysSheet(viewModel: .live(category: marking.category, days: marking.days))
        }
        .onReceive(CategoryChanges.shared.records) { _ in
            // The totals on the quick buttons count the same records.
            Task { await quickMarks.load() }
        }
    }

    private func reload() async {
        async let today: Void = viewModel.load()
        async let marks: Void = quickMarks.load()
        async let training: Void = workout.show(date: viewModel.todayString)
        _ = await (today, marks, training)
    }

    @ViewBuilder
    private var content: some View {
        switch viewModel.state {
        case .idle, .loading:
            NeonLoader(label: "Загружаю день")
        case .failure(let message):
            DSErrorState(message: message) {
                Task { await reload() }
            }
        case .loaded:
            categoryList
        }
    }

    /// Avoid categories get the streak card, a category a button answers for loses its legacy
    /// card (two ways to add to one field on one screen is one too many), checklist categories keep
    /// theirs.
    private var plainCategories: [CategoryDTO] {
        let covered = quickMarks.coveredCategoryIDs
        return viewModel.categories.filter { category in
            !category.isAvoid && (category.isChecklist || !covered.contains(category.id))
        }
    }

    private var avoidCategories: [CategoryDTO] {
        viewModel.categories.filter(\.isAvoid)
    }

    /// The habits of the search: also the ones a quick button answers for, which have no card otherwise.
    private var found: [CategoryDTO] {
        viewModel.categories.filter { HabitSearch.matches($0.name, query) }
    }

    @ViewBuilder
    private var categoryList: some View {
        if viewModel.categories.isEmpty && quickMarks.marks.isEmpty {
            VStack(spacing: 0) {
                VoiceDayButton { Task { await reload() } }
                    .padding(.horizontal, DS.Spacing.lg)
                    .padding(.top, DS.Spacing.lg)
                if let message = viewModel.saveErrorMessage {
                    Text(message)
                        .font(DS.Typography.caption)
                        .foregroundStyle(DS.Palette.danger)
                        .padding(.horizontal, DS.Spacing.lg)
                        .padding(.top, DS.Spacing.md)
                        .accessibilityIdentifier("today.error")
                }
                DSEmptyState(
                    title: "Привычек пока нет",
                    systemImage: "checkmark.circle",
                    message: "Добавьте категорию: «Ещё» → «Категории»."
                )
            }
        } else {
            ScrollViewReader { page in
                ScrollView {
                    VStack(alignment: .leading, spacing: DS.Spacing.lg) {
                        if !isSearching {
                            TodayGlanceHeader(day: viewModel.todayString, progress: viewModel.progress)
                        }
                        if let message = viewModel.saveErrorMessage {
                            Text(message)
                                .font(DS.Typography.caption)
                                .foregroundStyle(DS.Palette.danger)
                                .accessibilityIdentifier("today.error")
                        }
                        if !isSearching { sectionsAboveHabits }
                        if !viewModel.categories.isEmpty { habits }
                    }
                    .padding(DS.Spacing.lg)
                }
                .scrollDismissesKeyboard(.interactively)
                .refreshable {
                    await reload()
                }
                // What stands above the habits leaves and comes back: the page stays at the habits.
                .onChange(of: isSearching) { page.scrollTo(Self.habitsAnchor, anchor: .top) }
            }
        }
    }

    @ViewBuilder
    private var sectionsAboveHabits: some View {
        VoiceDayButton { Task { await reload() } }
        WorkoutPlanCard(model: workout, day: viewModel.todayString)
        if !quickMarks.marks.isEmpty {
            DSSectionHeader(title: "Быстрые отметки")
            QuickMarksSection(viewModel: quickMarks) { openDaySheet(for: $0) }
        }
        if !avoidCategories.isEmpty {
            DSSectionHeader(title: "Без срывов")
            if let message = viewModel.streaksError {
                Text(message)
                    .font(DS.Typography.caption)
                    .foregroundStyle(DS.Palette.textSecondary)
            }
            ForEach(avoidCategories) { category in
                avoidStreakCard(category)
            }
        }
    }

    private static let habitsAnchor = "habits"

    /// The habits under their search line. A search leaves only the line and what it found, so the
    /// results are above the keyboard.
    @ViewBuilder
    private var habits: some View {
        let shown = isSearching ? found.filter { !$0.isAvoid } : plainCategories
        let shownAvoid = isSearching ? found.filter(\.isAvoid) : []
        DSSectionHeader(title: "Привычки")
            .id(Self.habitsAnchor)
        HabitSearchField(query: $query, isOpen: $isSearching)
        if isSearching, shown.isEmpty, shownAvoid.isEmpty { HabitSearchEmpty() }
        VStack(alignment: .leading, spacing: DS.Spacing.lg) {
            ForEach(shown) { category in
                categoryCard(category)
                    // The card that moves goes over the ones that make room for it.
                    .zIndex(viewModel.movedCategoryID == category.id ? 1 : 0)
            }
        }
        // Only a new order glides: the results of a search stand where they are at once.
        .animation(reduceMotion ? nil : DS.Motion.reorder, value: viewModel.categories.map(\.id))
        ForEach(shownAvoid) { category in
            avoidStreakCard(category)
        }
    }

    private func openDaySheet(for mark: QuickMarkDTO) {
        let category = viewModel.categories.first { $0.id == mark.categoryId }
        daySheet = DaySheetTarget(
            categoryID: mark.categoryId, title: category?.name ?? mark.label, category: category,
            mark: mark
        )
    }

    private func openDaySheet(for category: CategoryDTO) {
        let mark = quickMarks.marks.first { $0.categoryId == category.id }
        daySheet = DaySheetTarget(
            categoryID: category.id, title: category.name, category: category, mark: mark
        )
    }

    // MARK: Avoid streak card

    /// Lime "N дней" readout with the best streak underneath. The header leads to the
    /// relapse history; "It happened" records a relapse in one tap, whatever fields the category has.
    private func avoidStreakCard(_ category: CategoryDTO) -> some View {
        let streak = viewModel.streak(forCategory: category.id)
        let relapse = viewModel.relapseState(forCategory: category.id)
        return Card {
            VStack(alignment: .leading, spacing: DS.Spacing.md) {
                NavigationLink {
                    RelapseHistoryView(viewModel: .live(category: category))
                } label: {
                    DSAdaptiveRow(spacing: DS.Spacing.md) {
                        DSIconTile(icon: category.icon, name: category.name, colorHex: category.color)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(category.name)
                                .font(DS.Typography.card)
                                .foregroundStyle(DS.Palette.textPrimary)
                            if let streak {
                                Text("рекорд \(TodayView.formatDays(streak.bestStreak))")
                                    .font(DS.Typography.caption)
                                    .foregroundStyle(DS.Palette.textSecondary)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        Text(streak.map { TodayView.formatDays($0.currentStreak) } ?? "—")
                            .font(.system(.title, design: .rounded).weight(.bold))
                            .monospacedDigit()
                            .foregroundStyle(DS.Palette.lime)
                            .lineLimit(1)
                            .minimumScaleFactor(0.6)
                        if !typeSize.isAccessibilitySize {
                            Image(systemName: "chevron.right")
                                .font(DS.Typography.caption)
                                .foregroundStyle(DS.Palette.textDisabled)
                        }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("\(category.name): история срывов")

                DSAdaptiveRow(spacing: DS.Spacing.sm) {
                    Button {
                        Task { await viewModel.recordRelapse(categoryID: category.id) }
                    } label: {
                        pill("Сорвался", color: DS.Palette.danger)
                    }
                    .buttonStyle(.plain)
                    .disabled(isBusy(relapse))
                    .accessibilityIdentifier("avoid.happened.\(category.id)")
                    Button {
                        marking = DayMarking(category: category, days: [])
                    } label: {
                        pill("Отметить дни", color: DS.Palette.lime)
                    }
                    .buttonStyle(.plain)
                    .disabled(isBusy(relapse))
                    .accessibilityIdentifier("avoid.when.\(category.id)")
                    Button {
                        openDaySheet(for: category)
                    } label: {
                        pill("Записи", color: DS.Palette.textSecondary)
                    }
                    .buttonStyle(.plain)
                }

                relapseFollowUp(relapse, category: category)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func pill(_ title: String, color: Color) -> some View {
        Text(title)
            .font(DS.Typography.caption)
            .foregroundStyle(color)
            .padding(.horizontal, DS.Spacing.md)
            .frame(minHeight: 34)
            .background(color.opacity(0.12), in: Capsule())
            .frame(minHeight: 44)
            .contentShape(Rectangle())
    }

    private func isBusy(_ state: TodayViewModel.RelapseState) -> Bool {
        switch state {
        case .recording, .undoing: return true
        case .idle, .recorded: return false
        }
    }

    /// After the tap: what was written, with undo of this screen's own relapse and optional details.
    @ViewBuilder
    private func relapseFollowUp(
        _ state: TodayViewModel.RelapseState, category: CategoryDTO
    ) -> some View {
        switch state {
        case .idle, .recording:
            EmptyView()
        case .recorded(let recorded), .undoing(let recorded):
            HStack(spacing: DS.Spacing.sm) {
                Text(relapseLine(recorded))
                    .font(DS.Typography.caption)
                    .foregroundStyle(DS.Palette.textPrimary)
                Spacer()
                Button("Подробнее") { marking = DayMarking(category: category, days: [recorded.entry.entryDate]) }
                    .font(DS.Typography.caption)
                    .disabled(isBusy(state))
                if recorded.created {
                    Button("Отменить") {
                        Task { await viewModel.undoRelapse(categoryID: category.id) }
                    }
                    .font(DS.Typography.caption)
                    .disabled(isBusy(state))
                    .accessibilityIdentifier("avoid.undo.\(category.id)")
                }
            }
        }
    }

    private func relapseLine(_ recorded: RelapseRecordedDTO) -> String {
        let base = recorded.created ? "Срыв записан" : "Срыв уже записан"
        guard recorded.entry.entryDate != viewModel.todayString else { return base }
        return "\(base): \(RelapseAnalysis.formatDay(recorded.entry.entryDate))"
    }

    /// Streak length with the right Russian form: «1 день», «3 дня», «42 дня», «11 дней».
    static func formatDays(_ days: Int) -> String {
        DashboardFormat.days(days)
    }

    // MARK: Habit card

    /// The size of the plus: a thumb hits it without opening the row.
    private static let quickAddIconSize: CGFloat = 32
    private static let quickAddHitSize: CGFloat = 48

    /// A category counted in one number gets the input row of the web card; every other kind keeps the
    /// row with the plus.
    @ViewBuilder
    private func categoryCard(_ category: CategoryDTO) -> some View {
        if let field = TodayQuickAdd.numberField(for: category) {
            TodayNumberCard(
                category: category, field: field, summary: todaySummary(for: category),
                hasEntries: hasEntries(category), hasPending: hasPendingEntry(category),
                trend: viewModel.trends[category.id] ?? [], viewModel: viewModel
            ) { openDaySheet(for: category) }
        } else {
            habitCard(category)
        }
    }

    /// The whole card, its padding included, opens the day's records with the history under them (the
    /// form is the sheet's «Добавить»); the plus inside it is a button of its own and takes its taps first.
    private func habitCard(_ category: CategoryDTO) -> some View {
        let isTicked = viewModel.isTicked(categoryID: category.id)
        return Card {
            DSAdaptiveRow(spacing: DS.Spacing.sm) {
                HStack(spacing: DS.Spacing.md) {
                    DSIconTile(icon: category.icon, name: category.name, colorHex: category.color)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(category.name)
                            .font(DS.Typography.card)
                            .foregroundStyle(isTicked ? DS.Palette.textSecondary : DS.Palette.textPrimary)
                            .lineLimit(typeSize.isAccessibilitySize ? nil : 2)
                        // A ticked box says «сделано»; its raw «true» would only crowd the name.
                        Text(isTicked ? "сделано" : todaySummary(for: category))
                            .font(DS.Typography.caption)
                            .foregroundStyle(hasEntries(category) ? DS.Palette.lime : DS.Palette.textSecondary)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 0)
                    if hasPendingEntry(category) {
                        PendingRowTag()
                    }
                }
                .frame(minHeight: Self.quickAddHitSize)
                // One element for VoiceOver that opens the form; the plus beside it is another one.
                .accessibilityElement(children: .combine)
                .accessibilityAddTraits(.isButton)
                .accessibilityAction { openDaySheet(for: category) }
                .accessibilityIdentifier("today.card.\(category.id)")
                HStack(spacing: DS.Spacing.sm) {
                    ChartJumpButton(category: category, values: viewModel.trends[category.id] ?? [])
                    if typeSize.isAccessibilitySize { Spacer(minLength: 0) }
                    quickAddButton(category)
                }
            }
        }
        .contentShape(Rectangle())
        .onTapGesture { openDaySheet(for: category) }
    }

    /// What the plus does is `TodayQuickAdd`'s call: add the step, ask for the amount, or open the form.
    private func quickAddButton(_ category: CategoryDTO) -> some View {
        let plan = TodayQuickAdd.plan(for: category)
        let isTicked = viewModel.isTicked(categoryID: category.id)
        return Button {
            switch plan {
            case .step, .check:
                Task { await viewModel.quickAdd(categoryID: category.id) }
            case .amountSheet, .textSheet:
                fieldCategory = category
            case .fullForm:
                selectedCategory = category
            }
        } label: {
            HStack(spacing: DS.Spacing.xs) {
                if case .step(_, let amount) = plan {
                    Text("+\(TodayQuickAdd.formatAmount(amount))")
                        .font(DS.Typography.caption)
                        .foregroundStyle(DS.Palette.lime)
                }
                Image(systemName: isTicked ? "checkmark.circle.fill" : "plus.circle.fill")
                    .font(.system(size: Self.quickAddIconSize))
                    .foregroundStyle(DS.Palette.lime)
                    .frame(width: Self.quickAddHitSize, height: Self.quickAddHitSize)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        // Never `.disabled`: a switched-off button hands its touch to the card behind it, and the second
        // tap of a quick double press would open the form. Each press is queued and counted.
        .accessibilityLabel(isTicked ? "Сделано: \(category.name)" : "Добавить: \(category.name)")
        .accessibilityIdentifier("today.quickadd.\(category.id)")
    }

    private func hasEntries(_ category: CategoryDTO) -> Bool {
        !viewModel.entries(forCategory: category.id).isEmpty
    }

    /// True when a queued save of the category waits (failed once, or on its way past the quiet period) —
    /// drives the per-card "pending" tag. A save sent and answered at once never shows it.
    private func hasPendingEntry(_ category: CategoryDTO) -> Bool {
        viewModel.waitingCategoryIDs.contains(category.id)
    }

    /// The line under the name: today's single value, the total, the number of records, or that there are none.
    private func todaySummary(for category: CategoryDTO) -> String {
        let entries = viewModel.entries(forCategory: category.id)
        if entries.isEmpty {
            return "сегодня пусто"
        }
        if entries.count == 1, entries[0].values.count == 1, let raw = entries[0].values[0].value {
            let field = category.fields.first { $0.id == entries[0].values[0].fieldId }
            return ValueText.value(raw, type: field?.fieldType ?? .text)
        }
        // Water in three taps reads as one total, not as «3 entries».
        if category.fields.count == 1, let type = category.fields.first?.fieldType, type == .number || type == .duration {
            let amounts = entries.compactMap { $0.values.first?.value.flatMap { Double($0) } }
            if amounts.count == entries.count {
                return ValueText.value(String(amounts.reduce(0, +)), type: type)
            }
        }
        return "записей: \(entries.count)"
    }
}

/// Per-card "pending" tag: marks a habit whose value came from an offline-queued create
/// still waiting to sync, so the row reads as pending rather than as a saved value.
struct PendingRowTag: View {
    var body: some View {
        HStack(spacing: DS.Spacing.xs) {
            Image(systemName: "arrow.up.circle")
            Text("ждёт")
        }
        .font(DS.Typography.caption)
        .foregroundStyle(DS.Palette.textSecondary)
        .padding(.vertical, 2)
        .padding(.horizontal, DS.Spacing.sm)
        .overlay(
            Capsule().stroke(DS.Palette.textSecondary.opacity(0.4), lineWidth: 1)
        )
    }
}
