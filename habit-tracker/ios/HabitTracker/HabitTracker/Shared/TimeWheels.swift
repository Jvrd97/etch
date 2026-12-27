// [review:need-review] PHASE-03/339
// summary: the wheels of the system clock for hours, minutes and seconds — one UIPickerView, so a drag on one wheel never lands on its neighbour; it reports only what the person turned, not what the text field set
import SwiftUI
import UIKit

/// Wheels side by side, each from zero to its count.
struct TimeWheels: UIViewRepresentable {
    struct Wheel: Equatable {
        let count: Int
        let unit: String
        /// «07» of a clock against «7» of an amount.
        var isPadded = false

        static let durationParts = [Wheel(count: 24, unit: "ч"), Wheel(count: 60, unit: "мин"), Wheel(count: 60, unit: "с")]
        static let clockParts = [Wheel(count: 24, unit: "ч", isPadded: true), Wheel(count: 60, unit: "мин", isPadded: true)]
    }

    static let height: CGFloat = 132

    let wheels: [Wheel]
    /// One number per wheel; a number past the wheel's end stands on its last row and is kept until that
    /// wheel is turned.
    let values: [Int]
    let onTurn: ([Int]) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> UIPickerView {
        let picker = UIPickerView()
        picker.dataSource = context.coordinator
        picker.delegate = context.coordinator
        picker.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        picker.setContentCompressionResistancePriority(.defaultLow, for: .vertical)
        return picker
    }

    func updateUIView(_ picker: UIPickerView, context: Context) {
        context.coordinator.owner = self
        for (component, wheel) in wheels.enumerated() {
            let row = min(max(values[component], 0), wheel.count - 1)
            if picker.selectedRow(inComponent: component) != row {
                picker.selectRow(row, inComponent: component, animated: context.transaction.animation != nil)
            }
        }
    }

    final class Coordinator: NSObject, UIPickerViewDataSource, UIPickerViewDelegate {
        var owner: TimeWheels

        init(_ owner: TimeWheels) { self.owner = owner }

        func numberOfComponents(in pickerView: UIPickerView) -> Int { owner.wheels.count }

        func pickerView(_ pickerView: UIPickerView, numberOfRowsInComponent component: Int) -> Int {
            owner.wheels[component].count
        }

        func pickerView(_ pickerView: UIPickerView, rowHeightForComponent component: Int) -> CGFloat { 34 }

        func pickerView(_ pickerView: UIPickerView, viewForRow row: Int, forComponent component: Int, reusing view: UIView?) -> UIView {
            let label = (view as? UILabel) ?? UILabel()
            let wheel = owner.wheels[component]
            let number = wheel.isPadded && row < 10 ? "0\(row)" : String(row)
            label.text = "\(number) \(wheel.unit)"
            label.textAlignment = .center
            label.textColor = .white
            label.adjustsFontForContentSizeCategory = false
            label.font = .monospacedDigitSystemFont(ofSize: 19, weight: .medium)
            return label
        }

        func pickerView(_ pickerView: UIPickerView, didSelectRow row: Int, inComponent component: Int) {
            owner.onTurn(owner.wheels.indices.map { index in
                index != component && owner.values[index] >= owner.wheels[index].count
                    ? owner.values[index] : pickerView.selectedRow(inComponent: index)
            })
        }
    }
}
