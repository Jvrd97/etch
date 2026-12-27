// [review:need-review] PHASE-03/327
// summary: the charts overview opened from Today — a period switch and one card per category with its bars and a caption, a tap opens the category's own chart; loading, error with a retry, empty; and the small bars button a Today card carries to its chart
import SwiftUI

struct ChartsView: View {
    @StateObject private var viewModel: ChartsViewModel

    init(viewModel: ChartsViewModel) {
        _viewModel = StateObject(wrappedValue: viewModel)
    }

    var body: some View {
        content
            .navigationTitle("Графики")
            .navigationBarTitleDisplayMode(.inline)
            .dsScreenBackground()
            .task { await viewModel.appear() }
    }

    @ViewBuilder
    private var content: some View {
        switch viewModel.state {
        case .loading:
            NeonLoader(label: "Загружаю графики")
        case .failure(let message):
            DSErrorState(message: message) { Task { await viewModel.load() } }
        case .loaded where viewModel.rows.isEmpty:
            DSEmptyState(
                title: "Графиков пока нет", systemImage: "chart.bar.xaxis",
                message: "Они появятся, когда будет хотя бы одна категория."
            )
        case .loaded:
            ScrollView {
                LazyVStack(spacing: DS.Spacing.md) {
                    Picker("Период", selection: $viewModel.period) {
                        ForEach(ChartsViewModel.periods) { Text($0.label).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    ForEach(viewModel.rows) { row in
                        NavigationLink {
                            CategoryDetailView(viewModel: .live(category: row.category))
                        } label: {
                            ChartOverviewCard(row: row)
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("charts.row.\(row.id)")
                    }
                }
                .padding(DS.Spacing.lg)
            }
            .refreshable { await viewModel.load() }
        }
    }
}

private struct ChartOverviewCard: View {
    let row: ChartsViewModel.Row

    private static let barsHeight: CGFloat = 56

    var body: some View {
        Card {
            VStack(alignment: .leading, spacing: DS.Spacing.md) {
                HStack(spacing: DS.Spacing.md) {
                    DSIconTile(icon: row.category.icon, name: row.category.name, colorHex: row.category.color)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(row.category.name)
                            .font(DS.Typography.card)
                            .foregroundStyle(DS.Palette.textPrimary)
                        Text(row.caption)
                            .font(DS.Typography.caption)
                            .foregroundStyle(DS.Palette.textSecondary)
                    }
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.right")
                        .font(DS.Typography.caption)
                        .foregroundStyle(DS.Palette.textDisabled)
                }
                if row.hasRecords {
                    SparkBars(values: row.values, spacing: row.values.count > ChartPeriod.thirtyDays.days ?? 0 ? 1 : 3)
                        .frame(height: Self.barsHeight)
                }
            }
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityHint("Открыть график")
    }
}

/// The way from a Today card to its chart: the last two weeks as bars, or a chart sign while they are not read.
struct ChartJumpButton: View {
    let category: CategoryDTO
    let values: [Double?]

    private static let width: CGFloat = 60
    private static let barsHeight: CGFloat = 22
    private static let minTap: CGFloat = 44

    var body: some View {
        NavigationLink {
            CategoryDetailView(viewModel: .live(category: category))
        } label: {
            Group {
                if values.contains(where: { $0 != nil }) {
                    SparkBars(values: values).frame(width: Self.width, height: Self.barsHeight)
                } else {
                    Image(systemName: "chart.bar.xaxis")
                        .font(DS.Typography.body)
                        .foregroundStyle(DS.Palette.textDisabled)
                }
            }
            .frame(minWidth: Self.minTap, minHeight: Self.minTap)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("График: \(category.name)")
        .accessibilityIdentifier("today.chart.\(category.id)")
    }
}
