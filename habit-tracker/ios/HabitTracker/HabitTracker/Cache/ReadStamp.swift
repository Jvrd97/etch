// [review:need-review] PHASE-03/327, PHASE-03/328
// summary: the moment a screen that keeps its answer in memory only asked the server; coming back to it within the read cache's minimum age, with no write sent since, asks nothing
import Foundation

/// Take it when the request leaves: a write sent while the answer was on its way makes it old at once.
struct ReadStamp {
    private let at: Date
    private let writes: Int

    init(at: Date = Date()) {
        self.at = at
        writes = ServerWrites.count
    }

    func isRecent(now: Date = Date()) -> Bool {
        let age = now.timeIntervalSince(at)
        return age >= 0 && age < ReadThroughCache.minAge && writes == ServerWrites.count
    }
}
