import Foundation

// MARK: - Steps added after the task started (an indented row with a tag: a new request, not the original plan)
//
// bin/board-card already appends what the card says to live/history/<session>.jsonl on every save, so the board
// can tell the plan the task started with from steps that came later. Nothing new is written anywhere.
//
// The baseline is the first snapshot of the current task. A save in which most steps are new (less than half of
// them were in the snapshot before) starts a new task: the session moved on to other work and rewrote the card.
// A renamed step counts as added: only the names are recorded.

enum CardGrowth {
    struct Snapshot: Equatable { let at: Date?; let steps: [String] }

    /// When each added step first showed up; nil when the snapshot has no time.
    typealias Added = [String: Date?]

    static func historyPath(session: String) -> String { Paths.live + "/history/" + session + ".jsonl" }

    private static let iso: ISO8601DateFormatter = { let f = ISO8601DateFormatter(); f.formatOptions = [.withInternetDateTime]; return f }()
    private static let isoFrac: ISO8601DateFormatter = { let f = ISO8601DateFormatter(); f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]; return f }()
    static func date(_ s: String?) -> Date? { s.flatMap { iso.date(from: $0) ?? isoFrac.date(from: $0) } }

    static func parse(_ data: Data) -> [Snapshot] {
        data.split(separator: 0x0A, omittingEmptySubsequences: true).compactMap { line in
            guard let o = try? JSONSerialization.jsonObject(with: Data(line)) as? [String: Any],
                  let steps = o["steps"] as? [Any] else { return nil }
            return Snapshot(at: date(o["at"] as? String), steps: steps.compactMap { $0 as? String })
        }
    }

    /// Share of `a`'s steps that are also in `b`.
    static func overlap(_ a: [String], _ b: [String]) -> Double {
        guard !a.isEmpty else { return 1 }
        let set = Set(b)
        return Double(a.filter { set.contains($0) }.count) / Double(a.count)
    }

    /// Steps of `current` that were not in the plan when the current task started.
    static func added(current: [String], history: [Snapshot]) -> Added {
        guard !history.isEmpty, !current.isEmpty else { return [:] }
        var base: [String] = []
        var prev: [String]? = nil
        var firstSeen: [String: Date?] = [:]
        for snap in history where !snap.steps.isEmpty {
            if prev == nil || overlap(snap.steps, prev!) < 0.5 { base = snap.steps; firstSeen = [:] }
            let b = Set(base)
            for name in snap.steps where !b.contains(name) && firstSeen[name] == nil { firstSeen[name] = .some(snap.at) }
            prev = snap.steps
        }
        // The card on disk is newer than its last snapshot (history is best-effort): a rewrite there is a new task too.
        if let last = prev, overlap(current, last) < 0.5 { return [:] }
        let b = Set(base)
        var out: Added = [:]
        for name in current where !b.contains(name) { out[name] = firstSeen[name] ?? .some(nil) }
        return out
    }

    // Read once per change of the history file, not on every redraw.
    private static var cache: [String: (stamp: String, snaps: [Snapshot])] = [:]

    static func added(session: String, current: [String]) -> Added {
        let path = historyPath(session: session)
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: path) else { return [:] }
        let stamp = "\((attrs[.size] as? NSNumber)?.intValue ?? 0)-\((attrs[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0)"
        let snaps: [Snapshot]
        if let c = cache[path], c.stamp == stamp { snaps = c.snaps }
        else {
            snaps = FileManager.default.contents(atPath: path).map(parse) ?? []
            cache[path] = (stamp, snaps)
        }
        return added(current: current, history: snaps)
    }
}
