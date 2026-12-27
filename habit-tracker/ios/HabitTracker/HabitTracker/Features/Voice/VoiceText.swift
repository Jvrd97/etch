// [review:need-review] PHASE-03/329
// summary: how dictated words become text — joining a phrase to what is already written, the words heard across several recognition chunks (a chunk that starts over never erases the one before it), and the live text with the forming part dimmed
import SwiftUI

enum VoiceText {
    /// `phrase` written after `text`, with one space between them unless `text` already ends with a gap.
    static func join(_ text: String, _ phrase: String) -> String {
        let phrase = phrase.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !phrase.isEmpty else { return text }
        guard let last = text.last else { return phrase }
        return last.isWhitespace ? text + phrase : "\(text) \(phrase)"
    }

    /// What is written, then the forming phrase exactly where it will land, in the quiet colour.
    static func live(_ text: String, forming phrase: String) -> AttributedString {
        var written = AttributedString(text)
        written.foregroundColor = DS.Palette.textPrimary
        var forming = AttributedString(String(join(text, phrase).dropFirst(text.count)))
        forming.foregroundColor = DS.Palette.textSecondary
        return written + forming
    }
}

/// Everything heard since the microphone went on. The recognizer reports the whole phrase of its current
/// chunk; a chunk ends at the time limit, and an on-device recognizer may also start a new phrase after a
/// pause without saying so. Both would drop the words before, so they are kept here.
struct SpeechTranscript: Equatable {
    /// Below this a shrinking phrase is the recognizer changing its mind about the first word.
    private static let shortestLostPhrase = 2

    private var said = ""
    private(set) var forming = ""
    private var utteranceEnded = false

    var text: String { VoiceText.join(said, forming) }

    /// Takes the chunk's phrase so far. `endsUtterance`: the recognizer closed the phrase, the next one may start over.
    mutating func hear(_ phrase: String, endsUtterance: Bool = false) {
        guard !phrase.isEmpty else { return }
        if startsOver(phrase) { closeChunk() }
        forming = phrase
        utteranceEnded = endsUtterance
    }

    /// The chunk is over: its words are settled, the next chunk adds to them.
    mutating func closeChunk() {
        said = text
        forming = ""
        utteranceEnded = false
    }

    private func startsOver(_ phrase: String) -> Bool {
        let old = Self.words(forming)
        let new = Self.words(phrase)
        guard let first = old.first else { return false }
        if utteranceEnded { return new.count < old.count || new.first != first }
        return old.count >= Self.shortestLostPhrase && new.count * 2 <= old.count && new.first != first
    }

    private static func words(_ phrase: String) -> [String] {
        phrase.lowercased().components(separatedBy: CharacterSet.alphanumerics.inverted).filter { !$0.isEmpty }
    }
}
