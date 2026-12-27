// [review:need-review] PHASE-01/05-ios-today-quick-entry, PHASE-03/327, PHASE-03/335, PHASE-03/339
// summary: PHASE-03/335 — the pencil beside the fields opens their editor, and a field added there is in the open form with everything typed so far kept; PHASE-03/339 — a time is set on wheels or typed, and only what the server can store is sent
// summary: the full entry form of a category on Today, made from its field definitions — the first number takes the keyboard, required fields left empty are named
import SwiftUI

struct QuickEntrySheet: View {
    private let opened: CategoryDTO
    @ObservedObject var viewModel: TodayViewModel

    @Environment(\.dismiss) private var dismiss
    @State private var values: [Int: String] = [:]
    @State private var isSaving = false
    @State private var editsFields = false

    init(category: CategoryDTO, viewModel: TodayViewModel) {
        opened = category
        self.viewModel = viewModel
    }

    /// The category as it is now: its fields may have been changed while the form is open.
    private var category: CategoryDTO { viewModel.category(id: opened.id) ?? opened }

    private var fields: [FieldDTO] { category.orderedFields }

    /// Required fields the user has not filled in yet; Save stays disabled (and the names are said) until
    /// this is empty, so the sheet never sends a POST with missing required values.
    private var missingFields: [FieldDTO] {
        fields.filter { $0.isRequired && trimmedValue(for: $0.id).isEmpty }
    }

    private var isReadable: Bool {
        fields.allSatisfy { FieldInputValue.isValid(values[$0.id] ?? "", type: $0.fieldType) }
    }

    private func trimmedValue(for fieldID: Int) -> String {
        (values[fieldID] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// The field whose value drives the oversized hero readout — the first number ("42 pushups" reads big),
    /// then the first duration, falling back to the first field of any type.
    private var heroField: FieldDTO? {
        fields.first { $0.fieldType == .number } ?? fields.first { $0.fieldType == .duration } ?? fields.first
    }

    var body: some View {
        NavigationStack {
            Form {
                if let heroField {
                    Section { heroReadout(for: heroField) }
                        .listRowBackground(Color.clear)
                }
                Section {
                    ForEach(fields) { field in
                        FieldInput(
                            field: field, value: binding(for: field.id), showsWheels: field.id == firstWheelField,
                            // A habit counted in a number is «42» and Save; wheels need no keyboard over them.
                            takesFocus: field.id == focusedField
                        )
                    }
                } header: {
                    FieldsHeader { editsFields = true }
                } footer: {
                    if !missingFields.isEmpty {
                        Text("Заполните: " + missingFields.map(\.name).joined(separator: ", "))
                            .foregroundStyle(DS.Palette.danger)
                    }
                }
                .listRowBackground(DS.Palette.card)
                if let message = viewModel.saveErrorMessage {
                    Section { Text(message).foregroundStyle(DS.Palette.danger) }
                        .listRowBackground(DS.Palette.card)
                }
            }
            .dsScreenBackground()
            .navigationTitle(category.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Отмена") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Сохранить") { Task { await save() } }
                        .disabled(isSaving || !missingFields.isEmpty || !isReadable)
                }
            }
            .onAppear {
                // A previous sheet's failure message must not leak into this one.
                viewModel.saveErrorMessage = nil
                seedDefaults()
            }
            .onChange(of: category.fields) { seedDefaults() }
            .sheet(isPresented: $editsFields) {
                FieldsEditorSheet(viewModel: .live(category: category))
            }
        }
        .presentationDetents([.fraction(0.7), .large])
        .presentationDragIndicator(.visible)
    }

    /// One set of wheels is a help, three are a wall: only the first time opens with them.
    private var firstWheelField: Int? {
        fields.first { [.duration, .time, .datetime].contains($0.fieldType) }?.id
    }

    private var focusedField: Int? { opened.orderedFields.first { $0.fieldType == .number }?.id }

    /// Oversized lime readout of the primary field's current value, so the number
    /// being logged dominates the sheet the way the reference mockup does.
    private func heroReadout(for field: FieldDTO) -> some View {
        VStack(spacing: DS.Spacing.xs) {
            Text(ValueText.value(trimmedValue(for: field.id), type: field.fieldType))
                .font(DS.Typography.hero)
                .foregroundStyle(DS.Palette.lime)
                .lineLimit(1)
                .minimumScaleFactor(0.5)
            Text(field.name)
                .font(DS.Typography.caption)
                .foregroundStyle(DS.Palette.textSecondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, DS.Spacing.md)
    }

    private func seedDefaults() {
        for field in fields where values[field.id] == nil {
            if let defaultValue = field.defaultValue {
                values[field.id] = defaultValue
            } else if field.fieldType == .boolean {
                // The toggle already renders "off"; seed it so what the user
                // sees is what gets sent, and required booleans count as filled.
                values[field.id] = "false"
            }
        }
    }

    private func binding(for fieldID: Int) -> Binding<String> {
        Binding(get: { values[fieldID] ?? "" }, set: { values[fieldID] = $0 })
    }

    private func save() async {
        isSaving = true
        defer { isSaving = false }
        // A field deleted while the form was open has nowhere to go.
        let known = Set(fields.map(\.id))
        let filled = values.filter { known.contains($0.key) && !trimmedValue(for: $0.key).isEmpty }
        if await viewModel.saveEntry(categoryID: category.id, values: filled) {
            dismiss()
        }
    }
}

/// The title over a set of fields with the pencil that opens their editor.
struct FieldsHeader: View {
    var title = "Поля"
    let onEdit: () -> Void

    var body: some View {
        HStack {
            Text(title)
            Spacer()
            Button(action: onEdit) {
                Label("Изменить", systemImage: "pencil")
                    .font(DS.Typography.caption)
                    .foregroundStyle(DS.Palette.lime)
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Изменить поля")
            .accessibilityIdentifier("fields.edit")
        }
        .textCase(nil)
    }
}
