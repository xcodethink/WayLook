import Foundation

// MARK: - How much of the Codex quota is used, and when it resets (the Codex card on the Allowance page)
//
// Read-only. With every reply Codex writes a token_count record into the thread's rollout file. Its rate_limits holds
// the account's windows, primary and secondary, each with used_percent, window_minutes and resets_at (older Codex wrote
// resets_in_seconds, counted from the record's time). Only those fields of those two windows are read; nothing else
// in rate_limits is looked at or kept, so what the account has left to spend or what it pays for never reaches the page.
//
// Reads only rollout files under ~/.codex/sessions written within the last 8 days (the longest window is 7 days, so an
// older reply cannot hold a window that has not reset yet), newest file first, from the end of each file. A thread
// picked up again writes into the folder of the day it started, so the whole tree is looked at, not just today's.
// session_meta lines carry account ids: they are dropped as raw bytes before any JSON parsing, as in Codex.swift.

struct CodexWindow: Equatable {
    /// 0–100, as Codex wrote it.
    let used: Double
    let minutes: Int
    let resetsAt: Date
}

struct CodexQuota: Equatable {
    enum Kind: Equatable { case found, none, unrecognized }
    var kind: Kind
    /// Primary first; only the windows Codex filled in.
    var windows: [CodexWindow] = []
    /// The time of the reply the numbers came with.
    var at: Date?
    /// The thread that reply belongs to (from the rollout file's name), and when that thread started.
    var thread: String?
    var started: Date?
    /// Replies that came with rate limits in a shape this code does not know.
    var unrecognized = 0
}

enum CodexQuotaReader {
    static let lookBack: TimeInterval = 8 * 86400
    /// How much of a file's end is read: first the last 256 KB, then the last 4 MB, since a long tool output after the
    /// last reply can push it further back.
    static let tails = [256 << 10, 4 << 20]
    private static let word = Data(#""rate_limits""#.utf8)

    static func read() -> CodexQuota {
        let now = Date()
        var files: [(path: String, at: Double)] = []
        if let e = FileManager.default.enumerator(atPath: Codex.sessionsDir) {
            for case let rel as String in e where Codex.isRollout(rel) {
                let p = Codex.sessionsDir + "/" + rel
                if let d = Paths.changed(p), now.timeIntervalSince1970 - d < lookBack { files.append((p, d)) }
            }
        }
        var best: CodexQuota?, odd = 0
        for f in files.sorted(by: { $0.at > $1.at }) {
            // A file last written before the newest reply found so far cannot hold a later one.
            if let t = best?.at, f.at < t.timeIntervalSince1970 { break }
            let (q, n) = autoreleasepool { newest(in: f.path) }
            odd += n
            if let q, let t = q.at, t > (best?.at ?? .distantPast) { best = q }
        }
        guard var b = best else { return CodexQuota(kind: odd > 0 ? .unrecognized : .none, unrecognized: odd) }
        b.unrecognized = odd
        return b
    }

    /// The last reply in the file that came with rate limits, and how many replies after it came with them in a shape
    /// this code does not know.
    static func newest(in path: String) -> (CodexQuota?, Int) {
        guard let h = FileHandle(forReadingAtPath: path) else { return (nil, 0) }
        defer { try? h.close() }
        let size = (try? h.seekToEnd()) ?? 0
        var odd = 0
        for want in tails {
            let from = size > UInt64(want) ? size - UInt64(want) : 0
            try? h.seek(toOffset: from)
            var data = (try? h.readToEnd()) ?? Data()
            if from > 0, let nl = data.firstIndex(of: 0x0A) { data = Data(data[data.index(after: nl)...]) }
            odd = 0
            for line in data.split(separator: 0x0A).reversed() {
                if Codex.isMeta(line) { continue }
                guard line.range(of: word) != nil,
                      let o = try? JSONSerialization.jsonObject(with: Data(line)) as? [String: Any] else { continue }
                switch found(o, path: path) {
                case .quota(let q): return (q, odd)
                case .odd: odd += 1
                case .skip: break
                }
            }
            if from == 0 { break }
        }
        return (nil, odd)
    }

    private enum Found { case quota(CodexQuota), odd, skip }

    /// A reply's rate limits. A token_count whose rate_limits is missing or null is skipped, not counted odd.
    private static func found(_ o: [String: Any], path: String) -> Found {
        let p = o["payload"] as? [String: Any] ?? [:]
        guard p["type"] as? String == "token_count", let raw = p["rate_limits"], !(raw is NSNull) else { return .skip }
        guard let rl = raw as? [String: Any], let at = (o["timestamp"] as? String).flatMap(time) else { return .odd }
        var ws: [CodexWindow] = []
        for key in ["primary", "secondary"] {
            guard let w = rl[key], !(w is NSNull) else { continue }
            guard let d = w as? [String: Any], let used = (d["used_percent"] as? NSNumber)?.doubleValue, used >= 0,
                  let mins = (d["window_minutes"] as? NSNumber)?.intValue, mins > 0 else { return .odd }
            let reset: Date
            if let r = (d["resets_at"] as? NSNumber)?.doubleValue { reset = Date(timeIntervalSince1970: r) }
            else if let s = (d["resets_in_seconds"] as? NSNumber)?.doubleValue { reset = at.addingTimeInterval(s) }
            else { return .odd }
            ws.append(CodexWindow(used: used, minutes: mins, resetsAt: reset))
        }
        guard !ws.isEmpty else { return .odd }
        return .quota(CodexQuota(kind: .found, windows: ws, at: at, thread: Codex.threadId(of: path), started: started(path)))
    }

    private static func time(_ s: String) -> Date? {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let d = f.date(from: s) { return d }
        f.formatOptions = [.withInternetDateTime]
        return f.date(from: s)
    }

    /// 「rollout-YYYY-MM-DDThh-mm-ss-<id>.jsonl」: when the thread started, in this Mac's time.
    private static func started(_ path: String) -> Date? {
        let name = (path as NSString).lastPathComponent
        guard name.hasPrefix("rollout-"), name.count > 27 else { return nil }
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd'T'HH-mm-ss"
        return f.date(from: String(name.dropFirst(8).prefix(19)))
    }
}

/// The words of the Codex card. Worked out from what the last look found (whether each window had reset by then
/// included), so the page never reads the clock for them; in the language chosen when it is drawn.
enum CodexQuotaText {
    struct Row: Equatable { let title: String; let value: String; let note: String; let dim: Bool }

    static func rows(_ q: CodexQuota, reset: [Bool]) -> [Row] {
        switch q.kind {
        case .none:
            return [Row(title: "Codex", value: L("没读到"), note: L("最近 8 天没有一条带额度的 Codex 回复"), dim: true)]
        case .unrecognized:
            return [Row(title: "Codex", value: L("没读到"),
                        note: L("有 \(num(q.unrecognized)) 条 Codex 回复带着额度，但格式认不出来，可能是 Codex 改了记录格式"), dim: true)]
        case .found:
            return q.windows.enumerated().map { i, w in
                let done = i < reset.count && reset[i]
                return Row(title: span(w.minutes),
                           value: done ? L("已重置") : L("已用 \("\(Int(w.used.rounded()))")%"),
                           note: done ? L("新数字要等 Codex 下次回复") : L("\(when(w.resetsAt)) 重置"),
                           dim: done)
            }
        }
    }

    /// Where the numbers came from: the thread's name when Codex gave it one, else when that thread started.
    static func source(_ q: CodexQuota, name: String?) -> String? {
        guard q.kind == .found, let at = q.at else { return nil }
        if let n = name, !n.isEmpty { return L("数字来自「\(n)」\(when(at)) 的回复") }
        if let s = q.started { return L("数字来自 \(when(s)) 开始的那个 Codex 对话，\(when(at)) 的回复") }
        return L("数字来自 Codex \(when(at)) 的回复")
    }

    /// A window's length in days, hours or minutes, in the page's language.
    static func span(_ minutes: Int) -> String {
        if minutes % 1440 == 0 { return L("\("\(minutes / 1440)") 天一个窗口") }
        if minutes % 60 == 0 { return L("\("\(minutes / 60)") 小时一个窗口") }
        return L("\("\(minutes)") 分钟一个窗口")
    }

    /// A day and a time of day, in the page's language and this Mac's time.
    static func when(_ d: Date) -> String {
        let c = Calendar.current.dateComponents([.month, .day, .hour, .minute], from: d)
        let hm = String(format: "%02d:%02d", c.hour ?? 0, c.minute ?? 0)
        if let e = englishDay(d) { return e + (Lang.shared.isEnglish ? ", " : " ") + hm }
        return "\(c.month ?? 0)/\(c.day ?? 0) " + hm
    }
}
