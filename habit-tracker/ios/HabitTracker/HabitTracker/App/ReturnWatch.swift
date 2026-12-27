// [review:need-review] PHASE-03/327
// summary: tells a return from the background from the start of the app and from a pass through the Control Center, so a screen reads again only after it was really away
import SwiftUI

struct ReturnWatch {
    private var wasAway = false

    /// True once, at the first `.active` after a `.background`. The start of the app also ends in `.active`,
    /// but the screens have already asked the server on their own by then.
    mutating func isReturn(_ phase: ScenePhase) -> Bool {
        switch phase {
        case .background:
            wasAway = true
            return false
        case .active:
            defer { wasAway = false }
            return wasAway
        default:
            return false
        }
    }
}

private struct ReturnFromBackground: ViewModifier {
    let action: () -> Void
    @State private var watch = ReturnWatch()
    @Environment(\.scenePhase) private var scenePhase

    func body(content: Content) -> some View {
        content.onChange(of: scenePhase) { _, phase in
            if watch.isReturn(phase) { action() }
        }
    }
}

extension View {
    func onReturnFromBackground(perform action: @escaping () -> Void) -> some View {
        modifier(ReturnFromBackground(action: action))
    }
}
