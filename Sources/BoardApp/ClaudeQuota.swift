import Foundation

// MARK: - How much of each Claude account's weekly quota is used, and when it resets (the Claude card on the Allowance page)
//
// Read-only. Two places hold the numbers, and for each account the newer of the two is shown:
//
// 1. What Claude Code itself kept from the last time /usage was opened in that account: the key
//    「cachedUsageUtilization」 in the account's .claude.json (~/.claude.json for the default account,
//    <profiles folder>/<name>/.claude/.claude.json for the others). The same file holds the account's name, e-mail and
//    many settings; none of that is decoded. The bytes of that one key's object are cut out of the file and only they
//    are parsed, and from them only fetchedAtMs and, for the 5-hour and 7-day windows, utilization,
//    utilization_precise and resets_at are taken. The account id stored next to them is not kept.
//    These numbers are only as new as the last /usage; Claude Code does not update them while it works.
//
// 2. What bin/board-statusline wrote, once it has been put in front of Claude Code's status line: the 5-hour
//    and 7-day windows that came with the account's newest reply, in <data>/cache/claude-limits/<name>.json. That
//    script writes nothing else from what Claude Code hands the status line.
//
// The percentage is shown as /usage shows it: the whole number Claude Code stores (it is the exact share rounded up);
// from the status line, which brings two decimals, the share rounded up.

struct ClaudeQuota: Equatable {
    struct Window: Equatable {
        /// 0–100, with decimals when the source gives them.
        var used: Double
        /// The whole number /usage shows, when the source gives it.
        var shown: Int?
        var resetsAt: Date
        /// As /usage shows it.
        var percent: Int { shown ?? Int((used - 1e-9).rounded(.up)) }
    }
    enum Source: Equatable {
        /// Kept by Claude Code when /usage was last opened in this account.
        case usage
        /// Came with the account's newest reply, through the status line.
        case reply
    }
    enum Kind: Equatable {
        case found
        /// Neither place has numbers for this account.
        case none
        /// A place has numbers, but not in a shape this code knows.
        case unrecognized
    }
    /// "default", or the id of the account's folder under the profiles folder (`Paths.accountID(folder:)`).
    var account: String
    var kind: Kind
    var week: Window?
    var fiveHours: Window?
    /// When the numbers were fetched.
    var at: Date?
    var source: Source?

    /// Whether each window had reset by `now` (then its share no longer holds until new numbers come), and whether the
    /// numbers were more than an hour old by then (Claude Code itself trusts its kept copy for an hour).
    struct Resets: Equatable { var week = false, fiveHours = false, old = false }
    static let fresh: TimeInterval = 3600
    func resets(at now: Date) -> Resets {
        guard kind == .found else { return Resets() }
        return Resets(week: (week?.resetsAt).map { $0 <= now } ?? false, fiveHours: (fiveHours?.resetsAt).map { $0 <= now } ?? false,
                      old: at.map { now.timeIntervalSince($0) > Self.fresh } ?? false)
    }
}

enum ClaudeQuotaReader {
    static let limitsDir = Paths.data + "/cache/claude-limits"
    /// The largest .claude.json that is read.
    static let maxSize = 32 << 20
    static let key = Data("\"cachedUsageUtilization\"".utf8)

    /// The accounts: the default one first, then one per folder under the profiles folder that has a .claude in it.
    /// `limits` is the status line's record for the account, named after its folder; nil for a folder named default in
    /// any capitalization, whose name is the default account's record (on a disk that ignores case, Default.json is
    /// default.json). The status line script keeps no record for such a folder either.
    static func accounts() -> [(name: String, config: String, limits: String?)] {
        var out: [(name: String, config: String, limits: String?)] = [("default", Paths.home + "/.claude.json", limitsDir + "/default.json")]
        let root = Paths.profiles ?? ""
        if !root.isEmpty,
           let names = try? FileManager.default.contentsOfDirectory(atPath: root) {
            for n in names.sorted() where !n.hasPrefix(".") {
                let dir = root + "/" + n + "/.claude"
                var isDir: ObjCBool = false
                if FileManager.default.fileExists(atPath: dir, isDirectory: &isDir), isDir.boolValue {
                    out.append((Paths.accountID(folder: n), dir + "/.claude.json", n.lowercased() == "default" ? nil : limitsDir + "/" + n + ".json"))
                }
            }
        }
        return out
    }

    /// Per file, its change time and what was read from it, so a file that has not changed is not read again.
    nonisolated(unsafe) private static var seen: [String: (changed: Double, quota: ClaudeQuota?, bad: Bool)] = [:]

    static func read() -> [ClaudeQuota] {
        accounts().map { a in
            let u = cached(a.config) { usage($0, account: a.name) }
            let r = a.limits.map { cached($0) { reply($0, account: a.name) } } ?? (quota: nil, bad: false)
            let best = [u.quota, r.quota].compactMap { $0 }.max { ($0.at ?? .distantPast) < ($1.at ?? .distantPast) }
            if let b = best { return b }
            return ClaudeQuota(account: a.name, kind: u.bad || r.bad ? .unrecognized : .none)
        }
    }

    private static func cached(_ path: String, _ parse: (String) -> (ClaudeQuota?, Bool)) -> (quota: ClaudeQuota?, bad: Bool) {
        guard let c = Paths.changed(path) else { seen[path] = nil; return (nil, false) }
        if let s = seen[path], s.changed == c { return (s.quota, s.bad) }
        let (q, bad) = autoreleasepool { parse(path) }
        seen[path] = (c, q, bad)
        return (q, bad)
    }

    // MARK: Claude Code's own copy from /usage

    /// (numbers, false) when found; (nil, true) when the key is there but its shape is not known; (nil, false) when
    /// the file has no such key (the account never opened /usage).
    static func usage(_ path: String, account: String) -> (ClaudeQuota?, Bool) {
        guard let size = (try? FileManager.default.attributesOfItem(atPath: path))?[.size] as? NSNumber,
              size.intValue <= maxSize, let data = FileManager.default.contents(atPath: path) else { return (nil, false) }
        guard let slice = object(after: key, in: data) else { return (nil, data.range(of: key) != nil) }
        guard let o = try? JSONSerialization.jsonObject(with: slice) as? [String: Any],
              let at = date(ms: o["fetchedAtMs"]), let u = o["utilization"] as? [String: Any] else { return (nil, true) }
        let week = window(u["seven_day"]), five = window(u["five_hour"])
        // Both windows can be null (the account is on a plan without them); that is no numbers, not a bad shape.
        if week == nil && five == nil { return (nil, !(isNull(u["seven_day"]) && isNull(u["five_hour"]))) }
        return (ClaudeQuota(account: account, kind: .found, week: week, fiveHours: five, at: at, source: .usage), false)
    }

    private static func window(_ x: Any?) -> ClaudeQuota.Window? {
        guard let w = x as? [String: Any], let r = w["resets_at"] as? String, let reset = iso(r) else { return nil }
        let whole = (w["utilization"] as? NSNumber)?.doubleValue
        let precise = (w["utilization_precise"] as? NSNumber)?.doubleValue
        guard let used = precise ?? whole, used.isFinite, used >= 0 else { return nil }
        return .init(used: used, shown: whole.map { Int($0.rounded()) }, resetsAt: reset)
    }

    private static func isNull(_ x: Any?) -> Bool { x == nil || x is NSNull }

    /// The bytes of the JSON object that follows `key` and a colon: only those bytes are handed to the JSON parser.
    static func object(after key: Data, in data: Data) -> Data? {
        guard let k = data.range(of: key) else { return nil }
        var i = k.upperBound
        func skip() { while i < data.endIndex, [0x20, 0x09, 0x0A, 0x0D].contains(data[i]) { i += 1 } }
        skip()
        guard i < data.endIndex, data[i] == 0x3A else { return nil }   // :
        i += 1
        skip()
        guard i < data.endIndex, data[i] == 0x7B else { return nil }   // {
        let start = i
        var depth = 0, inString = false, escaped = false
        while i < data.endIndex {
            let c = data[i]
            if inString {
                if escaped { escaped = false } else if c == 0x5C { escaped = true } else if c == 0x22 { inString = false }
            } else if c == 0x22 { inString = true
            } else if c == 0x7B { depth += 1
            } else if c == 0x7D {
                depth -= 1
                if depth == 0 { return data.subdata(in: start..<(i + 1)) }
            }
            i += 1
        }
        return nil
    }

    // MARK: What the status line brought

    static let replyVersion = 1

    static func reply(_ path: String, account: String) -> (ClaudeQuota?, Bool) {
        guard let size = (try? FileManager.default.attributesOfItem(atPath: path))?[.size] as? NSNumber,
              size.intValue <= 64 << 10, let data = FileManager.default.contents(atPath: path) else { return (nil, false) }
        guard let o = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              (o["v"] as? NSNumber)?.intValue == replyVersion,
              let at = (o["at"] as? NSNumber)?.doubleValue, at > 0 else { return (nil, true) }
        func w(_ x: Any?) -> ClaudeQuota.Window? {
            guard let d = x as? [String: Any], let used = (d["used"] as? NSNumber)?.doubleValue, used.isFinite, used >= 0,
                  let r = (d["resets_at"] as? NSNumber)?.doubleValue, r > 0 else { return nil }
            return .init(used: used, shown: nil, resetsAt: Date(timeIntervalSince1970: r))
        }
        let week = w(o["seven_day"]), five = w(o["five_hour"])
        if week == nil && five == nil { return (nil, true) }
        return (ClaudeQuota(account: account, kind: .found, week: week, fiveHours: five,
                            at: Date(timeIntervalSince1970: at), source: .reply), false)
    }

    // MARK: helpers

    private static func date(ms x: Any?) -> Date? {
        guard let n = (x as? NSNumber)?.doubleValue, n > 0 else { return nil }
        return Date(timeIntervalSince1970: n / 1000)
    }

    private static func iso(_ s: String) -> Date? {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        if let d = f.date(from: s) { return d }
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f.date(from: s)
    }
}

/// The words of the Claude card. Worked out from what the last look found (whether each week had reset by then
/// included), so the page never reads the clock for them.
enum ClaudeQuotaText {
    static func label(_ account: String) -> String { account == "default" ? L("默认账号") : L("账号 ") + account }

    static func row(_ q: ClaudeQuota, resets: ClaudeQuota.Resets) -> CodexQuotaText.Row {
        let reset = resets.week
        switch q.kind {
        case .none:
            return .init(title: label(q.account), value: L("没读到"), note: L("在这个账号里打开一次 /usage 就有了"), dim: true)
        case .unrecognized:
            return .init(title: label(q.account), value: L("没读到"), note: L("Claude Code 存的用量认不出来，可能是升级改了格式"), dim: true)
        case .found:
            guard let w = q.week else {
                return .init(title: label(q.account), value: L("没读到"), note: L("这个账号没有一周的额度"), dim: true)
            }
            if reset {
                return .init(title: label(q.account), value: L("已重置"), note: L("在这个账号里打开一次 /usage 就会更新"), dim: true)
            }
            var note = L("\(CodexQuotaText.when(w.resetsAt)) 重置")
            if let f = q.fiveHours, !resets.fiveHours { note += L("；5 小时内已用 \("\(f.percent)")%") }
            return .init(title: label(q.account), value: L("已用 \("\(w.percent)")%"), note: note, dim: false)
        }
    }

    /// Where the numbers came from and when, under each account.
    static func source(_ q: ClaudeQuota) -> String? {
        guard q.kind == .found, let at = q.at else { return nil }
        let w = CodexQuotaText.when(at)
        return q.source == .reply ? L("\(w) 回复时带来的数") : L("\(w) 打开 /usage 时查的数")
    }

    /// The menu bar line for the fullest account: 「Claude 本周」, the share, the account, how old the numbers are when
    /// more than an hour, and when the week resets.
    static func bar(_ qs: [ClaudeQuota], resets: [ClaudeQuota.Resets]) -> (percent: String, account: String, age: String?, reset: String)? {
        guard let i = fullestIndex(qs, resets: resets), let w = qs[i].week else { return nil }
        let old = resets.indices.contains(i) && resets[i].old
        return ("\(w.percent)%", label(qs[i].account), old ? qs[i].at.map { L("\(CodexQuotaText.when($0)) 的数") } : nil,
                L("\(CodexQuotaText.when(w.resetsAt)) 重置"))
    }

    /// The account whose week is fullest and has not reset: the one the menu bar shows.
    static func fullestIndex(_ qs: [ClaudeQuota], resets: [ClaudeQuota.Resets]) -> Int? {
        qs.indices.filter { qs[$0].kind == .found && qs[$0].week != nil && !(resets.indices.contains($0) && resets[$0].week) }
            .max { (qs[$0].week?.used ?? 0) < (qs[$1].week?.used ?? 0) }
    }
}
