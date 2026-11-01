// [review:need-review] PHASE-03/318
// summary: the quick edit of a record of today behind its row in the card's sheet — the first number field takes the keyboard at once, a yes/no field is a switch, Save closes the sheet and the row shows the new values while the PATCH goes out behind
import SwiftUI

struct TodayEntryEditSheet: View {
    let entry: EntryDTO
    let category: CategoryDTO
    @ObservedObject var viewModel: TodayViewModel

    @Environment(\.dismiss) private var dismiss
    @State private var values: [Int: String]
    @State private var notes: String
    @FocusState private var focusedField: Int?

    init(entry: EntryDTO, category: CategoryDTO, viewModel: TodayViewModel) {
        self.entry = entry
        self.category = category
        self.viewModel = viewModel
        _values = State(initialValue: Dictionary(
            entry.values.map { ($0.fieldId, $0.value ?? "") }, uniquingKeysWith: { _, last in last }
        ))
        _notes = State(initialValue: entry.notes ?? "")
    }

    private var fields: [FieldDTO] {
        category.fields.sorted { ($0.order, $0.id) < ($1.order, $1.id) }
    }

    /// Nil while a number field holds no number: Save stays off instead of sending what the server refuses.
    private var edited: [EntryValueDTO]? {
        TodayViewModel.editedValues(values, original: entry.values, fields: fields)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    ForEach(fields) { field in
                        fieldRow(field)
                    }
                    TextField("Заметка", text: $notes, axis: .vertical)
                        .lineLimit(1...4)
                        .accessibilityIdentifier("entryedit.notes")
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
            .onAppear {
                focusedField = fields.first { $0.fieldType == .number }?.id
            }
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
    }

    @ViewBuilder
    private func fieldRow(_ field: FieldDTO) -> some View {
        switch field.fieldType {
        case .boolean:
            Toggle(field.name, isOn: Binding(
                get: { values[field.id] == "true" },
                set: { values[field.id] = $0 ? "true" : "false" }
            ))
        default:
            LabeledContent(field.name) {
                TextField("—", text: Binding(
                    get: { values[field.id] ?? "" },
                    set: { values[field.id] = $0 }
                ))
                .multilineTextAlignment(.trailing)
                .keyboardType(field.fieldType == .number ? .decimalPad : .default)
                .focused($focusedField, equals: field.id)
                .accessibilityIdentifier("entryedit.field.\(field.id)")
            }
        }
    }

    /// The sheet closes at once; the row in the card's sheet already shows the edit, a refusal comes back there.
    private func save() {
        let typed = values
        let note = notes
        dismiss()
        Task { await viewModel.editEntry(id: entry.id, values: typed, notes: note) }
    }
}
