// [review:need-review] PHASE-03/336
// summary: PHASE-03/336 — the bars grow and shrink to a new value instead of jumping
// [review:need-review] PHASE-03/327
// summary: a row of small bars, one per day, today in full lime; a day without a record is a dot on the floor; hidden from VoiceOver, the button or card around it speaks
import SwiftUI

struct SparkBars: View {
    let values: [Double?]
    var spacing: CGFloat = 2

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private static let minBar: CGFloat = 3
    private static let pastOpacity = 0.42

    /// Bar heights as a share of the tallest one; nil stays nil. A window where every value is zero or
    /// less has no scale, so its days read as recorded and flat.
    static func fractions(_ values: [Double?]) -> [Double?] {
        let top = values.compactMap { $0 }.max() ?? 0
        return values.map { value in
            value.map { top > 0 ? min(max($0 / top, 0), 1) : 0 }
        }
    }

    var body: some View {
        let fractions = Self.fractions(values)
        GeometryReader { proxy in
            HStack(alignment: .bottom, spacing: spacing) {
                ForEach(Array(fractions.enumerated()), id: \.offset) { index, fraction in
                    let isToday = index == fractions.count - 1
                    Capsule()
                        .fill(fraction == nil ? DS.Palette.track : DS.Palette.lime.opacity(isToday ? 1 : Self.pastOpacity))
                        .frame(maxWidth: .infinity)
                        .frame(height: max(Self.minBar, proxy.size.height * (fraction ?? 0)))
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
            .animation(reduceMotion ? nil : DS.Motion.sheet, value: fractions)
        }
        .accessibilityHidden(true)
    }
}
