// [review:need-review] PHASE-03/335, PHASE-03/338
// summary: PHASE-03/335, PHASE-03/338 — a search line over the list; the form of a category opens its fields; every word in Russian
// [review:need-review] PHASE-03/327 — words of the screen in Russian
// [review:need-review] PHASE-01/35-ios-category-detail, PHASE-01/208
// summary: Categories screen — card rows navigate to category detail; leading-swipe edit, trailing-swipe delete; create/edit form + delete confirmation
import SwiftUI

struct CategoriesView: View {
    @StateObject private var viewModel: CategoriesViewModel
    @State private var editingCategory: CategoryDTO?
    @State private var isCreating = false
    @State private var pendingDeletion: CategoryDTO?
    @State private var query = ""

    init(viewModel: CategoriesViewModel) {
        _viewModel = StateObject(wrappedValue: viewModel)
    }

    var body: some View {
        content
            .navigationTitle(MoreDestination.categories.title)
            .dsScreenBackground()
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Button {
                        isCreating = true
                    } label: {
                        Image(systemName: "plus")
                    }
                    .accessibilityLabel("Новая категория")
                }
            }
        .task { await viewModel.load() }
        .sheet(isPresented: $isCreating) {
            CategoryFormView(mode: .create, viewModel: viewModel)
        }
        .sheet(item: $editingCategory) { category in
            CategoryFormView(mode: .edit(category), viewModel: viewModel)
        }
        .confirmationDialog(
            "Удалить категорию?",
            isPresented: deletionBinding,
            titleVisibility: .visible,
            presenting: pendingDeletion
        ) { category in
            Button("Удалить «\(category.name)»", role: .destructive) {
                Task { await viewModel.deleteCategory(id: category.id) }
            }
            Button("Отмена", role: .cancel) {}
        } message: { _ in
            Text("Вместе с ней исчезнут её поля и все записи.")
        }
    }

    private var deletionBinding: Binding<Bool> {
        Binding(
            get: { pendingDeletion != nil },
            set: { if !$0 { pendingDeletion = nil } }
        )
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
            categoryList
        }
    }

    @ViewBuilder
    private var categoryList: some View {
        if viewModel.categories.isEmpty {
            DSEmptyState(
                title: "Категорий пока нет",
                systemImage: "folder",
                message: "Создайте первую, чтобы отмечать привычки.",
                action: (label: "Новая категория", run: { isCreating = true })
            )
        } else {
            VStack(spacing: 0) {
                HabitSearchField(query: $query)
                    .padding(.horizontal, DS.Spacing.lg)
                    .padding(.top, DS.Spacing.sm)
                List {
                    let shown = viewModel.categories.filter { HabitSearch.matches($0.name, query) }
                    if shown.isEmpty {
                        HabitSearchEmpty()
                            .listRowBackground(Color.clear)
                    }
                    ForEach(shown) { category in
                        categoryRow(category)
                    }
                }
                .contentMargins(.top, DS.Spacing.lg, for: .scrollContent)
                .scrollDismissesKeyboard(.interactively)
                .refreshable { await viewModel.load() }
            }
        }
    }

    private func categoryRow(_ category: CategoryDTO) -> some View {
        NavigationLink {
            CategoryDetailView(viewModel: .live(category: category))
        } label: {
            HStack(spacing: DS.Spacing.md) {
                ColorSwatch(hex: category.color)
                Text(category.name)
                    .font(DS.Typography.card)
                    .foregroundStyle(DS.Palette.textPrimary)
                Spacer()
                Text("полей: \(category.fields.count)")
                    .font(DS.Typography.caption)
                    .foregroundStyle(DS.Palette.textSecondary)
            }
        }
        .listRowBackground(DS.Palette.card)
        .swipeActions(edge: .leading) {
            Button {
                editingCategory = category
            } label: {
                Label("Изменить", systemImage: "pencil")
            }
            .tint(DS.Palette.info)
        }
        .swipeActions(edge: .trailing) {
            Button(role: .destructive) {
                pendingDeletion = category
            } label: {
                Label("Удалить", systemImage: "trash")
            }
        }
    }
}

/// Small rounded color chip; falls back to a neutral fill when the hex is missing.
struct ColorSwatch: View {
    let hex: String?

    var body: some View {
        RoundedRectangle(cornerRadius: 4)
            .fill(Color(hex: hex) ?? Color.secondary.opacity(0.3))
            .frame(width: 20, height: 20)
    }
}

/// Create-or-edit form. Create builds a full `CategoryDraft` (with a field editor);
/// edit patches the category's basic properties and opens its fields in their own editor.
struct CategoryFormView: View {
    enum Mode {
        case create
        case edit(CategoryDTO)
    }

    let mode: Mode
    @ObservedObject var viewModel: CategoriesViewModel

    @Environment(\.dismiss) private var dismiss
    @State private var draft: CategoryDraft
    @State private var isSaving = false
    @State private var editsFields = false

    private static let palette = [
        "#EF4444", "#F59E0B", "#10B981", "#3B82F6", "#8B5CF6", "#EC4899",
    ]

    init(mode: Mode, viewModel: CategoriesViewModel) {
        self.mode = mode
        self.viewModel = viewModel
        switch mode {
        case .create:
            _draft = State(initialValue: CategoryDraft(color: Self.palette.first))
        case .edit(let category):
            _draft = State(initialValue: CategoryDraft(
                name: category.name,
                color: category.color,
                icon: category.icon,
                displayMode: category.displayMode
            ))
        }
    }

    /// The category being edited, with the fields it has now; nil while a new one is made.
    private var edited: CategoryDTO? {
        guard case .edit(let category) = mode else { return nil }
        return viewModel.categories.first { $0.id == category.id } ?? category
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Категория") {
                    TextField("Название", text: $draft.name)
                    colorPicker
                }
                .listRowBackground(DS.Palette.card)
                if let edited {
                    Section {
                        Button { editsFields = true } label: {
                            Label("Поля: \(edited.fields.count)", systemImage: "pencil")
                                .foregroundStyle(DS.Palette.lime)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .contentShape(Rectangle())
                        }
                        .accessibilityIdentifier("category.form.fields")
                    }
                    .listRowBackground(DS.Palette.card)
                } else {
                    fieldsSection
                        .listRowBackground(DS.Palette.card)
                }
                if let message = viewModel.saveErrorMessage {
                    Section {
                        Text(message).foregroundStyle(DS.Palette.danger)
                    }
                    .listRowBackground(DS.Palette.card)
                }
            }
            .dsScreenBackground()
            .navigationTitle(edited == nil ? "Новая категория" : "Категория")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Отмена") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Сохранить") { Task { await save() } }
                        .disabled(isSaving)
                }
            }
            .onAppear { viewModel.saveErrorMessage = nil }
            .sheet(isPresented: $editsFields) {
                if let edited { FieldsEditorSheet(viewModel: .live(category: edited)) }
            }
        }
    }

    private var colorPicker: some View {
        HStack {
            Text("Цвет")
            Spacer()
            ForEach(Self.palette, id: \.self) { hex in
                Circle()
                    .fill(Color(hex: hex) ?? .gray)
                    .frame(width: 24, height: 24)
                    .overlay(
                        Circle().stroke(Color.primary, lineWidth: draft.color == hex ? 2 : 0)
                    )
                    .onTapGesture { draft.color = hex }
            }
        }
    }

    private var fieldsSection: some View {
        Section("Поля") {
            ForEach($draft.fields) { $field in
                FieldEditorRow(field: $field)
            }
            .onDelete { draft.fields.remove(atOffsets: $0) }
            Button {
                draft.fields.append(FieldDraft())
            } label: {
                Label("Добавить поле", systemImage: "plus.circle")
            }
        }
    }

    private func save() async {
        isSaving = true
        defer { isSaving = false }
        let ok: Bool
        switch mode {
        case .create:
            ok = await viewModel.createCategory(draft)
        case .edit(let category):
            ok = await viewModel.updateCategory(id: category.id, draft)
        }
        if ok { dismiss() }
    }
}

/// One editable field row: name, type, required toggle, and (for `select`) a
/// comma-separated options entry mapped to the draft's option list.
struct FieldEditorRow: View {
    @Binding var field: FieldDraft

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            TextField("Название поля", text: $field.name)
            Picker("Тип", selection: $field.fieldType) {
                ForEach(FieldRules.kinds, id: \.rawValue) { type in
                    Text(FieldRules.title(of: type)).tag(type)
                }
            }
            Toggle("Обязательное", isOn: $field.isRequired)
            if field.fieldType == .select {
                TextField("Варианты через запятую", text: optionsText)
            }
        }
        .padding(.vertical, 4)
    }

    private var optionsText: Binding<String> {
        Binding(
            get: { field.options.joined(separator: ", ") },
            set: {
                field.options = $0
                    .split(separator: ",")
                    .map { $0.trimmingCharacters(in: .whitespaces) }
            }
        )
    }
}

extension Color {
    /// Parses a `#RRGGBB` string into a Color; nil when the string is missing or malformed.
    init?(hex: String?) {
        guard let hex, hex.hasPrefix("#"), hex.count == 7,
              let value = Int(hex.dropFirst(), radix: 16) else {
            return nil
        }
        self.init(
            red: Double((value >> 16) & 0xFF) / 255,
            green: Double((value >> 8) & 0xFF) / 255,
            blue: Double(value & 0xFF) / 255
        )
    }
}
