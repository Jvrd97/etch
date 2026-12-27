// [review:need-review] PHASE-03/335
// summary: the sheet behind every pencil — the fields of a habit with a handle to reorder and a minus to remove, the rest of a field behind a tap, and new fields of any kind the habit may have
import SwiftUI

struct FieldsEditorSheet: View {
    @StateObject private var viewModel: FieldsEditorViewModel
    @Environment(\.dismiss) private var dismiss
    @State private var doomed: FieldsEditorViewModel.Row?
    @State private var opened: UUID?
    @State private var leaving = false
    @FocusState private var focused: UUID?

    init(viewModel: @autoclosure @escaping () -> FieldsEditorViewModel) {
        _viewModel = StateObject(wrappedValue: viewModel())
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach($viewModel.rows) { $row in
                        fieldRow($row)
                            .listRowBackground(DS.Palette.card)
                    }
                    .onMove(perform: viewModel.move)
                } footer: {
                    Text("Порядок меняется перетаскиванием. Прошлые записи остаются. Вид уже созданного поля не меняется: заведите новое.")
                        .foregroundStyle(DS.Palette.textSecondary)
                }
                Section {
                    ForEach(viewModel.newKinds, id: \.rawValue) { kind in
                        Button {
                            withAnimation(DS.Motion.sheet) { viewModel.add(kind) }
                            opened = viewModel.rows.last?.id
                            focused = viewModel.rows.last?.id
                        } label: {
                            Label(FieldRules.title(of: kind), systemImage: "plus.circle.fill")
                                .foregroundStyle(DS.Palette.lime)
                                .frame(maxWidth: .infinity, minHeight: 32, alignment: .leading)
                                .contentShape(Rectangle())
                        }
                        .accessibilityIdentifier("fields.add.\(kind.rawValue)")
                        .listRowBackground(DS.Palette.card)
                    }
                } header: {
                    Text("Новое поле")
                } footer: {
                    if let note = viewModel.newKindsNote { Text(note).foregroundStyle(DS.Palette.textSecondary) }
                }
            }
            .disabled(viewModel.isSaving)
            .scrollDismissesKeyboard(.interactively)
            // Under the list and not in it: a row on top would push the field being typed under the keyboard,
            // and would be out of sight in a list scrolled down.
            .safeAreaInset(edge: .bottom) {
                if let message = viewModel.errorMessage {
                    Text(message)
                        .font(DS.Typography.caption)
                        .foregroundStyle(DS.Palette.danger)
                        .frame(maxWidth: .infinity)
                        .padding(DS.Spacing.md)
                        .background(.ultraThinMaterial)
                        .accessibilityIdentifier("fields.error")
                }
            }
            .dsScreenBackground()
            .navigationTitle("Поля: \(viewModel.category.name)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Отмена") { if viewModel.isChanged { leaving = true } else { dismiss() } }
                        // A set on its way to the server cannot be called back by closing.
                        .disabled(viewModel.isSaving)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Сохранить") {
                        // What stops the save is said over the whole set, not over a half behind the keyboard.
                        Keyboard.hide()
                        Task { if await viewModel.save() { dismiss() } }
                    }
                        .disabled(viewModel.isSaving || !viewModel.isChanged)
                        .accessibilityIdentifier("fields.save")
                }
            }
            .confirmationDialog(
                doomed.map { "Убрать поле «\($0.name)»?" } ?? "", isPresented: isPresent($doomed),
                titleVisibility: .visible, presenting: doomed
            ) { row in
                Button("Убрать", role: .destructive) { withAnimation(DS.Motion.sheet) { viewModel.remove(row) } }
                Button("Отмена", role: .cancel) {}
            } message: { row in
                Text("\(viewModel.lossText(row) ?? "") Это случится, когда вы нажмёте «Сохранить».")
            }
            .confirmationDialog("Изменения не сохранены", isPresented: $leaving, titleVisibility: .visible) {
                Button("Закрыть без сохранения", role: .destructive) { dismiss() }
                Button("Продолжить правку", role: .cancel) {}
            }
            .interactiveDismissDisabled(viewModel.isChanged || viewModel.isSaving)
            .task { await viewModel.countValues() }
        }
        .presentationDragIndicator(.visible)
    }

    private func isPresent<Value>(_ item: Binding<Value?>) -> Binding<Bool> {
        Binding(get: { item.wrappedValue != nil }, set: { if !$0 { item.wrappedValue = nil } })
    }

    @ViewBuilder
    private func fieldRow(_ row: Binding<FieldsEditorViewModel.Row>) -> some View {
        let value = row.wrappedValue
        let isOpen = opened == value.id
        VStack(alignment: .leading, spacing: DS.Spacing.sm) {
            HStack(spacing: DS.Spacing.sm) {
                Button { askToRemove(value) } label: {
                    Image(systemName: "minus.circle.fill")
                        .foregroundStyle(viewModel.reasonToKeep(value) == nil ? DS.Palette.danger : DS.Palette.textDisabled)
                        .frame(minWidth: 32, minHeight: 44)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel("Убрать поле \(value.name)")
                .accessibilityIdentifier("fields.remove.\(value.origin.map { String($0.id) } ?? "new")")
                VStack(alignment: .leading, spacing: 2) {
                    TextField("Название", text: row.name)
                        .font(DS.Typography.card)
                        .foregroundStyle(DS.Palette.textPrimary)
                        .focused($focused, equals: value.id)
                        .accessibilityIdentifier("fields.name.\(value.origin.map { String($0.id) } ?? "new")")
                    Text(FieldRules.title(of: value.fieldType))
                        .font(DS.Typography.caption)
                        .foregroundStyle(DS.Palette.textSecondary)
                }
                Button {
                    withAnimation(DS.Motion.sheet) { opened = isOpen ? nil : value.id }
                } label: {
                    Image(systemName: isOpen ? "chevron.up" : "slider.horizontal.3")
                        .foregroundStyle(DS.Palette.textSecondary)
                        .frame(minWidth: 40, minHeight: 44)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel(isOpen ? "Скрыть настройки поля" : "Настройки поля \(value.name)")
            }
            .buttonStyle(.borderless)
            if value.fieldType == .select, isOpen || value.origin == nil {
                TextField("Варианты через запятую: пиво, вино", text: row.options, axis: .vertical)
                    .dsField()
                    .accessibilityIdentifier("fields.options")
            }
            if isOpen {
                if value.fieldType == .number {
                    TextField("Единица: мл, шт", text: row.unit).dsField()
                }
                Toggle("Обязательное", isOn: row.isRequired)
                    .font(DS.Typography.body)
            }
        }
        .padding(.vertical, 2)
    }

    /// A field that takes nothing with it goes at once; one with values asks first.
    private func askToRemove(_ row: FieldsEditorViewModel.Row) {
        if viewModel.reasonToKeep(row) == nil, viewModel.lossText(row) != nil {
            doomed = row
        } else {
            withAnimation(DS.Motion.sheet) { viewModel.remove(row) }
        }
    }
}
