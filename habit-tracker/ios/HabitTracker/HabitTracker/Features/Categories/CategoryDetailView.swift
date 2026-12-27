// [review:need-review] PHASE-03/335, PHASE-03/339
// summary: PHASE-03/335, PHASE-03/339 — the pencil opens the fields; the quick add takes a time on wheels as well as typed
// [review:need-review] PHASE-01/36-ios-category-charts
// [review:need-review] PHASE-03/327 — reached from Today in one tap; words in Russian, dates as people say them
// summary: Category detail screen — header, quick-add, Swift Charts section (CategoryChartView), date-sectioned history; edit form reuses the shared generic EntryEditView
import SwiftUI

struct CategoryDetailView: View {
    @StateObject private var viewModel: CategoryDetailViewModel
    @State private var pendingDeletion: EntryDTO?
    @State private var editsFields = false
    @State private var marksDays = false

    init(viewModel: CategoryDetailViewModel) {
        _viewModel = StateObject(wrappedValue: viewModel)
    }

    var body: some View {
        content
            .navigationTitle(viewModel.category.name)
            .navigationBarTitleDisplayMode(.inline)
            .dsScreenBackground()
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Button { editsFields = true } label: {
                        Label("Изменить поля", systemImage: "pencil")
                    }
                    .accessibilityIdentifier("category.fields")
                }
                ToolbarItem(placement: .primaryAction) {
                    Button { marksDays = true } label: {
                        Label("Отметить дни", systemImage: "calendar.badge.plus")
                    }
                    .accessibilityIdentifier("category.mark")
                }
            }
            .sheet(isPresented: $marksDays) {
                MarkDaysSheet(viewModel: .live(category: viewModel.category)) { Task { await viewModel.load() } }
            }
            .task { await viewModel.load() }
            .sheet(isPresented: $editsFields) {
                FieldsEditorSheet(viewModel: .live(category: viewModel.category))
            }
            .sheet(item: editingBinding) { _ in
                EntryEditView(viewModel: viewModel, fields: viewModel.category.fields)
            }
            .confirmationDialog(
                "Удалить запись?",
                isPresented: deletionBinding,
                titleVisibility: .visible,
                presenting: pendingDeletion
            ) { entry in
                Button("Удалить", role: .destructive) {
                    Task { await viewModel.deleteEditEntry(id: entry.id) }
                }
                Button("Отмена", role: .cancel) {}
            } message: { _ in
                Text("Запись и её значения исчезнут навсегда.")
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
            loadedBody
        }
    }

    private var loadedBody: some View {
        List {
            Section {
                header
                quickAddRow
            }
            .listRowBackground(DS.Palette.card)

            Section("График") {
                CategoryChartView(viewModel: viewModel)
            }
            .listRowBackground(DS.Palette.card)

            ForEach(viewModel.groupedByDate, id: \.date) { group in
                Section(DayFormat.title(of: group.date)) {
                    ForEach(group.entries) { entry in
                        entryRow(entry)
                    }
                    .listRowBackground(DS.Palette.card)
                }
            }

            if viewModel.groupedByDate.isEmpty {
                Section {
                    Text("Записей пока нет. Добавьте первое значение выше.")
                        .font(DS.Typography.caption)
                        .foregroundStyle(DS.Palette.textSecondary)
                }
                .listRowBackground(DS.Palette.card)
            }
        }
        .refreshable { await viewModel.load() }
    }

    private var header: some View {
        HStack(spacing: DS.Spacing.md) {
            DSIconTile(icon: viewModel.category.icon, name: viewModel.category.name, colorHex: viewModel.category.color)
            VStack(alignment: .leading, spacing: DS.Spacing.xs) {
                Text(viewModel.category.name)
                    .font(DS.Typography.section)
                    .foregroundStyle(DS.Palette.textPrimary)
            }
            Spacer()
        }
    }

    @ViewBuilder
    private var quickAddRow: some View {
        if let field = viewModel.quickAddField {
            // The button stays by the text when the wheels open under it.
            HStack(alignment: .top, spacing: DS.Spacing.md) {
                FieldInput(field: field, value: $viewModel.quickAddValue, style: .plain)
                Button {
                    // The chart under the keyboard is what the number was added for.
                    Task { if await viewModel.quickAdd() { Keyboard.hide() } }
                } label: {
                    Image(systemName: "plus.circle.fill")
                        .font(.system(size: Self.plusSize))
                        .foregroundStyle(viewModel.canQuickAdd ? DS.Palette.lime : DS.Palette.textDisabled)
                        .frame(minWidth: 44, minHeight: 32)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.borderless)
                .accessibilityLabel("Добавить: \(field.name)")
                .accessibilityIdentifier("category.quickadd")
                .disabled(!viewModel.canQuickAdd)
            }
            if let message = viewModel.saveErrorMessage {
                Text(message)
                    .font(DS.Typography.caption)
                    .foregroundStyle(DS.Palette.danger)
            }
        }
    }

    private static let plusSize: CGFloat = 26

    private func entryRow(_ entry: EntryDTO) -> some View {
        Button {
            viewModel.beginEditing(entry)
        } label: {
            Text(EntrySummary.line(for: entry, category: viewModel.category))
                .font(DS.Typography.card)
                .foregroundStyle(DS.Palette.textPrimary)
        }
        .swipeActions(edge: .trailing) {
            Button(role: .destructive) {
                pendingDeletion = entry
            } label: {
                Label("Удалить", systemImage: "trash")
            }
        }
    }

    private var editingBinding: Binding<EntryEditDraft?> {
        Binding(
            get: { viewModel.editDraft },
            set: { if $0 == nil { viewModel.cancelEditing() } }
        )
    }

    private var deletionBinding: Binding<Bool> {
        Binding(
            get: { pendingDeletion != nil },
            set: { if !$0 { pendingDeletion = nil } }
        )
    }
}
