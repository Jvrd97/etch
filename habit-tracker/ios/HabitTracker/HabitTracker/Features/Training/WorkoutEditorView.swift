// [review:need-review] PHASE-03/328
// summary: the editor of a workout — title, length, movements with sets, reps and weight, reorder and delete, adding only what the rules leave open today; a refused save keeps what was typed
import SwiftUI

struct WorkoutEditorView: View {
    @ObservedObject var model: WorkoutPlanViewModel
    @State var draft: WorkoutDraft
    @Environment(\.dismiss) private var dismiss

    private static let minutesStep = 5

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Название", text: $draft.title)
                        .accessibilityIdentifier("workout.editor.title")
                    Stepper("\(draft.minutes) мин", value: $draft.minutes, in: WorkoutDraft.minutesRange, step: Self.minutesStep)
                        .monospacedDigit()
                }
                .listRowBackground(DS.Palette.card)
                Section("Упражнения") {
                    ForEach($draft.lines) { $line in
                        WorkoutLineEditor(line: $line)
                    }
                    .onDelete { draft.lines.remove(atOffsets: $0) }
                    .onMove { draft.lines.move(fromOffsets: $0, toOffset: $1) }
                    addMenu
                }
                .listRowBackground(DS.Palette.card)
                if let text = draft.problem ?? model.message {
                    Text(text)
                        .font(DS.Typography.caption)
                        .foregroundStyle(DS.Palette.amber)
                        .listRowBackground(Color.clear)
                }
            }
            .dsScreenBackground()
            .navigationTitle("Моя версия")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Отмена") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Сохранить") { Task { if await model.save(draft) { dismiss() } } }
                        .disabled(draft.problem != nil || model.isSaving)
                        .accessibilityIdentifier("workout.editor.save")
                }
            }
            .onAppear { model.message = nil }
        }
    }

    private var addMenu: some View {
        Menu {
            ForEach(WorkoutPattern.allCases, id: \.self) { pattern in
                let movements = model.allowed.filter { $0.pattern == pattern }
                if !movements.isEmpty {
                    Menu(WorkoutFormat.pattern(pattern)) {
                        ForEach(movements, id: \.self) { movement in
                            Button(WorkoutFormat.name(movement.name)) { draft.add(movement) }
                        }
                    }
                }
            }
        } label: {
            Label("Добавить упражнение", systemImage: "plus.circle.fill")
                .foregroundStyle(DS.Palette.lime)
                .frame(minHeight: 44)
        }
        .disabled(model.allowed.isEmpty)
        .accessibilityIdentifier("workout.editor.add")
    }
}

private struct WorkoutLineEditor: View {
    @Binding var line: WorkoutDraft.Line

    var body: some View {
        VStack(alignment: .leading, spacing: DS.Spacing.sm) {
            Text(WorkoutFormat.name(line.name))
                .font(DS.Typography.card)
                .foregroundStyle(DS.Palette.textPrimary)
            Stepper("Подходы: \(line.sets)", value: $line.sets, in: WorkoutDraft.setsRange)
                .font(DS.Typography.body)
                .monospacedDigit()
            HStack(spacing: DS.Spacing.md) {
                field("Повторы", text: $line.reps, keyboard: .default)
                field("Вес, кг", text: $line.weight, keyboard: .decimalPad)
            }
        }
        .padding(.vertical, DS.Spacing.xs)
    }

    private func field(_ title: String, text: Binding<String>, keyboard: UIKeyboardType) -> some View {
        VStack(alignment: .leading, spacing: DS.Spacing.xs) {
            Text(title)
                .font(DS.Typography.caption)
                .foregroundStyle(DS.Palette.textSecondary)
            TextField("—", text: text)
                .keyboardType(keyboard)
                .padding(.horizontal, DS.Spacing.md)
                .frame(minHeight: 44)
                .background(DS.Palette.surface, in: RoundedRectangle(cornerRadius: DS.Radius.chip, style: .continuous))
                .accessibilityLabel("\(line.name): \(title)")
        }
    }
}
