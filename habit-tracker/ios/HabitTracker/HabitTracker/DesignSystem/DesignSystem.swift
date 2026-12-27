// [review:need-review] PHASE-03/336
// summary: PHASE-03/336 — the motion of a card that takes a new place in a list
// [review:need-review] PHASE-01/32-ios-lime-tech-design-pass
// [review:need-review] PHASE-03/327
// summary: PHASE-03/327 — the owner's lime of the summary mock-up everywhere, calmer surfaces with a lit upper edge instead of a hard outline, a type ramp that follows the system text size, and four shared pieces: section header, icon tile, progress ring, tinted chip
// summary: Lime Tech design tokens (palette, radii, spacing, typography) + shared building blocks used across all screens
import SwiftUI

/// Central namespace for the "Lime Tech" design system.
///
/// Everything visual (colors, corner radii, spacing scale, type ramp) is a token
/// here so screens never hard-code a hex string or a magic number. The look is a
/// dark, high-contrast "instrument" aesthetic with a single lime accent.
enum DS {
    /// Color tokens from `docs/PHASE-01/design/design-system.md`.
    enum Palette {
        static let background = Color(hex6: 0x0A0A0B)
        static let surface = Color(hex6: 0x101113)
        static let card = Color(hex6: 0x17181A)
        static let cardStroke = Color(hex6: 0x2A2B2E)
        /// Unfilled part of a bar or a ring, a day without a record.
        static let track = Color(hex6: 0x2C2D31)
        static let lime = Color(hex6: 0xC6FF4A)
        static let sky = Color(hex6: 0x7FD6FF)
        static let amber = Color(hex6: 0xFFB454)
        static let green = Color(hex6: 0x69E76A)
        static let textPrimary = Color(hex6: 0xFFFFFF)
        static let textSecondary = Color(hex6: 0xA3A3A3)
        static let textDisabled = Color(hex6: 0x666666)
        static let success = Color(hex6: 0x4ADE80)
        static let warning = Color(hex6: 0xFACC15)
        static let danger = Color(hex6: 0xEF4444)
        static let info = Color(hex6: 0x60A5FA)
    }

    /// Corner radii. The reference uses generous rounding (20–28 px) on cards and sheets.
    enum Radius {
        static let chip: CGFloat = 12
        static let control: CGFloat = 16
        static let card: CGFloat = 24
        static let sheet: CGFloat = 28
    }

    /// 4-pt spacing scale.
    enum Spacing {
        static let xs: CGFloat = 4
        static let sm: CGFloat = 8
        static let md: CGFloat = 12
        static let lg: CGFloat = 16
        static let xl: CGFloat = 24
        static let xxl: CGFloat = 32
    }

    /// SF Pro type ramp. System text styles, so every screen follows the text size set in iOS.
    enum Typography {
        static let h1 = Font.largeTitle.weight(.bold)
        static let section = Font.title2.weight(.semibold)
        static let card = Font.body.weight(.semibold)
        static let body = Font.callout
        static let caption = Font.footnote.weight(.medium)
        /// Number of a card: rounded digits read apart from the words around them.
        static let number = Font.system(.title3, design: .rounded).weight(.semibold)
        /// Oversized number used on quick-entry / detail hero values.
        static let hero = Font.system(size: 56, weight: .bold, design: .rounded)
    }

    /// Standard timings for the "alive but calm" motion language.
    enum Motion {
        static let cardLift = Animation.spring(response: 0.3, dampingFraction: 0.7)
        static let sheet = Animation.spring(response: 0.45, dampingFraction: 0.8)
        /// A card taking a new place in a list: slow enough for the eye to follow it past the others.
        static let reorder = Animation.spring(response: 0.6, dampingFraction: 0.82)
    }
}

extension Color {
    /// Builds a color from a 24-bit `0xRRGGBB` literal (opaque).
    ///
    /// Distinct from the string `init?(hex:)` used by category swatches — this one is
    /// for compile-time design tokens where the value is known and always valid.
    init(hex6 value: UInt32) {
        self.init(
            .sRGB,
            red: Double((value >> 16) & 0xFF) / 255,
            green: Double((value >> 8) & 0xFF) / 255,
            blue: Double(value & 0xFF) / 255,
            opacity: 1
        )
    }
}

// MARK: - Screen background

private struct ScreenBackground: ViewModifier {
    func body(content: Content) -> some View {
        content
            .scrollContentBackground(.hidden)
            .background(DS.Palette.background.ignoresSafeArea())
    }
}

extension View {
    /// Paints the near-black app background behind a screen and hides the default
    /// system list/form chrome so cards read against true black.
    func dsScreenBackground() -> some View {
        modifier(ScreenBackground())
    }
}

// MARK: - Card

/// Matte elevated surface used for every content block in the app.
/// It carries no gesture of its own: a zero-distance drag on a card swallowed the
/// vertical pan of the enclosing ScrollView, so a swipe starting on a card did not scroll.
struct Card<Content: View>: View {
    private let content: Content

    init(@ViewBuilder content: () -> Content) {
        self.content = content()
    }

    var body: some View {
        content
            .padding(DS.Spacing.lg)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(DS.Palette.card)
            .clipShape(RoundedRectangle(cornerRadius: DS.Radius.card, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: DS.Radius.card, style: .continuous)
                    .strokeBorder(CardEdge.gradient, lineWidth: 1)
            )
    }
}

/// The edge of a card: lit from above and gone at the bottom, so stacked cards read as surfaces and not as boxes.
enum CardEdge {
    static let gradient = LinearGradient(
        colors: [Color.white.opacity(0.10), Color.white.opacity(0.03)], startPoint: .top, endPoint: .bottom
    )
}

// MARK: - Section header

/// Title of a group of cards, with an optional quiet note on the right.
struct DSSectionHeader: View {
    let title: String
    var note: String?

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title)
                .font(.title3.weight(.semibold))
                .foregroundStyle(DS.Palette.textPrimary)
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: DS.Spacing.sm)
            if let note {
                Text(note)
                    .font(DS.Typography.caption)
                    .foregroundStyle(DS.Palette.textSecondary)
                    .monospacedDigit()
            }
        }
        .padding(.top, DS.Spacing.sm)
    }
}

// MARK: - Icon tile

/// The emoji of a category on a tile of its own colour; without an emoji, the first letter of its name.
struct DSIconTile: View {
    var icon: String?
    var name = ""
    var colorHex: String?
    /// An SF Symbol instead of the category's own sign.
    var systemImage: String?

    @ScaledMetric(relativeTo: .body) private var side: CGFloat = 40
    private static let maxSide: CGFloat = 56
    private static let tint = 0.18

    private var tileColor: Color { colorHex.flatMap { Color(hex: $0) } ?? DS.Palette.lime }

    var body: some View {
        let size = min(side, Self.maxSide)
        sign
            .font(.system(size: size * 0.48, weight: .semibold))
            .foregroundStyle(tileColor)
            .frame(width: size, height: size)
            .background(tileColor.opacity(Self.tint), in: RoundedRectangle(cornerRadius: DS.Radius.chip, style: .continuous))
            .accessibilityHidden(true)
    }

    private var sign: Text {
        if let systemImage { return Text(Image(systemName: systemImage)) }
        return Text(icon.flatMap { $0.isEmpty ? nil : $0 } ?? String(name.prefix(1)).uppercased())
    }
}

// MARK: - Progress ring

/// A ring from twelve o'clock with a word in the middle. The owner of the ring speaks for it.
struct DSProgressRing: View {
    let fraction: Double
    let label: String
    var side: CGFloat = 64
    var lineWidth: CGFloat = 7
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            Circle().stroke(DS.Palette.track, lineWidth: lineWidth)
            Circle()
                .trim(from: 0, to: min(max(fraction, 0), 1))
                .stroke(DS.Palette.lime, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .animation(reduceMotion ? nil : DS.Motion.sheet, value: fraction)
            Text(label)
                .font(DS.Typography.number)
                .monospacedDigit()
                .foregroundStyle(DS.Palette.textPrimary)
                .lineLimit(1)
                .minimumScaleFactor(0.5)
                .padding(lineWidth + 2)
        }
        .padding(lineWidth / 2)
        .frame(width: side, height: side)
        .accessibilityHidden(true)
    }
}

// MARK: - Chip

/// A small tinted capsule: a state, a gate, a unit.
struct DSChip: View {
    let title: String
    var systemImage: String?
    var color: Color = DS.Palette.lime

    var body: some View {
        HStack(spacing: DS.Spacing.xs) {
            if let systemImage { Image(systemName: systemImage) }
            Text(title)
        }
        .font(DS.Typography.caption)
        .foregroundStyle(color)
        .padding(.vertical, 5)
        .padding(.horizontal, 10)
        .background(color.opacity(0.14), in: Capsule())
    }
}

// MARK: - Lime button

/// Primary call-to-action: filled lime pill with black text and a press-scale.
struct LimeButtonStyle: ButtonStyle {
    var prominent: Bool = true

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(DS.Typography.card)
            .foregroundStyle(prominent ? Color.black : DS.Palette.lime)
            // Inside the frame: a button as wide as its words keeps them off its edges.
            .padding(.horizontal, DS.Spacing.lg)
            .frame(maxWidth: .infinity)
            .padding(.vertical, DS.Spacing.md)
            .background(
                RoundedRectangle(cornerRadius: DS.Radius.control, style: .continuous)
                    .fill(prominent ? DS.Palette.lime : DS.Palette.card)
            )
            .overlay(
                RoundedRectangle(cornerRadius: DS.Radius.control, style: .continuous)
                    .stroke(prominent ? .clear : DS.Palette.lime.opacity(0.5), lineWidth: 1)
            )
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .animation(DS.Motion.cardLift, value: configuration.isPressed)
    }
}

// MARK: - Neon loader

/// Thin rotating lime ring used instead of the system spinner.
struct NeonLoader: View {
    var label: String?
    @State private var spin = false

    var body: some View {
        VStack(spacing: DS.Spacing.lg) {
            Circle()
                .trim(from: 0, to: 0.28)
                .stroke(
                    DS.Palette.lime,
                    style: StrokeStyle(lineWidth: 4, lineCap: .round)
                )
                .frame(width: 44, height: 44)
                .rotationEffect(.degrees(spin ? 360 : 0))
                .shadow(color: DS.Palette.lime.opacity(0.6), radius: 6)
                .animation(.linear(duration: 0.9).repeatForever(autoreverses: false), value: spin)
            if let label {
                Text(label)
                    .font(DS.Typography.caption)
                    .foregroundStyle(DS.Palette.textSecondary)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onAppear { spin = true }
    }
}

// MARK: - Shared state screens

/// Error state with a lime Retry button, matching the reference "Connection Error" screen.
struct DSErrorState: View {
    let message: String
    let retry: () -> Void

    var body: some View {
        VStack(spacing: DS.Spacing.lg) {
            Image(systemName: "wifi.exclamationmark")
                .font(.system(size: 44, weight: .regular))
                .foregroundStyle(DS.Palette.textSecondary)
            Text(message)
                .font(DS.Typography.body)
                .foregroundStyle(DS.Palette.textSecondary)
                .multilineTextAlignment(.center)
            Button("Повторить", action: retry)
                .buttonStyle(LimeButtonStyle())
                .fixedSize()
        }
        .padding(DS.Spacing.xl)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// Empty state: icon, message, and a single lime action, matching the reference.
struct DSEmptyState: View {
    let title: String
    let systemImage: String
    let message: String
    var action: (label: String, run: () -> Void)?

    var body: some View {
        VStack(spacing: DS.Spacing.md) {
            Image(systemName: systemImage)
                .font(.system(size: 40, weight: .regular))
                .foregroundStyle(DS.Palette.lime)
            Text(title)
                .font(DS.Typography.section)
                .foregroundStyle(DS.Palette.textPrimary)
                .multilineTextAlignment(.center)
            Text(message)
                .font(DS.Typography.body)
                .foregroundStyle(DS.Palette.textSecondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            if let action {
                Button(action.label, action: action.run)
                    .buttonStyle(LimeButtonStyle())
                    .fixedSize()
                    .padding(.top, DS.Spacing.sm)
            }
        }
        .padding(DS.Spacing.xl)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

// MARK: - Adaptive row

/// A row that becomes a column when the text is large: beside each other nothing would be readable.
struct DSAdaptiveRow<Content: View>: View {
    var spacing: CGFloat = DS.Spacing.sm
    @ViewBuilder let content: Content
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: spacing))
            : AnyLayout(HStackLayout(spacing: spacing))
        layout { content }
    }
}

// MARK: - Text field

extension View {
    /// The box of a text field on a card: darker than the card, corners of a control, a 44 pt target.
    func dsField() -> some View {
        self
            .font(DS.Typography.body)
            .foregroundStyle(DS.Palette.textPrimary)
            .padding(.horizontal, DS.Spacing.md)
            .padding(.vertical, DS.Spacing.sm)
            .frame(minHeight: 44)
            .background(DS.Palette.surface, in: RoundedRectangle(cornerRadius: DS.Radius.control, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: DS.Radius.control, style: .continuous)
                    .strokeBorder(DS.Palette.cardStroke, lineWidth: 1)
            )
    }
}
