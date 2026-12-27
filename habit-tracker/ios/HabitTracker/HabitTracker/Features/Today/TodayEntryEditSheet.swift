// [review:need-review] PHASE-03/335, PHASE-03/339
// summary: PHASE-03/335, PHASE-03/339 — the pencil opens the fields of the habit; every kind of field has its own input, a time with wheels
// [review:need-review] PHASE-03/318
// summary: the quick edit of a record of today behind its row in the card's sheet — the first number field takes the keyboard at once, a yes/no field is a switch, Save closes the sheet and the row shows the new values while the PATCH goes out behind
import SwiftUI

struct TodayEntryEditSheet: View {
    let entry: EntryDTO
    private let opened: CategoryDTO
    @ObservedObject var viewModel: TodayViewModel

    @Environment(\.dismiss) private var dismiss
    @State private var values: [Int: String]
    @State private var notes: String
    @State private var editsFields = false

    init(entry: EntryDTO, category: CategoryDTO, viewModel: TodayViewModel) {
        self.entry = entry
        opened = category
        self.viewModel = viewModel
        _values = State(initialValue: Dictionary(
            entry.values.map { ($0.fieldId, $0.value ?? "") }, uniquingKeysWith: { _, last in last }
        ))
        _notes = State(initialValue: entry.notes ?? "")
    }

    /// The category as it is now: its fields may have been changed while the sheet is open.
    private var category: CategoryDTO { viewModel.category(id: opened.id) ?? opened }

    private var fields: [FieldDTO] { category.orderedFields }

    private var firstNumber: Int? { opened.orderedFields.first { $0.fieldType == .number }?.id }

    /// Nil while a field holds what its kind cannot be: Save stays off instead of sending what the server refuses.
    private var edited: [EntryValueDTO]? {
        TodayViewModel.editedValues(values, original: entry.values, fields: fields)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    ForEach(fields) { field in
                        FieldInput(
                            field: field,
                            value: Binding(get: { values[field.id] ?? "" }, set: { values[field.id] = $0 }),
                            showsWheels: false, takesFocus: field.id == firstNumber, day: entry.entryDate
                        )
                    }
                    TextField("Заметка", text: $notes, axis: .vertical)
                        .lineLimit(1...4)
                        .accessibilityIdentifier("entryedit.notes")
                } header: {
                    FieldsHeader { editsFields = true }
                }
                .listRowBackground(DS.Palette.card)
            }
            .scrollContentBackground(.hidden)
            .dsScreenBackground()
            .navigationTitle(category.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Отмена") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Сохранить", action: save)
                        .disabled(edited == nil)
                        .accessibilityIdentifier("entryedit.save")
                }
            }
            .sheet(isPresented: $editsFields) {
                FieldsEditorSheet(viewModel: .live(category: category))
            }
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
    }

    /// The sheet closes at once; the row in the card's sheet already shows the edit, a refusal comes back there.
    private func save() {
        let typed = values
        let note = notes
        dismiss()
        Task { await viewModel.editEntry(id: entry.id, values: typed, notes: note) }
    }
}
