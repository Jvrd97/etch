// [review:need-review] PHASE-03/329
// summary: Markdown of an answer as blocks the screen can draw — headings, bulleted and numbered lists, code and paragraphs — read line by line by a pure function; while the answer is still arriving the unfinished tail is completed or held back, so raw marks never flash and drawn blocks never vanish; only http and https links can be opened, a product of numbers keeps its stars, and the same text without marks is what VoiceOver says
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
    private static let product = #/(\d)\*(?=\d)/#
    private static let linkSchemes: Set<String> = ["http", "https"]
    private static let unfinishedLink = #/\[([^\[\]]*)\]\([^)\s]*$/#

    /// `isComplete` is false while the answer is still arriving.
    static func blocks(of source: String, isComplete: Bool = true) -> [Block] {
        var lines = source.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
        var fence: Fence?
        var blocks: [Block] = []
        /// Whether the next plain line belongs to the block above it.
        var continues = false

        if !isComplete, let last = lines.last {
            let isHeldBack = openFence(in: lines.dropLast()).map { $0.mayClose(with: last) } ?? isUnfinishedMark(last)
            if isHeldBack { lines.removeLast() }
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

    /// Bold, italics, code and links inside one block; a text the parser refuses is shown as it is. A link
    /// is written by the model, so it may only lead to a web page: not to a call, a message or another app.
    static func inline(_ text: String) -> AttributedString {
        let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        guard var result = try? AttributedString(markdown: keepingProducts(text), options: options) else {
            return AttributedString(text)
        }
        for run in result.runs {
            guard let link = run.link, !linkSchemes.contains(link.scheme?.lowercased() ?? "") else { continue }
            result[run.range].link = nil
        }
        return result
    }

    /// The words of an answer without its marks.
    static func plainText(of source: String) -> String {
        blocks(of: source).map { block in
            switch block {
            case .heading(_, let text), .paragraph(let text), .bullet(_, let text):
                return String(inline(text).characters)
            case .numbered(_, let number, let text):
                return "\(number). \(String(inline(text).characters))"
            case .code(let text):
                return text
            }
        }
        .joined(separator: "\n")
    }

    /// "3*10*2" is a product, but its stars read as italics and the numbers would run together into "3102".
    private static func keepingProducts(_ text: String) -> String {
        guard text.contains("*") else { return text }
        // Every second part stands between backticks: code is shown as it is.
        return text.components(separatedBy: "`").enumerated().map { index, part in
            index.isMultiple(of: 2) ? part.replacing(product) { "\($0.1)\\*" } : part
        }
        .joined(separator: "`")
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

        /// The line may still grow into the closing fence, or is a line with nothing on it yet.
        func mayClose(with line: String) -> Bool {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            return trimmed.count < length && trimmed.allSatisfy { $0 == mark }
        }

        func unindented(_ line: String) -> String {
            String(line.dropFirst(min(indent, line.prefix { $0 == " " }.count)))
        }
    }

    /// The fence these lines leave open.
    private static func openFence(in lines: ArraySlice<String>) -> Fence? {
        var fence: Fence?
        for line in lines {
            if let open = fence {
                if open.isClosed(by: line.trimmingCharacters(in: .whitespaces)) { fence = nil }
            } else {
                fence = Fence(line: line)
            }
        }
        return fence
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

    /// Closes the bold, italics, strikethrough or code the answer has opened and not closed yet, drops a mark
    /// that has no text after it, and shows a half-written link as its title.
    static func completingInline(_ source: String) -> String {
        var text = source.replacing(unfinishedLink) { String($0.1) }
        while true {
            var marks = InlineMarks()
            marks.read(text)
            guard marks.tail > 0 else { return marks.closing(text) }
            text.removeLast(marks.tail)
        }
    }

    /// The marks of a text that are open at its end, by the same rules as the parser of `inline(_:)`.
    private struct InlineMarks {
        private static let pairs: Set<Character> = ["*", "_", "~"]
        private static let escape: Character = "\\"
        private static let code: Character = "`"

        private var open: [String] = []
        /// How many characters at the end only begin or half-close a mark: they are held back.
        private(set) var tail = 0

        mutating func read(_ text: String) {
            var index = text.startIndex
            var previous: Character?
            while index < text.endIndex {
                let mark = text[index]
                let isInCode = open.last?.first == Self.code
                if mark == Self.escape, !isInCode {
                    let escaped = text.index(after: index)
                    guard escaped < text.endIndex else { return tail = 1 }
                    previous = text[escaped]
                    index = text.index(after: escaped)
                    continue
                }
                guard mark == Self.code || (Self.pairs.contains(mark) && !isInCode) else {
                    previous = mark
                    index = text.index(after: index)
                    continue
                }
                let end = text[index...].firstIndex { $0 != mark } ?? text.endIndex
                let length = text.distance(from: index, to: end)
                let next = end < text.endIndex ? text[end] : nil
                let left = mark == Self.code
                    ? takeCode(length)
                    : take(mark, length, isAfter: previous, isBefore: next)
                // Nothing follows it yet: a mark just opened, or one that is not whole.
                if next == nil, left > 0 { return tail = left }
                previous = mark
                index = end
            }
        }

        /// The same text with every open mark closed. A closing mark after a space closes nothing.
        func closing(_ text: String) -> String {
            guard !open.isEmpty else { return text }
            var closed = text
            while closed.last?.isWhitespace == true { closed.removeLast() }
            return closed + open.reversed().joined()
        }

        /// Returns how many characters of the run have not closed anything.
        private mutating func takeCode(_ length: Int) -> Int {
            let run = String(repeating: Self.code, count: length)
            if open.last == run {
                open.removeLast()
                return 0
            }
            if open.last?.first != Self.code { open.append(run) }
            return length
        }

        private mutating func take(
            _ mark: Character, _ length: Int, isAfter previous: Character?, isBefore next: Character?
        ) -> Int {
            var left = length
            let touchesWordBefore = previous.map { !$0.isWhitespace } ?? false
            // "snake_case" is one word, "3*10" is a product and "2**3" a power, but "**3**5" ends the bold.
            let isInsideWord = mark == "_" && Self.isWord(previous) && Self.isWord(next)
            let isProduct = mark == "*" && previous?.isNumber == true && next?.isNumber == true
                && (length == 1 || !open.contains { $0.first == mark })
            guard !isInsideWord, !isProduct else { return 0 }

            while touchesWordBefore, left > 0, let closed = closable(mark, left) {
                left -= open.remove(at: closed).count
            }
            guard left > 0 else { return 0 }
            // The rest opens something only right before a word; a lone "~" stands for "about".
            let canOpen = next.map { !$0.isWhitespace } ?? true
            guard canOpen, !(mark == "_" && Self.isWord(previous)) else { return next == nil ? left : 0 }
            if left >= 2 { open.append(String(repeating: mark, count: 2)) }
            if left % 2 == 1, mark != "~" { open.append(String(mark)) }
            return left
        }

        /// The open mark a run of `length` closes: "***a** b*" ends the bold first, though the italics opened last.
        private func closable(_ mark: Character, _ length: Int) -> Int? {
            let nearest = open.indices.reversed().prefix { open[$0].first == mark }
            return nearest.first { open[$0].count == min(length, 2) } ?? nearest.first { open[$0].count <= length }
        }

        private static func isWord(_ character: Character?) -> Bool {
            character.map { $0.isLetter || $0.isNumber } ?? false
        }
    }
}
