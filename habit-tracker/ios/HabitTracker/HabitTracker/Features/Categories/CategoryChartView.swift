// [review:need-review] PHASE-01/36-ios-category-charts
// [review:need-review] PHASE-03/327 — words in Russian, a soft fill under a single line
// [review:need-review] PHASE-03/332
// summary: PHASE-03/332 — one metric at a time, chosen by chips; minutes and times of day are worded on the axis; a period without ticks says so instead of drawing an empty grid
// summary: Swift Charts view for the category detail screen — multi-line value chart (legend, Per day | Cumulative, 7/30/90/all periods) for number/time fields; "X of N" bar + streak badges for checklist categories; Lime Tech styling
import SwiftUI
import Charts

/// Category chart card: the line of one number or time, or an "X of N" bar with streak badges for the ticks. Reads its state (period,
/// mode, series, points) from `CategoryDetailViewModel`.
struct CategoryChartView: View {
    @ObservedObject var viewModel: CategoryDetailViewModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private static let axisDateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter
    }()

    var body: some View {
        let metrics = viewModel.chartMetrics
        VStack(alignment: .leading, spacing: DS.Spacing.md) {
            if metrics.count > 1 { metricPicker(metrics) }
            if metrics.isEmpty {
                Text("Числа и отметки появятся здесь. У этой привычки пока только текст.")
                    .font(DS.Typography.caption)
                    .foregroundStyle(DS.Palette.textSecondary)
                    .frame(maxWidth: .infinity, minHeight: Self.emptyHeight)
            } else {
                periodPicker
                if let series = viewModel.activeSeries {
                    if series.kind.addsUp { modePicker }
                    lineChart(series)
                } else {
                    checklistChart
                }
            }
        }
    }

    private static let emptyHeight: CGFloat = 120

    // MARK: - Controls

    /// What to show: one number, one time, or the ticks. They have no common scale, so one at a time.
    private func metricPicker(_ metrics: [ChartMetric]) -> some View {
        let active = viewModel.activeMetric?.id
        return ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: DS.Spacing.sm) {
                ForEach(metrics) { metric in
                    let isOn = metric.id == active
                    Button {
                        viewModel.selectedMetricID = metric.id
                    } label: {
                        Text(metric.title)
                            .font(DS.Typography.caption)
                            .foregroundStyle(isOn ? Color.black : DS.Palette.textPrimary)
                            .padding(.horizontal, DS.Spacing.md)
                            .frame(minHeight: 34)
                            .background(Capsule().fill(isOn ? DS.Palette.lime : DS.Palette.track))
                            .frame(minHeight: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(isOn ? .isSelected : [])
                    .accessibilityIdentifier("chart.metric.\(metric.id)")
                }
            }
        }
    }

    private var periodPicker: some View {
        Picker("Период", selection: $viewModel.selectedPeriod) {
            ForEach(ChartPeriod.allCases) { period in
                Text(period.label).tag(period)
            }
        }
        .pickerStyle(.segmented)
    }

    private var modePicker: some View {
        Picker("Режим", selection: $viewModel.chartMode) {
            ForEach(ChartMode.allCases) { mode in
                Text(mode.label).tag(mode)
            }
        }
        .pickerStyle(.segmented)
    }

    // MARK: - Line chart

    /// One drawable sample: a non-null value of the line on one day.
    private struct LineSample: Identifiable, Equatable {
        let id: String
        let date: Date
        let value: Double
    }

    private func lineSamples(_ series: ChartSeries) -> [LineSample] {
        viewModel.linePoints.compactMap { point in
            guard let value = point.values[series.fieldId] ?? nil,
                  let date = Self.axisDateFormatter.date(from: point.date) else { return nil }
            return LineSample(id: point.date, date: date, value: value)
        }
    }

    @ViewBuilder
    private func lineChart(_ series: ChartSeries) -> some View {
        let samples = lineSamples(series)
        if samples.isEmpty {
            emptyChart
        } else {
            let color = Color(hex: series.colorHex) ?? DS.Palette.lime
            // A time of day has no zero to grow from: its line stands on the lowest value shown.
            let floor = series.kind == .clock ? samples.map(\.value).min() ?? 0 : 0
            Chart(samples) { sample in
                AreaMark(
                    x: .value("День", sample.date, unit: .day),
                    yStart: .value("Низ", floor),
                    yEnd: .value(series.name, sample.value)
                )
                .interpolationMethod(.monotone)
                .foregroundStyle(
                    LinearGradient(colors: [color.opacity(0.28), color.opacity(0)], startPoint: .top, endPoint: .bottom)
                )
                LineMark(
                    x: .value("День", sample.date, unit: .day),
                    y: .value(series.name, sample.value)
                )
                .foregroundStyle(color)
                .interpolationMethod(.monotone)
                PointMark(
                    x: .value("День", sample.date, unit: .day),
                    y: .value(series.name, sample.value)
                )
                .foregroundStyle(color)
                .symbolSize(samples.count > Self.denseSamples ? 10 : 28)
            }
            .chartXAxis { axisMarks }
            .chartYScale(domain: .automatic(includesZero: series.kind != .clock))
            .chartYAxis {
                AxisMarks(values: .automatic(desiredCount: 4)) { mark in
                    AxisGridLine().foregroundStyle(DS.Palette.cardStroke)
                    AxisValueLabel {
                        if let value = mark.as(Double.self) { Text(series.kind.label(value)) }
                    }
                    .foregroundStyle(DS.Palette.textSecondary)
                }
            }
            .animation(reduceMotion ? nil : DS.Motion.sheet, value: samples)
            .frame(height: 220)
            .accessibilityIdentifier("chart.line")
        }
    }

    /// Above this many days the dots of the line would touch.
    private static let denseSamples = 31

    private var axisMarks: some AxisContent {
        AxisMarks(values: .automatic(desiredCount: 4)) { _ in
            AxisGridLine().foregroundStyle(DS.Palette.cardStroke)
            AxisValueLabel(format: .dateTime.day().month(.abbreviated).locale(Locale(identifier: "ru_RU")))
                .foregroundStyle(DS.Palette.textSecondary)
        }
    }

    // MARK: - Checklist chart

    private struct BarSample: Identifiable, Equatable {
        let id: String
        let date: Date
        let done: Int
    }

    private var barSamples: [BarSample] {
        viewModel.checklistBarPoints.compactMap { point in
            guard let date = Self.axisDateFormatter.date(from: point.date) else { return nil }
            return BarSample(id: point.date, date: date, done: point.done)
        }
    }

    @ViewBuilder
    private var checklistChart: some View {
        let total = CategoryChart.booleanFields(viewModel.category.fields).count
        let samples = barSamples
        // Bars of zero height are an empty grid that looks broken: the words say it instead.
        if !samples.contains(where: { $0.done > 0 }) {
            Text("За этот период отметок нет.")
                .font(DS.Typography.caption)
                .foregroundStyle(DS.Palette.textSecondary)
                .frame(maxWidth: .infinity, minHeight: Self.emptyHeight)
        } else {
            Chart(samples) { sample in
                BarMark(
                    x: .value("День", sample.date, unit: .day),
                    y: .value("Сделано", sample.done)
                )
                .foregroundStyle(DS.Palette.lime)
                .cornerRadius(DS.Radius.chip / 3)
            }
            .chartYScale(domain: 0...Double(max(total, 1)))
            .chartXAxis { axisMarks }
            .animation(reduceMotion ? nil : DS.Motion.sheet, value: samples)
            .frame(height: 200)
        }
        streakBadges
    }

    private var streakBadges: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: DS.Spacing.sm) {
                ForEach(viewModel.fieldStreaks, id: \.field.id) { entry in
                    HStack(spacing: DS.Spacing.xs) {
                        Image(systemName: "flame.fill")
                            .foregroundStyle(entry.streak > 0 ? DS.Palette.lime : DS.Palette.textDisabled)
                        Text("\(entry.field.name) · \(entry.streak)")
                            .font(DS.Typography.caption)
                            .foregroundStyle(DS.Palette.textPrimary)
                    }
                    .padding(.horizontal, DS.Spacing.md)
                    .padding(.vertical, DS.Spacing.sm)
                    .background(
                        RoundedRectangle(cornerRadius: DS.Radius.chip, style: .continuous)
                            .fill(DS.Palette.surface)
                    )
                }
            }
        }
    }

    private var emptyChart: some View {
        Text("За этот период записей нет.")
            .font(DS.Typography.caption)
            .foregroundStyle(DS.Palette.textSecondary)
            .frame(maxWidth: .infinity, minHeight: Self.emptyHeight)
    }
}
