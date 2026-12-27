// [review:need-review] PHASE-03/329
// summary: the person's own words for the recognizer — names of categories and their fields from the snapshot Today already keeps in the read cache; nothing new is written to disk
import Foundation

enum SpeechVocabulary {
    /// Apple's advice for `contextualStrings`: no more than a hundred phrases.
    static let limit = 100

    /// The part of Today's snapshot the vocabulary needs.
    private struct Snapshot: Decodable {
        let categories: [CategoryDTO]
    }

    /// Category names first, they are said most; then the fields. No repeats, blanks or more than the limit.
    static func phrases(of categories: [CategoryDTO]) -> [String] {
        var seen: Set<String> = []
        let names = categories.map(\.name) + categories.flatMap { $0.fields.map(\.name) }
        let phrases = names
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty && seen.insert($0.lowercased()).inserted }
        return Array(phrases.prefix(limit))
    }

    @MainActor
    static func cached(in store: CacheStore = ReadCacheLive.shared) -> [String] {
        phrases(of: store.load(Snapshot.self, forKey: TodayViewModel.cacheKey)?.value.categories ?? [])
    }
}
