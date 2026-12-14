import Foundation

// MARK: - UsageResets
// Remembers the last official figure of each limit, and says when that limit starts again:
// its reset time has passed, or the figure fell back to nothing before that time.

struct UsageResets: Codable, Equatable {
    struct Seen: Codable, Equatable {
        var used: Double      // 0...1
        var resetsAt: Date
        var account: String
        /// When the figure was first read as fallen, until a second reading agrees.
        var fellAt: Date?
    }

    /// Below this, nobody was waiting for the reset.
    static let worthSaying = 0.10
    static let nearlyNothing = 0.05
    /// A reset missed while Nook was closed for longer is old news.
    static let oldNews: TimeInterval = 12 * 3600

    private(set) var seen: [String: Seen] = [:]

    /// True once per reset. `used` is nil when nothing reliable is known at the moment.
    mutating func update(_ limit: String, used: Double?, resetsAt: Date?, account: String, now: Date) -> Bool {
        guard let old = seen[limit] else {
            if let used, let resetsAt, resetsAt > now { seen[limit] = Seen(used: used, resetsAt: resetsAt, account: account) }
            return false
        }
        func remember() {
            seen[limit] = nil
            if let used, let resetsAt, resetsAt > now { seen[limit] = Seen(used: used, resetsAt: resetsAt, account: account) }
        }

        if old.resetsAt <= now {
            remember()
            // The date moved but the figure did not fall: not a reset.
            if let used, used >= old.used { return false }
            return old.used >= Self.worthSaying && now.timeIntervalSince(old.resetsAt) < Self.oldNews
        }

        guard let used else { return false }
        // Another account has its own figures.
        guard account == old.account, old.used >= Self.worthSaying, used <= Self.nearlyNothing else {
            seen[limit] = Seen(used: used, resetsAt: resetsAt ?? old.resetsAt, account: account)
            return false
        }
        // Earlier than planned: one odd reading is not enough.
        guard let fellAt = old.fellAt else {
            seen[limit]?.fellAt = now
            return false
        }
        guard now.timeIntervalSince(fellAt) >= 60 else { return false }
        seen[limit] = Seen(used: used, resetsAt: resetsAt ?? old.resetsAt, account: account)
        return true
    }
}
