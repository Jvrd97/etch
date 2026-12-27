// [review:need-review] PHASE-03/327 — words of the screen in Russian
// [review:need-review] PHASE-01/32-ios-lime-tech-design-pass, PHASE-01/208
// summary: Journal screen — Lime Tech dark restyle: card feed rows, lime tags, neon loader, DS error/empty states; compose sheet + swipe-delete
import SwiftUI

struct JournalView: View {
    @StateObject private var viewModel: JournalViewModel
    @State private var pendingDeletion: JournalEntryDTO?

    init(viewModel: JournalViewModel) {
        _viewModel = StateObject(wrappedValue: viewModel)
    }

    var body: some View {
        content
            .navigationTitle(MoreDestination.journal.title)
            .dsScreenBackground()
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Button {
                        viewModel.beginComposing()
                    } label: {
                        Image(systemName: "square.and.pencil")
                            .accessibilityLabel("Новая запись")
                    }
                }
            }
        .task { await viewModel.load() }
        .sheet(isPresented: $viewModel.isComposing) {
            JournalComposeView(viewModel: viewModel)
        }
        .confirmationDialog(
            "Удалить запись?",
            isPresented: deletionBinding,
            titleVisibility: .visible,
            presenting: pendingDeletion
        ) { entry in
            Button("Удалить", role: .destructive) {
                Task { await viewModel.deleteEntry(id: entry.id) }
            }
            Button("Отмена", role: .cancel) {}
        } message: { _ in
            Text("Запись исчезнет навсегда.")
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
            feed
        }
    }

    @ViewBuilder
    private var feed: some View {
        if viewModel.entries.isEmpty {
            DSEmptyState(
                title: "Записей пока нет",
                systemImage: "book.closed",
                message: "Нажмите на карандаш и напишите о своём дне.",
                action: (label: "Новая запись", run: { viewModel.beginComposing() })
            )
        } else {
            List {
                ForEach(viewModel.entries) { entry in
                    JournalRow(entry: entry)
                        .listRowBackground(DS.Palette.card)
                        .swipeActions(edge: .trailing) {
                            Button(role: .destructive) {
                                pendingDeletion = entry
                            } label: {
                                Label("Удалить", systemImage: "trash")
                            }
                        }
                }
            }
            .refreshable { await viewModel.load() }
        }
    }
}

/// A single feed row: date + mood on top, optional title, a content preview, and tag chips.
struct JournalRow: View {
    let entry: JournalEntryDTO

    var body: some View {
        VStack(alignment: .leading, spacing: DS.Spacing.sm) {
            HStack {
                Text(ValueText.day(entry.entryDate))
                    .font(DS.Typography.caption)
                    .foregroundStyle(DS.Palette.textSecondary)
                Spacer()
                if let mood = entry.mood, let label = JournalMood(rawValue: mood)?.label {
                    Text(label)
                        .font(DS.Typography.caption)
                        .foregroundStyle(DS.Palette.textSecondary)
                }
            }
            if let title = entry.title, !title.isEmpty {
                Text(title)
                    .font(DS.Typography.card)
                    .foregroundStyle(DS.Palette.textPrimary)
            }
            Text(entry.content)
                .font(DS.Typography.body)
                .foregroundStyle(DS.Palette.textPrimary)
                .lineLimit(3)
            let tags = JournalTags.parse(entry.tags ?? "")
            if !tags.isEmpty {
                HStack(spacing: DS.Spacing.sm) {
                    ForEach(tags, id: \.self) { tag in
                        Text("#\(tag)")
                            .font(DS.Typography.caption)
                            .foregroundStyle(DS.Palette.lime)
                    }
                }
            }
        }
        .padding(.vertical, DS.Spacing.xs)
    }
}

/// Compose sheet for a new entry: title, mood picker, free-text body, and comma tags.
struct JournalComposeView: View {
    @ObservedObject var viewModel: JournalViewModel
    @State private var isSaving = false

    var body: some View {
        NavigationStack {
            Form {
                Section("Запись") {
                    TextField("Заголовок (можно без него)", text: $viewModel.draftTitle)
                    TextField("Дата (ГГГГ-ММ-ДД)", text: $viewModel.draftDate)
                        .keyboardType(.numbersAndPunctuation)
                }
                .listRowBackground(DS.Palette.card)
                Section("Настроение") {
                    Picker("Настроение", selection: $viewModel.draftMood) {
                        Text("Не указано").tag(String?.none)
                        ForEach(JournalMood.allCases) { mood in
                            Text(mood.label).tag(String?.some(mood.rawValue))
                        }
                    }
                }
                .listRowBackground(DS.Palette.card)
                Section("Как прошёл день?") {
                    TextField("Расскажите о своём дне…", text: $viewModel.draftContent, axis: .vertical)
                        .lineLimit(4...12)
                }
                .listRowBackground(DS.Palette.card)
                Section("Метки") {
                    TextField("через запятую: работа, спорт", text: $viewModel.draftTags)
                        .autocorrectionDisabled()
                }
                .listRowBackground(DS.Palette.card)
                if let message = viewModel.saveErrorMessage {
                    Section {
                        Text(message).foregroundStyle(DS.Palette.danger)
                    }
                    .listRowBackground(DS.Palette.card)
                }
            }
            .dsScreenBackground()
            .navigationTitle("Новая запись")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Отмена") { viewModel.cancelComposing() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Сохранить") { Task { await save() } }
                        .disabled(isSaving)
                }
            }
        }
    }

    private func save() async {
        isSaving = true
        defer { isSaving = false }
        _ = await viewModel.createEntry()
    }
}
