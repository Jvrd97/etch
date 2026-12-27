// [review:need-review] PHASE-03/333
// summary: the sheet «Отметить дни» — a month where a tap chooses a day, and under it a card for each chosen day with the questions of the habit, earlier answers one tap away, a note, the pencil that adds or changes questions, and one button that saves them all
import SwiftUI

struct MarkDaysSheet: View {
    @StateObject private var viewModel: MarkDaysViewModel
    /// Runs when the sheet closes after something was written. Today hears of it by itself.
    private let onChanged: () -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var editsFields = false
    @State private var unmarking: String?
    @State private var leaving = false

    init(viewModel: @autoclosure @escaping () -> MarkDaysViewModel, onChanged: @escaping () -> Void = {}) {
        _viewModel = StateObject(wrappedValue: viewModel())
        self.onChanged = onChanged
    }

    var body: some View {
        NavigationStack {
            content
                .dsScreenBackground()
                .navigationTitle("\(viewModel.category.name): дни")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Закрыть") { if viewModel.isDirty { leaving = true } else { dismiss() } }
                            // What is on its way to the server cannot be called back by closing.
                            .disabled(viewModel.isSaving)
                    }
                    ToolbarItem(placement: .primaryAction) {
                        Button { editsFields = true } label: { Label("Изменить вопросы", systemImage: "pencil") }
                            .disabled(viewModel.isSaving)
                            .accessibilityIdentifier("markdays.fields")
                    }
                }
                .sheet(isPresented: $editsFields) {
                    FieldsEditorSheet(viewModel: .live(category: viewModel.category))
                }
                .confirmationDialog(
                    unmarking.map { "Снять отметку: \(ValueText.day($0))?" } ?? "",
                    isPresented: Binding(get: { unmarking != nil }, set: { if !$0 { unmarking = nil } }),
                    titleVisibility: .visible, presenting: unmarking
                ) { day in
                    Button("Снять отметку", role: .destructive) { Task { await viewModel.unmark(day) } }
                    Button("Отмена", role: .cancel) {}
                } message: { day in
                    let others = viewModel.otherRecords(on: day)
                    Text(others == 0 ? "Запись этого дня удалится навсегда." : "Удалятся навсегда все записи этого дня: \(others + 1).")
                }
                .confirmationDialog("Отметки не сохранены", isPresented: $leaving, titleVisibility: .visible) {
                    Button("Закрыть без сохранения", role: .destructive) { dismiss() }
                    Button("Продолжить", role: .cancel) {}
                }
                .interactiveDismissDisabled(viewModel.isDirty || viewModel.isSaving)
        }
        .presentationDragIndicator(.visible)
        .task { if viewModel.state != .loaded { await viewModel.load() } }
        .onDisappear { if viewModel.hasWritten { onChanged() } }
    }

    @ViewBuilder
    private var content: some View {
        switch viewModel.state {
        case .loading:
            NeonLoader(label: "Загружаю")
        case .failure(let message):
            DSErrorState(message: message) { Task { await viewModel.load() } }
        case .loaded:
            ScrollView {
                VStack(alignment: .leading, spacing: DS.Spacing.lg) {
                    Card {
                        DayCalendarPicker(
                            selected: Set(viewModel.days), marked: viewModel.markedDays,
                            markColor: viewModel.category.isAvoid ? DS.Palette.danger : DS.Palette.lime, maxDay: viewModel.today
                        ) { day in withAnimation(DS.Motion.sheet) { viewModel.toggle(day) } }
                    }
                    if viewModel.days.isEmpty {
                        Text("Нажмите на дни, которые хотите отметить. Точка — день уже отмечен, его можно открыть и поправить.")
                            .font(DS.Typography.caption)
                            .foregroundStyle(DS.Palette.textSecondary)
                    }
                    ForEach(viewModel.days, id: \.self) { dayCard($0) }
                }
                .padding(DS.Spacing.lg)
                .disabled(viewModel.isSaving)
            }
            .scrollDismissesKeyboard(.interactively)
            .safeAreaInset(edge: .bottom) { saveBar }
        }
    }

    @ViewBuilder
    private var saveBar: some View {
        if !viewModel.days.isEmpty || viewModel.errorMessage != nil {
            VStack(spacing: DS.Spacing.sm) {
                if let message = viewModel.errorMessage {
                    Text(message)
                        .font(DS.Typography.caption)
                        .foregroundStyle(DS.Palette.danger)
                        .accessibilityIdentifier("markdays.error")
                }
                Button {
                    Task { if await viewModel.save() { dismiss() } }
                } label: {
                    Text(viewModel.isSaving ? "Сохраняю…" : viewModel.saveTitle)
                        .font(DS.Typography.card)
                        .foregroundStyle(Color.black)
                        .frame(maxWidth: .infinity, minHeight: 50)
                        .background(DS.Palette.lime.opacity(viewModel.canSave ? 1 : 0.35), in: Capsule())
                }
                .buttonStyle(.plain)
                .disabled(!viewModel.canSave)
                .accessibilityIdentifier("markdays.save")
            }
            .padding(.horizontal, DS.Spacing.lg)
            .padding(.vertical, DS.Spacing.sm)
            .background(.ultraThinMaterial)
        }
    }

    // MARK: A day

    private func dayCard(_ day: String) -> some View {
        let isMarked = viewModel.markedDays.contains(day)
        return Card {
            VStack(alignment: .leading, spacing: DS.Spacing.md) {
                HStack {
                    Text(ValueText.day(day))
                        .font(DS.Typography.card)
                        .foregroundStyle(DS.Palette.textPrimary)
                    if isMarked { DSChip(title: "уже отмечен", color: DS.Palette.textSecondary) }
                    Spacer()
                    Button { withAnimation(DS.Motion.sheet) { viewModel.toggle(day) } } label: {
                        Image(systemName: "xmark")
                            .foregroundStyle(DS.Palette.textSecondary)
                            .frame(minWidth: 44, minHeight: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Убрать день из списка")
                }
                ForEach(viewModel.questions) { question($0, on: day) }
                TextField("Заметка", text: Binding(
                    get: { viewModel.drafts[day]?.notes ?? "" }, set: { viewModel.setNotes($0, on: day) }
                ), axis: .vertical)
                .dsField()
                .accessibilityIdentifier("markdays.notes.\(day)")
                if let problem = viewModel.problem(on: day) {
                    Text(problem)
                        .font(DS.Typography.caption)
                        .foregroundStyle(DS.Palette.textSecondary)
                }
                if viewModel.otherRecords(on: day) > 0 {
                    Text("Ещё записей в этот день: \(viewModel.otherRecords(on: day)).")
                        .font(DS.Typography.caption)
                        .foregroundStyle(DS.Palette.textSecondary)
                }
                HStack(spacing: DS.Spacing.lg) {
                    if viewModel.canCopy(from: day) {
                        Button("Так же на все дни") { viewModel.copyToOthers(from: day) }
                            .foregroundStyle(DS.Palette.lime)
                            .accessibilityIdentifier("markdays.copy.\(day)")
                    }
                    if isMarked {
                        Button("Снять отметку") { unmarking = day }
                            .foregroundStyle(DS.Palette.danger)
                            .accessibilityIdentifier("markdays.unmark.\(day)")
                    }
                }
                .font(DS.Typography.caption)
                .buttonStyle(.plain)
                .frame(minHeight: isMarked || viewModel.canCopy(from: day) ? 32 : 0)
            }
        }
    }

    @ViewBuilder
    private func question(_ field: FieldDTO, on day: String) -> some View {
        let value = Binding(
            get: { viewModel.drafts[day]?.values[field.id] ?? "" },
            set: { viewModel.setValue($0, field: field.id, on: day) }
        )
        VStack(alignment: .leading, spacing: DS.Spacing.sm) {
            FieldInput(field: field, value: value, showsWheels: false, day: day)
                .frame(minHeight: 36)
            let earlier = viewModel.suggestions(for: field)
            if !earlier.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: DS.Spacing.sm) {
                        ForEach(earlier, id: \.self) { answer in
                            let isChosen = value.wrappedValue == answer
                            Button { value.wrappedValue = isChosen ? "" : answer } label: {
                                Text(answer)
                                    .font(DS.Typography.caption)
                                    .lineLimit(1)
                                    .foregroundStyle(isChosen ? Color.black : DS.Palette.textPrimary)
                                    .padding(.horizontal, DS.Spacing.md)
                                    .frame(minHeight: 34)
                                    .background(isChosen ? DS.Palette.lime : DS.Palette.surface, in: Capsule())
                                    .frame(minHeight: 44)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
        }
    }
}
