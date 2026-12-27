// [review:need-review] PHASE-03/338
// summary: finding a habit by its name — the case, «ё» against «е» and the order of the words do not matter — and the search field both lists of habits share
import SwiftUI

enum HabitSearch {
    /// Every word of the query is somewhere in the name; an empty query finds every habit.
    static func matches(_ name: String, _ query: String) -> Bool {
        let name = folded(name)
        return words(query).allSatisfy(name.contains)
    }

    private static func words(_ query: String) -> [String] {
        folded(query).split(whereSeparator: \.isWhitespace).map(String.init)
    }

    private static func folded(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
    }
}

/// The search line over a list of habits. The cross empties the line and keeps the keyboard: the next word
/// is typed at once.
struct HabitSearchField: View {
    @Binding var query: String
    /// Set while the search has the screen to itself: from the first tap to «Отмена», an emptied line
    /// does not end it. A list that shows nothing but habits needs none.
    var isOpen: Binding<Bool>?
    @FocusState private var focused: Bool

    var body: some View {
        HStack(spacing: DS.Spacing.md) {
            line
            if let isOpen, isOpen.wrappedValue {
                Button("Отмена") {
                    query = ""
                    focused = false
                    isOpen.wrappedValue = false
                }
                .buttonStyle(.plain)
                .foregroundStyle(DS.Palette.lime)
                .frame(minHeight: 44)
                .accessibilityIdentifier("habits.search.cancel")
            }
        }
        .onChange(of: focused) { if focused { isOpen?.wrappedValue = true } }
    }

    private var line: some View {
        HStack(spacing: DS.Spacing.sm) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(DS.Palette.textSecondary)
                .accessibilityHidden(true)
            TextField("Найти привычку", text: $query)
                .focused($focused)
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
                .submitLabel(.search)
                .accessibilityIdentifier("habits.search")
            if !query.isEmpty {
                Button { query = "" } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(DS.Palette.textSecondary)
                        .frame(minWidth: 32, minHeight: 32)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Очистить поиск")
                .accessibilityIdentifier("habits.search.clear")
            }
        }
        .dsField()
    }
}

/// What a list says when no habit has the name.
struct HabitSearchEmpty: View {
    var body: some View {
        Text("Ничего не нашлось")
            .font(DS.Typography.body)
            .foregroundStyle(DS.Palette.textSecondary)
            .frame(maxWidth: .infinity, minHeight: 64)
            .accessibilityIdentifier("habits.search.empty")
    }
}
