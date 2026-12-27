// [review:need-review] PHASE-03/329
// summary: how dictated words become text — joining a phrase to what is already written, the words heard across several recognition chunks (a phrase replaces the one before it only when it surely says the same: in doubt both stay, and a number counts as the words it was said in), and the live text with the forming part dimmed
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

    /// Whether `phrase` is a new one, to be written after the words before, not a better version of them.
    /// Words said and lost are worse than words written twice, so in doubt it is a new one.
    private func startsOver(_ phrase: String) -> Bool {
        let old = Self.words(forming)
        let new = Self.words(phrase)
        let oldNumbers = SpokenNumbers.digits(in: old)
        let newNumbers = SpokenNumbers.digits(in: new)
        if Self.begins(new, with: old) || Self.begins(newNumbers, with: oldNumbers) { return false }
        // A number is one word in digits, however many were said. When the phrases begin apart, the words said
        // are counted: "сто двадцать пять" is three of them, and "Отжался" is not a better version of it.
        let beginsAlike = oldNumbers.first == newNumbers.first
            || SpokenNumbers.grows(oldNumbers.first, into: newNumbers.first)
        let (was, now) = beginsAlike ? (oldNumbers.count, newNumbers.count) : (old.count, new.count)
        // Not closed, yet half of the words are gone: the recognizer began again without saying so.
        let lostHalf = was >= Self.shortestLostPhrase && now * 2 <= was
        return utteranceEnded || lostHalf
    }

    /// Whether `new` begins with every word of `old`, however they are split: "пол часа" is "полчаса".
    private static func begins(_ new: [String], with old: [String]) -> Bool {
        let said = old.joined()
        var heard = ""
        for word in new where heard.count < said.count { heard += word }
        return heard == said
    }

    private static func words(_ phrase: String) -> [String] {
        phrase.lowercased().components(separatedBy: CharacterSet.alphanumerics.inverted).filter { !$0.isEmpty }
    }
}
