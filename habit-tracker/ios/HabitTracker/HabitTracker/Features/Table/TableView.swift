// [review:need-review] PHASE-03/327 — words of the screen in Russian: days, numbers with a comma, «да»/«нет», the names of the fields behind a cell
// [review:need-review] PHASE-01/32-ios-lime-tech-design-pass, PHASE-01/11-ios-read-cache, PHASE-01/208
// summary: Table screen — Lime Tech dark restyle: contributions-style grid, lime-tinted filled cells, neon loader; offline banner atop when the window came from the read cache
// [review:need-review] PHASE-03/310
// summary: PHASE-03/310 — opens on the cached window, reads again only what is not recent, a failed re-read is a line above the grid
import SwiftUI

struct TableView: View {
    @StateObject private var viewModel: TableViewModel
    @State private var selectedCell: TableCellSelection?

    init(viewModel: TableViewModel) {
        _viewModel = StateObject(wrappedValue: viewModel)
    }

    private enum Metrics {
        static let dateColumnWidth: CGFloat = 96
        static let valueColumnWidth: CGFloat = 88
        static let loaderFooterHeight: CGFloat = 64
    }

    var body: some View {
        VStack(spacing: 0) {
            if let offlineAsOf = viewModel.offlineAsOf {
                OfflineBanner(updatedAt: offlineAsOf)
            }
            if let problem = viewModel.refreshError {
                Text(problem)
                    .font(DS.Typography.caption)
                    .foregroundStyle(DS.Palette.danger)
                    .padding(.horizontal, DS.Spacing.md)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            content
        }
        .navigationTitle(MoreDestination.table.title)
        .dsScreenBackground()
        .onAppear { viewModel.showCached() }
        .task { await viewModel.appear() }
        .sheet(item: $selectedCell) { selection in
            TableCellDetailSheet(selection: selection, viewModel: viewModel)
        }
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
            grid
        }
    }

    private var grid: some View {
        ScrollView(.vertical) {
            ScrollView(.horizontal, showsIndicators: true) {
                Grid(alignment: .leading, horizontalSpacing: 0, verticalSpacing: 0) {
                    headerRow
                    Divider()
                    ForEach(viewModel.grid.rows) { row in
                        dataRow(row)
                        Divider()
                    }
                }
                .padding(.horizontal)
            }
            loadOlderFooter
        }
        .refreshable {
            await viewModel.load()
        }
    }

    private var headerRow: some View {
        GridRow {
            Text("День")
                .font(DS.Typography.caption)
                .foregroundStyle(DS.Palette.textSecondary)
                .frame(width: Metrics.dateColumnWidth, alignment: .leading)
            ForEach(viewModel.grid.columns) { column in
                Text(column.title)
                    .font(DS.Typography.caption)
                    .foregroundStyle(DS.Palette.textSecondary)
                    .lineLimit(1)
                    .frame(width: Metrics.valueColumnWidth, alignment: .center)
            }
        }
        .padding(.vertical, DS.Spacing.sm)
    }

    private func dataRow(_ row: TableGridRow) -> some View {
        GridRow {
            Text(viewModel.dayTitle(row.date))
                .font(DS.Typography.caption)
                .monospacedDigit()
                .foregroundStyle(DS.Palette.textSecondary)
                .frame(width: Metrics.dateColumnWidth, alignment: .leading)
            ForEach(Array(viewModel.grid.columns.enumerated()), id: \.element.id) { index, column in
                cellButton(row: row, column: column, cell: row.cells[index])
            }
        }
        .padding(.vertical, DS.Spacing.sm)
    }

    @ViewBuilder
    private func cellButton(
        row: TableGridRow, column: TableGridColumn, cell: TableGridCell
    ) -> some View {
        if cell.isEmpty {
            Text(ValueText.empty)
                .foregroundStyle(DS.Palette.textDisabled)
                .frame(width: Metrics.valueColumnWidth, alignment: .center)
        } else {
            Button {
                selectedCell = TableCellSelection(
                    date: row.date,
                    categoryId: column.categoryId,
                    fieldId: column.fieldId,
                    title: column.title
                )
            } label: {
                Text(ValueText.value(cell.value, type: column.fieldType))
                    .font(DS.Typography.caption)
                    .foregroundStyle(DS.Palette.lime)
                    .lineLimit(1)
                    .frame(width: Metrics.valueColumnWidth - DS.Spacing.sm, alignment: .center)
                    .padding(.vertical, DS.Spacing.xs)
                    .background(
                        RoundedRectangle(cornerRadius: DS.Radius.chip, style: .continuous)
                            .fill(DS.Palette.lime.opacity(0.14))
                    )
                    .frame(width: Metrics.valueColumnWidth, alignment: .center)
            }
            .buttonStyle(.plain)
        }
    }

    @ViewBuilder
    private var loadOlderFooter: some View {
        if viewModel.isLoadingOlder {
            NeonLoader()
                .frame(height: Metrics.loaderFooterHeight)
                .padding()
        } else {
            VStack(spacing: DS.Spacing.sm) {
                if let message = viewModel.loadOlderErrorMessage {
                    Text(message)
                        .font(DS.Typography.caption)
                        .foregroundStyle(DS.Palette.danger)
                }
                Button("Показать дни раньше") {
                    Task { await viewModel.loadOlder() }
                }
                .buttonStyle(LimeButtonStyle(prominent: false))
                .fixedSize()
            }
            .padding()
        }
    }
}

/// Identifies the tapped cell so the sheet can fetch the day's source entries.
struct TableCellSelection: Identifiable, Equatable {
    let date: String
    let categoryId: Int
    let fieldId: Int
    let title: String

    var id: String { "\(categoryId)-\(date)" }
}

/// Sheet listing the raw entries a cell's aggregated value was composed from.
struct TableCellDetailSheet: View {
    let selection: TableCellSelection
    let viewModel: TableViewModel

    @Environment(\.dismiss) private var dismiss

    private enum LoadState: Equatable {
        case loading
        case loaded([TableCellRecord])
        case failure(String)
    }

    @State private var state: LoadState = .loading

    var body: some View {
        NavigationStack {
            content
                .navigationTitle(selection.title)
                .navigationBarTitleDisplayMode(.inline)
                .dsScreenBackground()
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Готово") { dismiss() }
                    }
                }
        }
        .task { await load() }
    }

    @ViewBuilder
    private var content: some View {
        switch state {
        case .loading:
            NeonLoader(label: "Загружаю")
        case .failure(let message):
            Text(message)
                .font(DS.Typography.body)
                .foregroundStyle(DS.Palette.danger)
                .padding()
        case .loaded(let records) where records.isEmpty:
            Text("\(DayFormat.title(of: selection.date)): записей нет")
                .font(DS.Typography.body)
                .foregroundStyle(DS.Palette.textSecondary)
                .padding()
        case .loaded(let records):
            List {
                Section(DayFormat.title(of: selection.date)) {
                    ForEach(records) { record in
                        recordRow(record)
                    }
                    .listRowBackground(DS.Palette.card)
                }
            }
        }
    }

    private func recordRow(_ record: TableCellRecord) -> some View {
        VStack(alignment: .leading, spacing: DS.Spacing.xs) {
            ForEach(record.lines) { line in
                HStack {
                    Text(line.name)
                        .foregroundStyle(DS.Palette.textSecondary)
                    Spacer()
                    Text(line.value)
                        .foregroundStyle(DS.Palette.textPrimary)
                }
                .font(DS.Typography.body)
            }
        }
        .padding(.vertical, DS.Spacing.xs)
    }

    private func load() async {
        state = .loading
        do {
            state = .loaded(
                try await viewModel.fetchCellRecords(categoryId: selection.categoryId, date: selection.date)
            )
        } catch let error as APIClientError {
            state = .failure(error.userMessage)
        } catch {
            state = .failure("Что-то пошло не так")
        }
    }
}
