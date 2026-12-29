import Foundation

// MARK: - When, at this pace, a Claude account's week runs out; and a notification as it nears the limit
//
// Worked out at each look (every minute) from what ClaudeQuota read, never by a view: the page shows the words, it reads no
// clock. The pace is the recent one when two looks of the same week lie 2 to 24 hours apart, else the week's own
// average (what is used, over the time since the week began). A week is 7 days and ends at its reset time.

/// One account's week as one look saw it.
struct ClaudeSample: Equatable {
    let at: Date
    let used: Double
    let resetsAt: Date
}

enum ClaudePace {
    static let week: TimeInterval = 7 * 86400
    /// Two looks at least this far apart, and the older one at most a day old, give the recent pace.
    static let minGap: TimeInterval = 2 * 3600, maxAge: TimeInterval = 24 * 3600
    /// The marks a notification goes out at, once each per account and week.
    static let marks = [80, 95]

    enum Basis: Equatable {
        /// Between two looks this many hours apart.
        case recent(hours: Int)
        /// What is used over the time since the week began.
        case week
    }
    struct Estimate: Equatable {
        /// When it runs out at this pace; nil when not before the reset.
        let runsOut: Date?
        let basis: Basis
        /// Already at the limit.
        let full: Bool
    }

    /// From the newest look and the looks before it (other weeks' looks are left out).
    static func estimate(_ latest: ClaudeSample, history: [ClaudeSample]) -> Estimate {
        if latest.used >= 100 { return .init(runsOut: nil, basis: .week, full: true) }
        let earlier = history.filter {
            abs($0.resetsAt.timeIntervalSince(latest.resetsAt)) < 60 && latest.at.timeIntervalSince($0.at) >= minGap
                && latest.at.timeIntervalSince($0.at) <= maxAge
        }
        var rate = 0.0, basis = Basis.week     // share of the week per second
        if let old = earlier.min(by: { $0.at < $1.at }) {
            let gap = latest.at.timeIntervalSince(old.at)
            rate = max(0, latest.used - old.used) / gap
            basis = .recent(hours: max(2, Int((gap / 3600).rounded())))
        } else {
            let gone = latest.at.timeIntervalSince(latest.resetsAt.addingTimeInterval(-week))
            if gone > 0 { rate = latest.used / gone }
        }
        guard rate > 0 else { return .init(runsOut: nil, basis: basis, full: false) }
        let out = latest.at.addingTimeInterval((100 - latest.used) / rate)
        return .init(runsOut: out < latest.resetsAt ? out : nil, basis: basis, full: false)
    }

    /// The pace words: when the account runs out at the current pace, or that it lasts until the reset, then what the
    /// pace is based on (the recent hours or the week's average). The pace is the one at `at`, when the numbers were
    /// fetched: numbers more than an hour old name the time they are from.
    static func text(_ e: Estimate, at: Date, now: Date) -> String {
        if e.full { return L("本周已经用完") }
        let by: String
        switch e.basis {
        case .recent(let h): by = L("（按最近 \("\(h)") 小时算）")
        case .week: by = L("（按这一周的平均算）")
        }
        let old = now.timeIntervalSince(at) > ClaudeQuota.fresh, then = CodexQuotaText.when(at)
        guard let out = e.runsOut else { return (old ? L("照 \(then) 那时的速度，重置前用不完") : L("照现在的速度，重置前用不完")) + by }
        return (old ? L("照 \(then) 那时的速度，\(day(out, now: now)) 用完") : L("照现在的速度，\(day(out, now: now)) 用完")) + by
    }

    /// Today, tomorrow or a weekday, then the time of day, in this Mac's time. A week ends within 7 days, so a
    /// weekday is enough.
    static func day(_ d: Date, now: Date) -> String {
        let cal = Calendar.current
        let c = cal.dateComponents([.hour, .minute, .weekday], from: d)
        let hm = String(format: "%02d:%02d", c.hour ?? 0, c.minute ?? 0)
        if cal.isDate(d, inSameDayAs: now) { return L("今天 \(hm)") }
        if let t = cal.date(byAdding: .day, value: 1, to: now), cal.isDate(d, inSameDayAs: t) { return L("明天 \(hm)") }
        let i = max(0, min(6, (c.weekday ?? 1) - 1))
        let wd = Lang.shared.isEnglish ? ["Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"][i]
            : !Lang.shared.isChinese ? d.formatted(.dateTime.weekday(.abbreviated).locale(Lang.shared.locale))
            : "周" + ["日", "一", "二", "三", "四", "五", "六"][i]  // not UI text: weekday names for the Chinese interface; the others take the branches above
        return wd + " " + hm
    }

    /// A notification's words: whose week, how much of it is used, when it runs out at this pace and when it resets.
    static func words(_ q: ClaudeQuota, pace: String?) -> (title: String, body: String)? {
        guard let w = q.week else { return nil }
        let title = L("Claude \(ClaudeQuotaText.label(q.account)) 本周已用 \("\(w.percent)")%")
        let reset = L("\(CodexQuotaText.when(w.resetsAt)) 重置")
        return (title, pace.map { L("\($0)；\(reset)") } ?? reset)
    }

    /// The notifications to send now: for each account whose week has not reset, the highest mark it has passed, once
    /// per week (passing 80 and 95 at one look sends one, for 95). `sent` is what went out before; what is kept is
    /// only this week's, so a new week starts afresh and the list does not grow.
    struct Due: Equatable {
        let index: Int
        let key: String
    }
    static func due(_ qs: [ClaudeQuota], resets: [ClaudeQuota.Resets], sent: [String]) -> (add: [Due], sent: [String]) {
        var add: [Due] = [], keep: [String] = []
        for (i, q) in qs.enumerated() {
            guard q.kind == .found, let w = q.week, !(resets.indices.contains(i) && resets[i].week) else { continue }
            let keys = marks.map { (mark: $0, key: "\(q.account)@\(Int(w.resetsAt.timeIntervalSince1970))@\($0)") }
            keep += keys.filter { sent.contains($0.key) }.map(\.key)
            let passed = keys.filter { w.percent >= $0.mark }
            guard let top = passed.last, !sent.contains(top.key) else { continue }
            add.append(.init(index: i, key: top.key))
            keep += passed.map(\.key).filter { !keep.contains($0) }
        }
        return (add, keep.sorted())
    }
}
