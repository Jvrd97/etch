// [review:need-review] PHASE-03/335
// summary: PHASE-03/335 — the pencil row names the fields of the habit and opens their editor; the rows follow the changed fields
// [review:need-review] PHASE-01/210
// summary: the day of one category behind a Today card, with its earlier days under it as a history — the quick-mark sets of the day (when a button answers for the category) above the day's records, a record deleted by swipe, a new record through the quick-entry sheet, and the buttons' totals re-read after anything that changed them
// [review:need-review] PHASE-03/327 — the first row opens the chart of the category
// [review:need-review] PHASE-03/316
// summary: PHASE-03/316 — a record's «ждёт» tag shows only when its save waits, not while it is merely on its way
// [review:need-review] PHASE-03/318
// summary: PHASE-03/318 — a tap on a saved record of today opens its quick edit
import SwiftUI

struct TodayDaySheet: View {
    let target: DaySheetTarget
    @ObservedObject var viewModel: TodayViewModel
    @ObservedObject var quickMarks: QuickMarksViewModel

    @Environment(\.dismiss) private var dismiss
    @State private var adding = false
    @State private var editing: EntryDTO?
    @State private var editsFields = false
    @State private var marksDays = false
    /// Earlier days of the category; nil until the read answers or when it fails.
    @State private var history: [HistoryDay]?
    @State private var historyLoaded = false
    @State private var detent = PresentationDetent.medium

    private var entries: [EntryDTO] {
        viewModel.entries(forCategory: target.categoryID)
    }

    /// The category as it is now: the pencil may have changed its fields since the sheet opened.
    private var category: CategoryDTO? {
        target.category.map { viewModel.category(id: $0.id) ?? $0 }
    }

    var body: some View {
        NavigationStack {
            List {
                if let category {
                    Section {
                        NavigationLink {
                            CategoryDetailView(viewModel: .live(category: category))
                                // In half a sheet the chart lies under the edge.
                                .onAppear { detent = .large }
                        } label: {
                            HStack(spacing: DS.Spacing.md) {
                                Label("График", systemImage: "chart.bar.xaxis")
                                    .foregroundStyle(DS.Palette.lime)
                                SparkBars(values: viewModel.trends[category.id] ?? [], spacing: 3)
                                    .frame(height: 24)
                            }
                        }
                        .accessibilityIdentifier("today.day.chart")
                        Button { editsFields = true } label: {
                            HStack(spacing: DS.Spacing.md) {
                                Label("Поля", systemImage: "pencil")
                                    .foregroundStyle(DS.Palette.lime)
                                Text(fieldNames(category))
                                    .font(DS.Typography.caption)
                                    .foregroundStyle(DS.Palette.textSecondary)
                                    .lineLimit(1)
                                    .frame(maxWidth: .infinity, alignment: .trailing)
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("today.day.fields")
                        Button { marksDays = true } label: {
                            Label("Отметить другие дни", systemImage: "calendar.badge.plus")
                                .foregroundStyle(DS.Palette.lime)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("today.day.mark")
                    }
                    .listRowBackground(DS.Palette.card)
                }
                if let mark = target.mark {
                    QuickMarkDaySetsSection(mark: mark, quickMarks: quickMarks)
                }
                Section {
                    if entries.isEmpty {
                        Text("Записей за сегодня нет.")
                            .foregroundStyle(DS.Palette.textSecondary)
                            .listRowBackground(DS.Palette.card)
                    }
                    ForEach(entries) { entry in
                        editableRow(entry)
                            .listRowBackground(DS.Palette.card)
                    }
                    .onDelete(perform: delete)
                } header: {
                    Text(target.mark == nil ? "Записи за сегодня" : "Записи за день")
                }
                historySections
                if let message = viewModel.saveErrorMessage {
                    Section {
                        Text(message).foregroundStyle(DS.Palette.danger)
                    }
                    .listRowBackground(DS.Palette.card)
                }
            }
            .scrollContentBackground(.hidden)
            .dsScreenBackground()
            .navigationTitle(target.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Готово") { dismiss() }
                }
                if target.category != nil {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Добавить") { adding = true }
                    }
                }
            }
            .sheet(isPresented: $adding, onDismiss: {
                // A record added by hand moves the day's total the buttons show.
                Task { await quickMarks.load() }
            }) {
                if let category {
                    QuickEntrySheet(category: category, viewModel: viewModel)
                }
            }
            .sheet(isPresented: $editsFields) {
                if let category {
                    FieldsEditorSheet(viewModel: .live(category: category))
                }
            }
            .sheet(isPresented: $marksDays) {
                if let category {
                    MarkDaysSheet(viewModel: .live(category: category)) { Task { await loadHistory() } }
                }
            }
            .sheet(item: $editing) { entry in
                if let category {
                    TodayEntryEditSheet(entry: entry, category: category, viewModel: viewModel)
                }
            }
            .onAppear { viewModel.saveErrorMessage = nil }
            .task { await loadHistory() }
        }
        .presentationDetents([.medium, .large], selection: $detent)
        .presentationDragIndicator(.visible)
    }

    private func loadHistory() async {
        history = await viewModel.historyDays(forCategory: target.categoryID)
        historyLoaded = true
    }

    /// The days before today, each under its date; a failed read and an empty history say so.
    @ViewBuilder
    private var historySections: some View {
        if let days = history, !days.isEmpty {
            ForEach(days) { day in
                Section(DayFormat.title(of: day.date)) {
                    ForEach(day.entries) { entry in
                        entryRow(entry)
                            .listRowBackground(DS.Palette.card)
                    }
                }
            }
        } else if historyLoaded {
            Section("История") {
                Text(history == nil ? "Не удалось загрузить историю." : "Раньше записей нет.")
                    .foregroundStyle(DS.Palette.textSecondary)
                    .listRowBackground(DS.Palette.card)
            }
        }
    }

    /// A saved record of today opens its quick edit; a row still waiting in the queue has nothing to edit yet.
    @ViewBuilder
    private func editableRow(_ entry: EntryDTO) -> some View {
        if entry.isPending || target.category == nil {
            entryRow(entry)
        } else {
            Button { editing = entry } label: {
                entryRow(entry).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("today.entry.\(entry.id)")
        }
    }

    private func fieldNames(_ category: CategoryDTO) -> String {
        category.fields.isEmpty ? "пока нет" : category.orderedFields.map(\.name).joined(separator: ", ")
    }

    private func entryRow(_ entry: EntryDTO) -> some View {
        HStack(spacing: DS.Spacing.md) {
            Text(EntrySummary.line(for: entry, category: category))
                .foregroundStyle(DS.Palette.textPrimary)
                .lineLimit(2)
            Spacer()
            if entry.isPending, viewModel.waitingCategoryIDs.contains(entry.categoryId) {
                PendingRowTag()
            }
        }
        .frame(minHeight: 44)
    }

    private func delete(at offsets: IndexSet) {
        let doomed = offsets.map { entries[$0] }.filter { !$0.isPending }
        Task {
            for entry in doomed {
                _ = await viewModel.deleteEntry(id: entry.id)
            }
            await quickMarks.load()
        }
    }
}
