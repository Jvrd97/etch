// [review:need-review] PHASE-03/328
// summary: the workout of the day as a sheet — asking the AI with a wish and a length, reading its proposal with why and what is closed today, accepting, changing or skipping it, then ticking sets and finishing (with a question when some are not ticked)
import SwiftUI

struct WorkoutPlanView: View {
    @ObservedObject var model: WorkoutPlanViewModel

    @Environment(\.dismiss) private var dismiss
    @State private var wish = ""
    @State private var minutes: Int?
    @State private var isAskingAgain = false
    @State private var draft: DraftSheet?
    @State private var isFinishing = false
    /// Alive while the sheet is: the model keeps the day it holds.
    @State private var hold = SheetHold()
    /// A length button: five in a row at the usual text size, fewer when the text is large.
    @ScaledMetric(relativeTo: .caption) private var lengthWidth: CGFloat = 60

    private final class SheetHold {}

    private struct DraftSheet: Identifiable {
        let id = UUID()
        let draft: WorkoutDraft
    }

    private static let lengths = [30, 45, 60, 90]

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: DS.Spacing.lg) {
                    if let message = model.message {
                        Text(message)
                            .font(DS.Typography.caption)
                            .foregroundStyle(DS.Palette.amber)
                            .accessibilityIdentifier("workout.message")
                    }
                    content
                }
                .padding(DS.Spacing.lg)
            }
            .scrollDismissesKeyboard(.interactively)
            .refreshable { await model.show(date: model.date) }
            .dsScreenBackground()
            .navigationTitle(model.date.isEmpty ? "Тренировка" : TodayDateText.dayMonth(model.date))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Закрыть") { dismiss() } }
                if let plan = model.plan, plan.status != .done, !model.isProposing {
                    ToolbarItem(placement: .primaryAction) {
                        Button("Изменить") { draft = DraftSheet(draft: WorkoutDraft(plan: plan)) }
                            .accessibilityIdentifier("workout.edit")
                    }
                }
            }
            .sheet(item: $draft) { sheet in
                WorkoutEditorView(model: model, draft: sheet.draft)
            }
            .confirmationDialog("Отмечены не все подходы", isPresented: $isFinishing, titleVisibility: .visible) {
                Button("Сделал всё") { Task { await model.finish(markAll: true) } }
                Button("Записать как есть") { Task { await model.finish(markAll: false) } }
                Button("Ещё не закончил", role: .cancel) {}
            }
        }
        .presentationDragIndicator(.visible)
        .onAppear { model.openSheet = hold }
    }

    @ViewBuilder
    private var content: some View {
        if model.isProposing {
            proposing
        } else if model.state == .idle || model.state == .loading {
            NeonLoader(label: "Смотрю план").frame(maxWidth: .infinity, minHeight: 320)
        } else if case .failure(let message) = model.state {
            DSErrorState(message: message) { Task { await model.show(date: model.date) } }
                .frame(minHeight: 320)
        } else if let plan = model.plan {
            loaded(plan)
        } else {
            ask
        }
    }

    private var proposing: some View {
        VStack(spacing: DS.Spacing.lg) {
            NeonLoader(label: "AI смотрит на сон, пульс и прошлые тренировки").frame(minHeight: 160)
            Text("Обычно это занимает до минуты. Экран можно закрыть.")
                .font(DS.Typography.caption)
                .foregroundStyle(DS.Palette.textSecondary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity, minHeight: 320)
    }

    // MARK: Asking

    private var ask: some View {
        VStack(alignment: .leading, spacing: DS.Spacing.lg) {
            Text("Что потренировать?")
                .font(DS.Typography.h1)
                .foregroundStyle(DS.Palette.textPrimary)
            askForm
            Button("Составить самому") { draft = DraftSheet(draft: WorkoutDraft(plan: nil)) }
                .buttonStyle(LimeButtonStyle(prominent: false))
                .accessibilityIdentifier("workout.manual")
        }
    }

    private var askForm: some View {
        VStack(alignment: .leading, spacing: DS.Spacing.lg) {
            TextField("Пожелание: спина, дома, без штанги…", text: $wish, axis: .vertical)
                .lineLimit(2...4)
                .font(DS.Typography.body)
                .foregroundStyle(DS.Palette.textPrimary)
                .padding(DS.Spacing.lg)
                .background(DS.Palette.card, in: RoundedRectangle(cornerRadius: DS.Radius.control, style: .continuous))
                .accessibilityIdentifier("workout.wish")
                .onChange(of: wish) { _, text in
                    if text.count > WorkoutDraft.maxWishLength { wish = String(text.prefix(WorkoutDraft.maxWishLength)) }
                }
            VStack(alignment: .leading, spacing: DS.Spacing.sm) {
                Text("Сколько минут")
                    .font(DS.Typography.caption)
                    .foregroundStyle(DS.Palette.textSecondary)
                LazyVGrid(columns: [GridItem(.adaptive(minimum: lengthWidth), spacing: DS.Spacing.sm)], spacing: DS.Spacing.sm) {
                    ForEach(Self.lengths, id: \.self) { length in
                        lengthButton("\(length)", value: length)
                    }
                    lengthButton("любое", value: nil)
                }
            }
            Button("Подобрать тренировку") {
                isAskingAgain = false
                Task { await model.propose(wish: wish, minutes: minutes) }
            }
            .buttonStyle(LimeButtonStyle())
            .accessibilityIdentifier("workout.propose")
        }
    }

    private func lengthButton(_ title: String, value: Int?) -> some View {
        let isChosen = minutes == value
        return Button { minutes = value } label: {
            Text(title)
                .font(DS.Typography.caption)
                .monospacedDigit()
                .foregroundStyle(isChosen ? Color.black : DS.Palette.textPrimary)
                .frame(maxWidth: .infinity, minHeight: 44)
                .background(isChosen ? DS.Palette.lime : DS.Palette.card, in: Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isChosen ? .isSelected : [])
    }

    // MARK: The plan

    @ViewBuilder
    private func loaded(_ plan: WorkoutPlanDTO) -> some View {
        header(plan)
        if plan.status == .skipped {
            Text("Сегодня без тренировки. Передумали — нажмите «Всё-таки пойду».")
                .font(DS.Typography.body)
                .foregroundStyle(DS.Palette.textSecondary)
        } else {
            ForEach(Array(plan.exercises.enumerated()), id: \.offset) { index, exercise in
                WorkoutExerciseCard(exercise: exercise, isActive: plan.status == .accepted && !model.isSaving, showsDone: plan.status != .proposed) { number in
                    Task { await model.tapSet(exercise: index, number: number) }
                }
            }
            limits(plan)
        }
        actions(plan)
    }

    private func header(_ plan: WorkoutPlanDTO) -> some View {
        VStack(alignment: .leading, spacing: DS.Spacing.md) {
            Text(plan.title)
                .font(DS.Typography.h1)
                .foregroundStyle(DS.Palette.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
            ViewThatFits(in: .horizontal) {
                HStack(spacing: DS.Spacing.sm) { chips(plan) }
                VStack(alignment: .leading, spacing: DS.Spacing.sm) { chips(plan) }
            }
            if !plan.why.isEmpty {
                Text(plan.why)
                    .font(DS.Typography.body)
                    .foregroundStyle(DS.Palette.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if plan.status == .accepted {
                VStack(alignment: .leading, spacing: DS.Spacing.xs) {
                    WorkoutBar(fraction: Double(plan.doneSets) / Double(max(plan.totalSets, 1))).frame(height: 8)
                    Text("Подходы: \(plan.doneSets) из \(plan.totalSets)")
                        .font(DS.Typography.caption)
                        .monospacedDigit()
                        .foregroundStyle(DS.Palette.textSecondary)
                }
            }
        }
    }

    @ViewBuilder
    private func chips(_ plan: WorkoutPlanDTO) -> some View {
        DSChip(title: "\(plan.minutes) мин", systemImage: "clock")
        if let reserve = WorkoutFormat.reserve(plan.rir) { DSChip(title: reserve, systemImage: "gauge.with.needle", color: DS.Palette.sky) }
        if plan.status == .done { DSChip(title: "сделано", systemImage: "checkmark") }
    }

    /// What the rules held back, so a shorter list is not a mystery.
    @ViewBuilder
    private func limits(_ plan: WorkoutPlanDTO) -> some View {
        let reasons = Array(NSOrderedSet(array: plan.gates.map(\.reason) + plan.excluded.map(\.reason))) as? [String] ?? []
        if !reasons.isEmpty, plan.status != .done {
            DisclosureGroup {
                VStack(alignment: .leading, spacing: DS.Spacing.sm) {
                    ForEach(reasons, id: \.self) { reason in
                        Text(reason)
                            .font(DS.Typography.caption)
                            .foregroundStyle(DS.Palette.textSecondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                .padding(.top, DS.Spacing.sm)
            } label: {
                Label("Что учтено", systemImage: "shield.lefthalf.filled")
                    .font(DS.Typography.caption)
                    .foregroundStyle(DS.Palette.textSecondary)
            }
            .tint(DS.Palette.textSecondary)
        }
    }

    @ViewBuilder
    private func actions(_ plan: WorkoutPlanDTO) -> some View {
        VStack(spacing: DS.Spacing.md) {
            switch plan.status {
            case .proposed:
                Button("Беру") { Task { await model.accept() } }
                    .buttonStyle(LimeButtonStyle())
                    .accessibilityIdentifier("workout.accept")
                if isAskingAgain {
                    askForm
                } else {
                    Button("Другой вариант") { isAskingAgain = true }
                        .buttonStyle(LimeButtonStyle(prominent: false))
                        .accessibilityIdentifier("workout.again")
                }
                quietButton("Сегодня без тренировки") { await model.skip() }
            case .accepted:
                Button("Закончил") {
                    if plan.doneSets < plan.totalSets { isFinishing = true } else { Task { await model.finish(markAll: false) } }
                }
                .buttonStyle(LimeButtonStyle())
                .accessibilityIdentifier("workout.finish")
                quietButton("Сегодня без тренировки") { await model.skip() }
            case .skipped:
                Button("Всё-таки пойду") { Task { await model.accept() } }
                    .buttonStyle(LimeButtonStyle())
            case .done:
                quietButton("Вернуть в работу") { await model.accept() }
                    .accessibilityIdentifier("workout.reopen")
            }
        }
        .disabled(model.isSaving)
        .padding(.top, DS.Spacing.sm)
    }

    /// A choice that is there but does not call: grey words, the whole width takes the tap.
    private func quietButton(_ title: String, run: @escaping () async -> Void) -> some View {
        Button { Task { await run() } } label: {
            Text(title)
                .font(DS.Typography.caption)
                .foregroundStyle(DS.Palette.textSecondary)
                .frame(maxWidth: .infinity, minHeight: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

/// One movement: what and how much, and a dot per set to tick.
private struct WorkoutExerciseCard: View {
    let exercise: WorkoutExerciseDTO
    let isActive: Bool
    let showsDone: Bool
    let onTap: (Int) -> Void

    private static let dot: CGFloat = 36

    var body: some View {
        let isDone = showsDone && exercise.doneSets >= exercise.sets
        Card {
            VStack(alignment: .leading, spacing: DS.Spacing.md) {
                HStack(alignment: .top, spacing: DS.Spacing.md) {
                    Image(systemName: WorkoutFormat.icon(exercise.pattern))
                        .font(DS.Typography.card)
                        .foregroundStyle(DS.Palette.lime)
                        .frame(width: 28)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(WorkoutFormat.name(exercise.name))
                            .font(DS.Typography.card)
                            .foregroundStyle(isDone ? DS.Palette.textSecondary : DS.Palette.textPrimary)
                        Text(WorkoutFormat.line(sets: exercise.sets, reps: exercise.reps, weightKg: exercise.weightKg))
                            .font(DS.Typography.number)
                            .monospacedDigit()
                            .foregroundStyle(DS.Palette.lime)
                        if let note = exercise.note, !note.isEmpty {
                            Text(note)
                                .font(DS.Typography.caption)
                                .foregroundStyle(DS.Palette.textSecondary)
                        }
                    }
                    Spacer(minLength: 0)
                }
                if showsDone {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 44), spacing: DS.Spacing.sm)], alignment: .leading, spacing: DS.Spacing.sm) {
                        ForEach(1...max(exercise.sets, 1), id: \.self) { number in
                            setButton(number)
                        }
                    }
                }
            }
        }
    }

    private func setButton(_ number: Int) -> some View {
        let isFilled = number <= exercise.doneSets
        return Button { onTap(number) } label: {
            Group {
                if isFilled { Image(systemName: "checkmark") } else { Text("\(number)") }
            }
            .font(DS.Typography.caption)
            .foregroundStyle(isFilled ? Color.black : DS.Palette.textSecondary)
            .frame(width: Self.dot, height: Self.dot)
            .background(isFilled ? DS.Palette.lime : DS.Palette.track, in: Circle())
            .frame(width: 44, height: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!isActive)
        .sensoryFeedback(.impact(weight: .light), trigger: isFilled)
        .accessibilityLabel("\(exercise.name), подход \(number)")
        .accessibilityAddTraits(isFilled ? .isSelected : [])
        .accessibilityIdentifier("workout.set.\(exercise.name).\(number)")
    }
}
