// [review:need-review] PHASE-03/329
// summary: draws the blocks of `ChatMarkdown` — headings, list items with a lime mark, paragraphs, code in a box that scrolls sideways; blocks keep their place while the answer grows, so only the last one redraws
import SwiftUI

struct ChatMarkdownView: View {
    let source: String
    var isComplete = true

    var body: some View {
        VStack(alignment: .leading, spacing: DS.Spacing.sm) {
            ForEach(Array(ChatMarkdown.blocks(of: source, isComplete: isComplete).enumerated()), id: \.offset) { _, block in
                ChatMarkdownBlockView(block: block)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct ChatMarkdownBlockView: View {
    let block: ChatMarkdown.Block

    var body: some View {
        switch block {
        case .heading(let level, let text):
            Text(ChatMarkdown.inline(text))
                .font(level == 1 ? DS.Typography.section : DS.Typography.card)
                .foregroundStyle(DS.Palette.textPrimary)
                .padding(.top, DS.Spacing.xs)
                .accessibilityAddTraits(.isHeader)
        case .paragraph(let text):
            words(text)
        case .bullet(let depth, let text):
            item(mark: "•", depth: depth, text: text)
        case .numbered(let depth, let number, let text):
            item(mark: number + ".", depth: depth, text: text)
        case .code(let text):
            ScrollView(.horizontal, showsIndicators: false) {
                Text(text)
                    .font(.system(.footnote, design: .monospaced))
                    .foregroundStyle(DS.Palette.textPrimary)
                    .padding(DS.Spacing.md)
            }
            .background(DS.Palette.background)
            .clipShape(RoundedRectangle(cornerRadius: DS.Radius.chip, style: .continuous))
        }
    }

    private func words(_ text: String) -> some View {
        Text(ChatMarkdown.inline(text))
            .font(DS.Typography.body)
            .foregroundStyle(DS.Palette.textPrimary)
            .lineSpacing(DS.Spacing.xs / 2)
            .tint(DS.Palette.lime)
    }

    private func item(mark: String, depth: Int, text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: DS.Spacing.sm) {
            Text(mark)
                .font(DS.Typography.body)
                .monospacedDigit()
                .foregroundStyle(DS.Palette.lime)
            words(text)
        }
        .padding(.leading, CGFloat(depth) * DS.Spacing.lg)
        .accessibilityElement(children: .combine)
    }
}
