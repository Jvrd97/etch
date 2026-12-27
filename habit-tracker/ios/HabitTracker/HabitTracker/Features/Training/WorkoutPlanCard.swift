// [review:need-review] PHASE-03/328
// summary: the workout of the day as one card for Today, the summary and Day — a line that says where it stands, a bar of sets once accepted, a tap opens the whole workout; absent while the server does not know the feature
import SwiftUI

struct WorkoutPlanCard: View {
    @ObservedObject var model: WorkoutPlanViewModel
    /// The day the card stands on; a change of it reads another workout.
    let day: String
    @State private var isOpen = false

    private static let barHeight: CGFloat = 6

    var body: some View {
        content
            .task(id: day) { await model.show(date: day) }
            .sheet(isPresented: $isOpen) { WorkoutPlanView(model: model) }
    }

    @ViewBuilder
    private var content: some View {
        switch model.state {
        case .idle, .unsupported:
            // Something has to stand here for `.task` to run on.
            Color.clear.frame(height: 0)
        case .loading:
            card(line: "Смотрю план…", isBusy: true)
        case .failure(let message):
            card(line: message, isBusy: false)
        case .loaded:
            card(line: model.isProposing ? "AI подбирает тренировку…" : WorkoutFormat.cardLine(model.plan), isBusy: model.isProposing)
        }
    }

    private func card(line: String, isBusy: Bool) -> some View {
        Button { isOpen = true } label: {
            Card {
                VStack(alignment: .leading, spacing: DS.Spacing.md) {
                    HStack(spacing: DS.Spacing.md) {
                        Image(systemName: model.plan?.status == .done ? "checkmark" : "dumbbell.fill")
                            .font(DS.Typography.card)
                            .foregroundStyle(DS.Palette.lime)
                            .frame(width: 40, height: 40)
                            .background(DS.Palette.lime.opacity(0.14), in: RoundedRectangle(cornerRadius: DS.Radius.chip, style: .continuous))
                        VStack(alignment: .leading, spacing: 2) {
                            Text(model.plan?.status == .skipped ? "Тренировка" : model.plan?.title ?? "Тренировка")
                                .font(DS.Typography.card)
                                .foregroundStyle(DS.Palette.textPrimary)
                                .lineLimit(2)
                            Text(line)
                                .font(DS.Typography.caption)
                                .monospacedDigit()
                                .foregroundStyle(DS.Palette.textSecondary)
                                .lineLimit(2)
                        }
                        Spacer(minLength: 0)
                        if isBusy {
                            ProgressView().tint(DS.Palette.lime)
                        } else if let action {
                            DSChip(title: action)
                        } else {
                            Image(systemName: "chevron.right")
                                .font(DS.Typography.caption)
                                .foregroundStyle(DS.Palette.textDisabled)
                        }
                    }
                    if let plan = model.plan, plan.status == .accepted {
                        WorkoutBar(fraction: Double(plan.doneSets) / Double(max(plan.totalSets, 1))).frame(height: Self.barHeight)
                    }
                }
                .multilineTextAlignment(.leading)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("workout.card")
    }

    /// The one word that says what a tap is for; nothing once the plan is a matter of doing.
    private var action: String? {
        guard model.state == .loaded else { return nil }
        switch model.plan?.status {
        case nil: return "Подобрать"
        case .proposed: return "Посмотреть"
        case .accepted, .done, .skipped: return nil
        }
    }
}

struct WorkoutBar: View {
    let fraction: Double

    var body: some View {
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                Capsule().fill(DS.Palette.track)
                Capsule().fill(DS.Palette.lime)
                    .frame(width: fraction > 0 ? max(proxy.size.height, proxy.size.width * min(fraction, 1)) : 0)
            }
        }
        .accessibilityHidden(true)
    }
}
