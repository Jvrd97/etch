// [review:need-review] PHASE-03/339
// summary: the one input of a category field, whatever its type — typed text for every kind, and for a duration, a time of day or a date with a time also the wheels under it; the binding always holds the server's form of the value (or the typed text while it cannot be read, which `FieldInputValue.isValid` refuses)
import SwiftUI

struct FieldInput: View {
    enum Style {
        /// The name on the left, the value on the right: a row of a form.
        case labeled
        /// The name as the placeholder of the input: a row with a button of its own beside it.
        case plain
    }

    let field: FieldDTO
    /// The value in the server's form.
    @Binding var value: String
    var style: Style = .labeled
    /// Wheels open with the screen; otherwise the clock sign opens them.
    var showsWheels = true
    /// The input takes the keyboard as soon as it is on screen.
    var takesFocus = false
    /// The day a time of a `datetime` field belongs to.
    var day = DeviceDay.today()

    /// What the person sees and types; follows `value` when something else changes it.
    @State private var typed = ""
    @State private var wheelsOpen: Bool?
    /// A row scrolled back on screen must not take the keyboard again.
    @State private var hasTakenFocus = false
    @FocusState private var focused: Bool

    private var hasWheels: Bool {
        switch field.fieldType {
        case .duration, .time, .datetime: return true
        case .number, .text, .boolean, .date, .select, .unknown: return false
        }
    }

    private var isOpen: Bool { wheelsOpen ?? showsWheels }

    var body: some View {
        switch field.fieldType {
        case .boolean:
            Toggle(field.name, isOn: Binding(
                get: { PlanFactLogic.isTrue(value) },
                set: { value = $0 ? "true" : "false" }
            ))
            .accessibilityIdentifier("field.\(field.id)")
        case .select:
            HStack(spacing: DS.Spacing.sm) {
                // A picker shows its own name only inside a form.
                Text(field.name)
                    .foregroundStyle(DS.Palette.textPrimary)
                    .accessibilityHidden(true)
                Spacer(minLength: DS.Spacing.sm)
                Picker(field.name, selection: $value) {
                    Text("—").tag("")
                    ForEach(options, id: \.self) { Text($0).tag($0) }
                }
                .labelsHidden()
                .accessibilityIdentifier("field.\(field.id)")
            }
        case .number, .text, .date, .datetime, .time, .duration, .unknown:
            VStack(alignment: .leading, spacing: DS.Spacing.sm) {
                inputRow
                if !FieldInputValue.isValid(value, type: field.fieldType) {
                    Text(hint).font(DS.Typography.caption).foregroundStyle(DS.Palette.danger)
                }
                if hasWheels, isOpen { wheels }
            }
            .onAppear {
                adopt()
                if takesFocus, !hasTakenFocus {
                    hasTakenFocus = true
                    focused = true
                }
            }
            .onChange(of: value) { follow() }
        }
    }

    /// The saved answers of a list field plus the one stored, if the list has lost it since.
    private var options: [String] {
        let listed = FieldOptions.decode(field.options)
        return value.isEmpty || listed.contains(value) ? listed : listed + [value]
    }

    @ViewBuilder
    private var inputRow: some View {
        HStack(spacing: DS.Spacing.sm) {
            if style == .labeled {
                Text(field.name)
                    .foregroundStyle(DS.Palette.textPrimary)
                Spacer(minLength: DS.Spacing.sm)
            }
            TextField(placeholder, text: Binding(get: { typed }, set: { type($0) }), axis: field.fieldType == .text ? .vertical : .horizontal)
                .lineLimit(1...4)
                .keyboardType(keyboard)
                .autocorrectionDisabled(hasWheels)
                .multilineTextAlignment(style == .labeled ? .trailing : .leading)
                .foregroundStyle(DS.Palette.textPrimary)
                .focused($focused)
                .accessibilityLabel(field.name)
                .accessibilityIdentifier("field.\(field.id)")
            if hasWheels {
                Button {
                    // The keyboard and the wheels would share one screen badly.
                    focused = false
                    withAnimation(DS.Motion.sheet) { wheelsOpen = !isOpen }
                } label: {
                    Image(systemName: "clock")
                        .foregroundStyle(isOpen ? DS.Palette.lime : DS.Palette.textSecondary)
                        .frame(minWidth: 32, minHeight: 32)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.borderless)
                .accessibilityLabel(isOpen ? "Скрыть барабаны" : "Выбрать барабанами")
                .accessibilityIdentifier("field.wheels.\(field.id)")
            }
        }
    }

    private var placeholder: String {
        if style == .plain { return hasWheels ? "\(field.name): \(hint)" : field.name }
        return hasWheels ? hint : "—"
    }

    /// How a time is typed; the same words answer a text that cannot be read.
    private var hint: String {
        switch field.fieldType {
        case .duration: return "минуты или ч:мм"
        case .time, .datetime: return "чч:мм"
        case .number: return "нужно число"
        case .text, .boolean, .date, .select, .unknown: return ""
        }
    }

    private var keyboard: UIKeyboardType {
        switch field.fieldType {
        case .number: return .decimalPad
        case .duration, .time, .datetime: return .numbersAndPunctuation
        case .text, .boolean, .date, .select, .unknown: return .default
        }
    }

    // MARK: Wheels

    @ViewBuilder
    private var wheels: some View {
        VStack(spacing: DS.Spacing.xs) {
            if field.fieldType == .duration {
                let (hours, minutes, seconds) = FieldInputValue.split(FieldInputValue.wholeSeconds(value) ?? 0)
                TimeWheels(wheels: TimeWheels.Wheel.durationParts, values: [hours, minutes, seconds]) { turned in
                    let total = turned[0] * FieldInputValue.secondsPerHour
                        + turned[1] * FieldInputValue.secondsPerMinute + turned[2]
                    // Wheels at zero are no answer yet, the same as an empty field.
                    set(total == 0 ? "" : String(total))
                }
                .frame(height: TimeWheels.height)
                .clipped()
                .accessibilityLabel(field.name)
            } else {
                let shown = clockShown
                TimeWheels(wheels: TimeWheels.Wheel.clockParts, values: [shown.hours, shown.minutes]) { turned in
                    setClock(FieldInputValue.clock(hours: turned[0], minutes: turned[1]))
                }
                .frame(height: TimeWheels.height)
                .clipped()
                .accessibilityLabel(field.name)
                Button { setClock(Self.clockNow()) } label: {
                    Text("Сейчас")
                        .font(DS.Typography.caption)
                        .foregroundStyle(DS.Palette.lime)
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.borderless)
                .accessibilityIdentifier("field.now.\(field.id)")
            }
        }
    }

    /// The clock of the value, or of now while the field is empty: near what is most often meant.
    private var clockShown: (hours: Int, minutes: Int) {
        let clock = value.isEmpty ? Self.clockNow() : String(value.split(separator: "T").last ?? "")
        let parts = (FieldInputValue.clock(clock) ?? Self.clockNow()).split(separator: ":").compactMap { Int($0) }
        return parts.count == 2 ? (parts[0], parts[1]) : (0, 0)
    }

    private func setClock(_ clock: String) {
        guard field.fieldType == .datetime else { return set(clock) }
        let kept = value.split(separator: "T").first.map(String.init).flatMap { DayFormat.isDay($0) ? $0 : nil }
        set("\(kept ?? day)T\(clock)")
    }

    private static func clockNow() -> String {
        let parts = Calendar.current.dateComponents([.hour, .minute], from: Date())
        return FieldInputValue.clock(hours: parts.hour ?? 0, minutes: parts.minute ?? 0)
    }

    // MARK: Text against value

    private func type(_ text: String) {
        typed = text
        // A time typed alone is a time of the entry's day.
        if field.fieldType == .datetime, let clock = FieldInputValue.clock(text) {
            value = "\(day)T\(clock)"
        } else {
            value = FieldInputValue.kept(text, type: field.fieldType)
        }
    }

    private func set(_ stored: String) {
        focused = false
        value = stored
        typed = FieldInputValue.typed(stored, type: field.fieldType)
    }

    /// An old value in words («1m») opens as the seconds it means, ready to be saved right.
    private func adopt() {
        if !FieldInputValue.isValid(value, type: field.fieldType),
           let readable = FieldInputValue.stored(value, type: field.fieldType) {
            value = readable
        }
        typed = FieldInputValue.typed(value, type: field.fieldType)
    }

    /// The value moved without the keyboard — a default, a cleared form: the text follows it.
    private func follow() {
        let meant = FieldInputValue.kept(typed, type: field.fieldType)
        guard meant != value else { return }
        if field.fieldType == .datetime, let clock = FieldInputValue.clock(typed), value.hasSuffix("T\(clock)") { return }
        typed = FieldInputValue.typed(value, type: field.fieldType)
    }
}

/// A number pad has no key of its own that closes it.
enum Keyboard {
    @MainActor
    static func hide() {
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
    }
}

/// The answers of a `select` field: a JSON array in `options`, or the comma list of an old one.
enum FieldOptions {
    static func decode(_ raw: String?) -> [String] {
        guard let raw, !raw.isEmpty else { return [] }
        if let data = raw.data(using: .utf8), let list = try? JSONDecoder().decode([String].self, from: data) { return list }
        return raw.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }
}
