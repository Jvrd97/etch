// [review:need-review] PHASE-03/329
// summary: Markdown of an answer as blocks the screen can draw — headings, bulleted and numbered lists, code and paragraphs — read line by line by a pure function; while the answer is still arriving the unfinished tail is completed or held back, so raw marks never flash and drawn blocks never vanish
import Foundation

enum ChatMarkdown {
    enum Block: Equatable {
        case heading(level: Int, text: String)
        case paragraph(String)
        case bullet(depth: Int, text: String)
        case numbered(depth: Int, number: String, text: String)
        case code(String)
    }

    private static let deepestList = 3
    private static let indentPerLevel = 2
    // Built once: the whole answer is read again with every piece that arrives.
    private static let headingLine = #/(#{1,6})\s+(.+?)(?:\s+#+)?/#
    private static let listLine = #/(\s*)(?:[-*+•]|(\d{1,3})[.)])\s+(\S.*)/#
    private static let bareMark = #/\s*(?:#{1,6}|[-+•]{1,2}|\*{1,3}|_{1,3}|\d{1,3}[.)]?|`{1,2}|~{1,2})\s*/#
    private static let unfinishedLink = #/\[([^\[\]]*)\]\([^)\s]*$/#

    /// `isComplete` is false while the answer is still arriving.
    static func blocks(of source: String, isComplete: Bool = true) -> [Block] {
        var lines = source.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
        var fence: Fence?
        var blocks: [Block] = []
        /// Whether the next plain line belongs to the block above it.
        var continues = false

        if !isComplete, let last = lines.last, !isInsideFence(lines.dropLast()), isUnfinishedMark(last) {
            lines.removeLast()
        }
        for line in lines {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if let open = fence {
                if open.isClosed(by: trimmed) {
                    fence = nil
                } else if case .code(let text)? = blocks.last {
                    let row = open.unindented(line)
                    blocks[blocks.count - 1] = .code(open.isEmpty ? row : text + "\n" + row)
                    fence?.isEmpty = false
                }
                continues = false
            } else if let opened = Fence(line: line) {
                fence = opened
                blocks.append(.code(""))
                continues = false
            } else if trimmed.isEmpty || isRule(trimmed) {
                continues = false
            } else if let heading = heading(trimmed) {
                blocks.append(heading)
                continues = false
            } else if let item = listItem(line) {
                blocks.append(item)
                continues = true
            } else if continues, let joined = blocks.last.flatMap({ joining(trimmed, to: $0, isIndented: line.first == " ") }) {
                blocks[blocks.count - 1] = joined
            } else {
                blocks.append(.paragraph(trimmed))
                continues = true
            }
        }
        if !isComplete, let last = blocks.last { blocks[blocks.count - 1] = completingInline(last) }
        return blocks
    }

    /// Bold, italics, code and links inside one block; a text the parser refuses is shown as it is.
    static func inline(_ text: String) -> AttributedString {
        let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        return (try? AttributedString(markdown: text, options: options)) ?? AttributedString(text)
    }

    // MARK: - Lines

    private struct Fence {
        let mark: Character
        let length: Int
        let indent: Int
        var isEmpty = true

        init?(line: String) {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            guard let mark = trimmed.first, mark == "`" || mark == "~" else { return nil }
            let length = trimmed.prefix { $0 == mark }.count
            // "```code```" on one line is inline code, not a fence.
            guard length >= 3, !trimmed.dropFirst(length).contains("`") else { return nil }
            self.mark = mark
            self.length = length
            indent = line.prefix { $0 == " " }.count
        }

        func isClosed(by trimmed: String) -> Bool {
            trimmed.count >= length && trimmed.allSatisfy { $0 == mark }
        }

        func unindented(_ line: String) -> String {
            String(line.dropFirst(min(indent, line.prefix { $0 == " " }.count)))
        }
    }

    private static func isInsideFence(_ lines: ArraySlice<String>) -> Bool {
        var fence: Fence?
        for line in lines {
            if let open = fence {
                if open.isClosed(by: line.trimmingCharacters(in: .whitespaces)) { fence = nil }
            } else {
                fence = Fence(line: line)
            }
        }
        return fence != nil
    }

    private static func isRule(_ trimmed: String) -> Bool {
        let marks = trimmed.filter { $0 != " " }
        guard marks.count >= 3, let mark = marks.first, "-*_".contains(mark) else { return false }
        return marks.allSatisfy { $0 == mark }
    }

    private static func heading(_ trimmed: String) -> Block? {
        guard trimmed.first == "#", let match = trimmed.wholeMatch(of: headingLine) else { return nil }
        return .heading(level: match.1.count, text: String(match.2))
    }

    private static func listItem(_ line: String) -> Block? {
        guard let first = line.first(where: { !$0.isWhitespace }), first.isNumber || "-*+•".contains(first) else { return nil }
        let expanded = line.replacingOccurrences(of: "\t", with: "  ")
        guard let match = expanded.wholeMatch(of: listLine) else { return nil }
        let depth = min(match.1.count / indentPerLevel, deepestList)
        let text = String(match.3).trimmingCharacters(in: .whitespaces)
        if let number = match.2 { return .numbered(depth: depth, number: String(number), text: text) }
        return .bullet(depth: depth, text: text)
    }

    /// A line right under a paragraph is its next line; under a list item only an indented one is.
    private static func joining(_ line: String, to block: Block, isIndented: Bool) -> Block? {
        switch block {
        case .paragraph(let text):
            return .paragraph(text + "\n" + line)
        case .bullet(let depth, let text) where isIndented:
            return .bullet(depth: depth, text: text + "\n" + line)
        case .numbered(let depth, let number, let text) where isIndented:
            return .numbered(depth: depth, number: number, text: text + "\n" + line)
        case .bullet, .numbered, .heading, .code:
            return nil
        }
    }

    // MARK: - The tail of an answer still arriving

    /// A last line that is only the beginning of a mark: it says nothing until its text arrives.
    private static func isUnfinishedMark(_ line: String) -> Bool {
        line.wholeMatch(of: bareMark) != nil
    }

    private static func completingInline(_ block: Block) -> Block {
        switch block {
        case .heading(let level, let text): return .heading(level: level, text: completingInline(text))
        case .paragraph(let text): return .paragraph(completingInline(text))
        case .bullet(let depth, let text): return .bullet(depth: depth, text: completingInline(text))
        case .numbered(let depth, let number, let text):
            return .numbered(depth: depth, number: number, text: completingInline(text))
        case .code: return block
        }
    }

    /// Closes the bold, italics or code the answer has opened and not closed yet, drops a mark that has no
    /// text after it, and shows a half-written link as its title.
    static func completingInline(_ source: String) -> String {
        let text = source.replacing(unfinishedLink) { String($0.1) }
        var open: [String] = []
        var index = text.startIndex
        var afterLastMark = text.startIndex
        while index < text.endIndex {
            let rest = text[index...]
            let mark: String?
            if rest.hasPrefix("`") {
                mark = "`"
            } else if open.last == "`" {
                mark = nil
            } else if rest.hasPrefix("**") {
                mark = "**"
            } else if rest.hasPrefix("*") {
                // "2 * 3" is a multiplication: an opening star stands right before its word.
                let next = rest.dropFirst().first
                mark = open.contains("*") || next.map { !$0.isWhitespace } ?? true ? "*" : nil
            } else {
                mark = nil
            }
            guard let mark else {
                index = text.index(after: index)
                continue
            }
            index = text.index(index, offsetBy: mark.count)
            if open.last == mark {
                open.removeLast()
            } else {
                open.append(mark)
                afterLastMark = index
            }
        }
        guard let last = open.last else { return text }
        if afterLastMark == text.endIndex {
            return completingInline(String(text.dropLast(last.count)))
        }
        // A closing mark after a space closes nothing.
        var closed = text
        while closed.last?.isWhitespace == true { closed.removeLast() }
        return closed + open.reversed().joined()
    }
}
