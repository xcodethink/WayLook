import Foundation
#if canImport(CZstd)
import CZstd
#endif

// MARK: - Codex tokens for the Allowance page
//
// Read-only. Opens only rollout files (rollout-*.jsonl and rollout-*.jsonl.zst) under ~/.codex/sessions and
// ~/.codex/archived_sessions; nothing else there. A Codex session gets its own scanner, snapshot and cache, apart from
// the Claude ones (UsageScanner and its cache), so the menu bar panel and the send sheet, which read only Claude's
// snapshot, never see these numbers; the Allowance page puts the two together.
//
// Privacy: the first record of a rollout (session_meta) carries account ids. Every line goes through Codex.isMeta
// before any JSON parsing and a session_meta line is never parsed: from the first one only two values are taken as raw
// bytes, the parent session id (forked_from_id / parent_thread_id, a UUID) and which app started the session
// (originator, mapped to one of five codes). Nothing else of that line is kept.
//
// Counting, per session (the session id is the UUID in the file name, so a session that moves to a compressed or
// archived file keeps its numbers):
//   - Records: one token_usage_record per model reply, carrying this session's id, deduplicated by response id.
//   - Totals: token_count lines carry the running total. The first one counted adds only its own last usage (a
//     session forked from another one starts with the parent's total); after it, a higher total adds the difference,
//     a lower total that equals its own last usage is a restart and adds it, any other lower total is out of order.
//     In a child session the leading token_counts whose totals the parent also wrote are a replay of the parent and
//     only raise the high mark.
//   - A session whose own records number at least 95% of the token_counts the totals count added uses its records;
//     otherwise its totals (records were not written by older Codex versions). Both are kept, the choice is made when
//     a snapshot is taken, since a session can turn from one to the other as it grows.
//   - Input in a Codex usage includes the cached part and output includes reasoning: fresh input is input − cached,
//     cache read is cached, output is output as is, cache writes are 0.
//   - Day and minute come from the line's own time; the model from the record, or else the latest turn_context; the
//     project from the session's first turn_context working folder, by the board's own project rule.
// A file that shrank, or was replaced by a shorter one, makes only its own session count again from the top.

enum CodexOrigin: String, Codable, CaseIterable {
    case desktop, vscode, exec, work, other

    /// The originator value as raw bytes right after `"originator":"`; anything unknown is `other`.
    static func of(_ b: UnsafeRawPointer, _ s: Int, _ e: Int) -> CodexOrigin {
        for (word, o) in known where e - s > word.count {
            if word.withUnsafeBytes({ memcmp(b + s, $0.baseAddress!, word.count) }) == 0,
               b.load(fromByteOffset: s + word.count, as: UInt8.self) == 0x22 { return o }
        }
        return .other
    }
    private static let known: [([UInt8], CodexOrigin)] = [
        (Array("Codex Desktop".utf8), .desktop), (Array("codex_vscode".utf8), .vscode),
        (Array("codex_exec".utf8), .exec), (Array("codex_work_desktop".utf8), .work),
    ]
}

/// A usage object of a Codex line, as written: input includes cached input, output includes reasoning.
struct CodexTotal: Codable, Equatable {
    let input, cached, output, total: Int

    init(input: Int = 0, cached: Int = 0, output: Int = 0, total: Int = 0) {
        self.input = input; self.cached = cached; self.output = output; self.total = total
    }
    init?(_ v: Any?) {
        guard let o = v as? [String: Any] else { return nil }
        func n(_ k: String) -> Int? { (o[k] as? NSNumber)?.intValue }
        input = n("input_tokens") ?? 0; cached = n("cached_input_tokens") ?? 0; output = n("output_tokens") ?? 0
        total = n("total_tokens") ?? input + output
    }
    /// In the board's own split; a negative part counts as 0.
    var tok: Tok { Tok(i: max(0, input - cached), c: 0, r: max(0, cached), o: max(0, output)) }
    static func - (a: CodexTotal, b: CodexTotal) -> CodexTotal {
        CodexTotal(input: a.input - b.input, cached: a.cached - b.cached, output: a.output - b.output, total: a.total - b.total)
    }
}

struct CodexDay: Codable, Equatable {
    var t = Tok()
    var n = 0                       // replies counted
    var models: [String: Tok] = [:]
    static func + (a: CodexDay, b: CodexDay) -> CodexDay {
        var m = a.models
        for (k, v) in b.models { m[k, default: Tok()] += v }
        return CodexDay(t: a.t + b.t, n: a.n + b.n, models: m)
    }
}

/// What is kept of one Codex session (one rollout file, under its session id).
struct CodexThread: Codable {
    var parent: String?
    var origin = CodexOrigin.other
    var metaSeen = false
    var start = ""                  // the start time in the file name, for ordering
    var path = ""
    var ino: UInt64 = 0
    var fsize: UInt64 = 0           // size on disk at the last look
    var read: UInt64 = 0            // record bytes taken in (decompressed for .zst), always at a line end
    var cwd: String?
    var model = ""                  // the latest turn_context model
    // totals
    var high: CodexTotal?
    var leading = true              // no token_count counted yet
    var added = 0
    var byTotals: [String: CodexDay] = [:]
    var recentTotals: [Int: Tok] = [:]
    // records
    var recIds = Data()             // FNV-1a of every response id counted, 8 bytes each
    var recs = 0
    var byRecords: [String: CodexDay] = [:]
    var recentRecords: [Int: Tok] = [:]
    var lastAt: Double?
    var last: Double?
    // what could not be read
    var usageLines = 0
    var parsed = 0
    var undecodable = false

    var usesRecords: Bool { recs > 0 && Double(recs) >= CodexUsageScanner.enough * Double(added) }
    var days: [String: CodexDay] { usesRecords ? byRecords : byTotals }
    var recent: [Int: Tok] { usesRecords ? recentRecords : recentTotals }
    var unreadable: Bool { undecodable || (usageLines > 0 && parsed == 0) }
}

struct CodexUsageState: Codable {
    static let current = 1
    var version = CodexUsageState.current
    var threads: [String: CodexThread] = [:]
    var active: [String: [UInt64]] = [:]
    var firstDone = false
}

/// One Codex session as the Allowance page counts it: a session and every session forked from it.
struct CodexSessionUse: Identifiable {
    let id: String
    var origin: CodexOrigin
    var project: String
    var rule: String                // `工作目录` / `未归属` (working folder / unassigned), as SessionUse
    var title: String?
    var days: [String: CodexDay] = [:]
    var children = 0
    var last: Date?
    /// `rule` as the Allowance page says it, in the words it uses for Claude's conversations.
    var ruleText: String { SessionUse(id: id, project: project, rule: rule).ruleText }
}

struct CodexUsageSnapshot {
    let sessions: [CodexSessionUse]
    let unreadable: Int
    let files: Int
    let bytes: UInt64
    let active: [String: [UInt64]]
    let recent: [String: [Int: Tok]]
    /// A forked session's id → the id of the session it is counted in; only sessions that are counted in another.
    let root: [String: String]
    /// The session a thread is counted in: itself unless it was forked from another.
    func counted(in id: String) -> String { root[id] ?? id }
}

final class CodexUsageScanner {
    /// A session uses its records when they number at least this share of the token_counts its totals added.
    static let enough = 0.95
    /// The largest window a compressed file may ask for (2^27 bytes); a file asking for more counts as unreadable.
    static let windowLogMax: Int32 = 27
    static var canDecompress: Bool {
        #if canImport(CZstd)
        return true
        #else
        return false
        #endif
    }

    var state = CodexUsageState()
    /// The totals of every session other sessions were forked from, for spotting a replay at the top of a child;
    /// kept only until the first count of the whole history is done.
    var parentTotals: [String: Set<Int>] = [:]
    private var floorMinute = 0
    private var quarter = (n: -1, day: "", minute: 0)
    private let projects = UsageScanner(root: "", cacheDir: nil)

    private let cacheDir: String, sp: String, pp: String
    init() {
        cacheDir = UsageStore.codexCacheDir
        sp = cacheDir + "/state.json"
        pp = cacheDir + "/parents.json"
        load()
    }

    // MARK: cache

    private func load() {
        guard let d = FileManager.default.contents(atPath: sp),
              let st = try? JSONDecoder().decode(CodexUsageState.self, from: d), st.version == CodexUsageState.current else { return }
        state = st
        if !st.firstDone, let d = FileManager.default.contents(atPath: pp),
           let p = try? JSONDecoder().decode([String: Set<Int>].self, from: d) { parentTotals = p }
    }

    func save() {
        try? FileManager.default.createDirectory(atPath: cacheDir, withIntermediateDirectories: true)
        if state.firstDone {
            try? FileManager.default.removeItem(atPath: pp)
        } else if let js = try? JSONEncoder().encode(parentTotals) {
            try? js.write(to: URL(fileURLWithPath: pp), options: .atomic)
        }
        if let js = try? JSONEncoder().encode(state) { try? js.write(to: URL(fileURLWithPath: sp), options: .atomic) }
    }

    // MARK: listing

    struct Rec { let id: String; let path: String; let zst: Bool; let size: UInt64; let ino: UInt64; let start: String }

    private static let idRe = try! NSRegularExpression(pattern: #"([0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12})\.jsonl(\.zst)?$"#)

    /// One file per session: the plain file while it is there (a compressed copy may be on its way), else the
    /// compressed one; of two of a kind, the one already being read, else the larger.
    func list() -> [Rec] {
        var all: [Rec] = []
        for dir in [Codex.root + "/sessions", Codex.root + "/archived_sessions"] {
            let d = realPath(dir)
            guard let e = FileManager.default.enumerator(atPath: d) else { continue }
            while let rel = e.nextObject() as? String {
                let name = (rel as NSString).lastPathComponent
                guard name.hasPrefix("rollout-") else { continue }
                let zst = name.hasSuffix(".jsonl.zst")
                guard zst || name.hasSuffix(".jsonl") else { continue }
                let ns = name as NSString
                guard let m = Self.idRe.firstMatch(in: name, range: NSRange(location: 0, length: ns.length)) else { continue }
                let p = d + "/" + rel
                var st = stat()
                guard stat(p, &st) == 0, (st.st_mode & S_IFMT) == S_IFREG else { continue }
                let id = ns.substring(with: m.range(at: 1))
                let start = name.count > 27 ? String(name.dropFirst(8).prefix(19)) : ""
                all.append(Rec(id: id, path: p, zst: zst, size: UInt64(st.st_size), ino: UInt64(st.st_ino), start: start))
            }
        }
        var byId: [String: Rec] = [:]
        for r in all {
            guard let o = byId[r.id] else { byId[r.id] = r; continue }
            if o.zst != r.zst { if !r.zst { byId[r.id] = r }; continue }
            let cur = state.threads[r.id]?.path
            if r.path == cur || (o.path != cur && r.size > o.size) { byId[r.id] = r }
        }
        return Array(byId.values)
    }

    // MARK: one pass

    struct Pass { var files = 0; var bytes: UInt64 = 0; var read: UInt64 = 0; var changed = false; var todo = 0; var done = 0 }

    /// Reads whatever is new. `save`: called between two sessions, so a long first count can keep its place.
    @discardableResult
    func pass(progress: (Int, Int) -> Void, save: () -> Void) -> Pass {
        let recs = list()
        floorMinute = Int(Date().timeIntervalSince1970 / 60) - UsageScanner.recentMinutes
        var p = Pass()
        for r in recs { p.files += 1; p.bytes += r.size }
        // A new session: its first line says whose fork it is, so a parent can be read before its children.
        for r in recs where state.threads[r.id] == nil {
            var t = CodexThread()
            t.start = r.start
            autoreleasepool { head(r, &t) }
            state.threads[r.id] = t
            p.changed = true
        }
        // Parents before their children (a child's replay is spotted against its parent's totals), then by start.
        func depth(_ id: String) -> Int {
            var n = 0, cur = id, seen: Set<String> = [id]
            while let up = state.threads[cur]?.parent, state.threads[up] != nil, seen.insert(up).inserted { n += 1; cur = up }
            return n
        }
        func changed(_ r: Rec) -> Bool {
            guard let t = state.threads[r.id] else { return true }
            return t.path != r.path || t.ino != r.ino || t.fsize != r.size || (!r.zst && r.size > t.read)
        }
        func before(_ a: (r: Rec, d: Int), _ b: (r: Rec, d: Int)) -> Bool {
            if a.d != b.d { return a.d < b.d }
            if a.r.start != b.r.start { return a.r.start < b.r.start }
            return a.r.path < b.r.path
        }
        let todo: [Rec] = recs.filter(changed).map { (r: $0, d: depth($0.id)) }.sorted(by: before).map(\.r)
        p.todo = todo.count
        let parents = state.firstDone ? Set<String>() : Set(state.threads.values.compactMap(\.parent))
        for (k, r) in todo.enumerated() {
            var t = state.threads[r.id] ?? CodexThread()
            autoreleasepool { p.read += read(r, into: &t, collect: parents.contains(r.id)) }
            state.threads[r.id] = t
            p.changed = true
            p.done = k + 1
            progress(k + 1, todo.count)
            save()
        }
        if !state.firstDone, p.done == p.todo {
            state.firstDone = true
            parentTotals = [:]
        }
        for (id, t) in state.threads where t.recentTotals.keys.contains(where: { $0 < floorMinute }) || t.recentRecords.keys.contains(where: { $0 < floorMinute }) {
            var u = t
            u.recentTotals = t.recentTotals.filter { $0.key >= floorMinute }
            u.recentRecords = t.recentRecords.filter { $0.key >= floorMinute }
            state.threads[id] = u
        }
        return p
    }

    /// The first line of a new file, for the parent id and the originator only.
    private func head(_ r: Rec, _ t: inout CodexThread) {
        if r.zst {
            _ = Self.decompressLines(r.path, skip: 0) { b, s, e in
                let d = Data(bytesNoCopy: UnsafeMutableRawPointer(mutating: b + s), count: e - s, deallocator: .none)
                if Codex.isMeta(d) { meta(b, s, e, &t) }
                return false
            }
        } else if let h = FileHandle(forReadingAtPath: r.path) {
            defer { try? h.close() }
            let data = (try? h.read(upToCount: 4 << 20)) ?? Data()
            guard let nl = data.firstIndex(of: 0x0A) else { return }
            data.withUnsafeBytes { raw in
                guard let b = raw.baseAddress else { return }
                let e = nl - data.startIndex
                let d = Data(bytesNoCopy: UnsafeMutableRawPointer(mutating: b), count: e, deallocator: .none)
                if Codex.isMeta(d) { meta(b, 0, e, &t) }
            }
        }
    }

    private func read(_ r: Rec, into t: inout CodexThread, collect: Bool) -> UInt64 {
        var totals: Set<Int>? = collect ? (parentTotals[r.id] ?? []) : nil
        let fromParent = state.firstDone ? nil : t.parent.flatMap { parentTotals[$0] }
        func reset() {
            let keep = (t.start, t.parent, t.origin, t.metaSeen)
            t = CodexThread()
            (t.start, t.parent, t.origin, t.metaSeen) = keep
            if totals != nil { totals = [] }
        }
        var seenRec = Set<UInt64>()
        t.recIds.withUnsafeBytes { raw in
            for k in 0..<(raw.count / 8) { seenRec.insert(raw.loadUnaligned(fromByteOffset: k * 8, as: UInt64.self)) }
        }
        var took: UInt64 = 0
        let each: (UnsafeRawPointer, Int, Int) -> Bool = { [self] b, s, e in
            line(b, s, e, id: r.id, &t, &seenRec, &totals, fromParent)
            return true
        }
        if r.zst {
            if !Self.canDecompress { t.undecodable = true }
            else {
                let size = Self.contentSize(r.path)
                if let size, size < t.read { reset() }
                if size == nil || size! > t.read {
                    var out = Self.decompressLines(r.path, skip: t.read, each)
                    if out.ok, out.end < t.read { reset(); out = Self.decompressLines(r.path, skip: 0, each) }
                    if out.end > t.read { took = out.end - t.read; t.read = out.end }
                    t.undecodable = !out.ok
                } else {
                    t.undecodable = false
                }
            }
        } else {
            if r.size < t.read { reset() }
            took = readPlain(r.path, from: t.read, upTo: r.size, each)
            t.read += took
            t.undecodable = false
        }
        t.path = r.path; t.ino = r.ino; t.fsize = r.size
        if let totals { parentTotals[r.id] = totals }
        return took
    }

    /// Complete lines of a plain file from `from` up to `upTo`; returns the bytes taken in (up to the last line end).
    private func readPlain(_ path: String, from: UInt64, upTo size: UInt64, _ each: (UnsafeRawPointer, Int, Int) -> Bool) -> UInt64 {
        guard let data = try? Data(contentsOf: URL(fileURLWithPath: path), options: .alwaysMapped) else { return 0 }
        let end = min(Int(size), data.count), start = Int(from)
        guard end > start else { return 0 }
        var consumed = start
        data.withUnsafeBytes { (raw: UnsafeRawBufferPointer) in
            guard let base = raw.baseAddress else { return }
            var s = start, more = true
            while more, s < end {
                autoreleasepool {
                    var n = 0
                    while n < UsageScanner.linesPerPool, s < end {
                        guard let q = memchr(base + s, 0x0A, end - s) else { more = false; return }
                        let e = base.distance(to: UnsafeRawPointer(q))
                        _ = each(base, s, e)
                        s = e + 1; n += 1
                    }
                }
            }
            consumed = s
        }
        return UInt64(consumed - start)
    }

    // MARK: one line

    private enum Kind { case count, record, context }

    private func line(_ b: UnsafeRawPointer, _ s: Int, _ e: Int, id: String, _ t: inout CodexThread,
                      _ seenRec: inout Set<UInt64>, _ totals: inout Set<Int>?, _ fromParent: Set<Int>?) {
        guard e - s > 16 else { return }
        let d = Data(bytesNoCopy: UnsafeMutableRawPointer(mutating: b + s), count: e - s, deallocator: .none)
        if Codex.isMeta(d) {
            if !t.metaSeen { meta(b, s, e, &t) }
            return
        }
        let head = min(e, s + 300)
        let kind: Kind
        if Pat.tokenCount.find(b, s, head) != nil { kind = .count }
        else if Pat.record.find(b, s, head) != nil { kind = .record }
        else if Pat.turnContext.find(b, s, head) != nil { kind = .context }
        else { return }
        if kind != .context { t.usageLines += 1 }
        guard let o = (try? JSONSerialization.jsonObject(with: d)) as? [String: Any],
              let p = o["payload"] as? [String: Any] else { return }
        let ts = UsageScanner.time(b, s, min(e, s + 256))
        switch kind {
        case .context:
            guard o["type"] as? String == "turn_context" else { return }
            if t.cwd == nil, let c = p["cwd"] as? String, !c.isEmpty { t.cwd = c }
            if let m = p["model"] as? String, !m.isEmpty { t.model = m }
        case .count:
            guard o["type"] as? String == "event_msg", p["type"] as? String == "token_count" else { return }
            t.parsed += 1
            guard let info = p["info"] as? [String: Any], let tot = CodexTotal(info["total_token_usage"]) else { return }
            let own = CodexTotal(info["last_token_usage"])
            totals?.insert(tot.total)
            if t.leading, let fp = fromParent, fp.contains(tot.total) {
                if tot.total > (t.high?.total ?? -1) { t.high = tot }
                return
            }
            var add: Tok?
            if t.leading || t.high == nil {
                add = (own ?? (t.parent == nil ? tot : CodexTotal())).tok
                t.leading = false; t.high = tot
            } else if let h = t.high {
                if tot.total > h.total { add = (tot - h).tok; t.high = tot }
                else if tot.total < h.total, let l = own, l.total > 0, tot.total == l.total { add = l.tok; t.high = tot }
            }
            guard let a = add else { return }
            t.added += 1
            place(a, ts, t.model, records: false, &t)
        case .record:
            guard o["type"] as? String == "token_usage_record" else { return }
            t.parsed += 1
            guard p["thread_id"] as? String == id, let u = CodexTotal(p["usage"]) else { return }
            if let rid = p["response_id"] as? String {
                let h = Self.fnv(rid)
                guard seenRec.insert(h).inserted else { return }
                withUnsafeBytes(of: h) { t.recIds.append(contentsOf: $0) }
            }
            t.recs += 1
            let m = (p["model"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? t.model
            place(u.tok, ts, m, records: true, &t)
        }
    }

    private func place(_ a: Tok, _ ts: Double?, _ model: String, records: Bool, _ t: inout CodexThread) {
        let day = ts.map(UsageScanner.dayKey) ?? "unknown"
        let days: WritableKeyPath<CodexThread, [String: CodexDay]> = records ? \.byRecords : \.byTotals
        t[keyPath: days][day, default: CodexDay()].t += a
        t[keyPath: days][day, default: CodexDay()].n += 1
        t[keyPath: days][day, default: CodexDay()].models[model, default: Tok()] += a
        guard let ts else { return }
        t.last = max(t.last ?? ts, ts)
        let mi = Int(ts / 60)
        let recent: WritableKeyPath<CodexThread, [Int: Tok]> = records ? \.recentRecords : \.recentTotals
        if mi >= floorMinute { t[keyPath: recent][mi, default: Tok()] += a }
        mark(ts, after: t.lastAt)
        if t.lastAt.map({ ts > $0 }) ?? true { t.lastAt = ts }
    }

    /// The two values taken from a session_meta line, as raw bytes; the line itself is not kept.
    private func meta(_ b: UnsafeRawPointer, _ s: Int, _ e: Int, _ t: inout CodexThread) {
        t.metaSeen = true
        for pat in [Pat.forked, Pat.parentThread] {
            guard let k = pat.find(b, s, e) else { continue }
            if let v = Self.uuid(b, k + pat.count, e) { t.parent = v; break }
        }
        if let k = Pat.originator.find(b, s, e) { t.origin = CodexOrigin.of(b, k + Pat.originator.count, e) }
    }

    /// A session id (lowercase UUID) right after an opening quote, or nil.
    private static func uuid(_ b: UnsafeRawPointer, _ s: Int, _ e: Int) -> String? {
        guard e - s > 36, b.load(fromByteOffset: s + 36, as: UInt8.self) == 0x22 else { return nil }
        for i in 0..<36 {
            let c = b.load(fromByteOffset: s + i, as: UInt8.self)
            let ok = [8, 13, 18, 23].contains(i) ? c == 0x2D : (c >= 0x30 && c <= 0x39) || (c >= 0x61 && c <= 0x66)
            if !ok { return nil }
        }
        return String(decoding: UnsafeRawBufferPointer(start: b + s, count: 36), as: UTF8.self)
    }

    private static func fnv(_ s: String) -> UInt64 {
        var h: UInt64 = 0xcbf29ce484222325
        for c in s.utf8 { h ^= UInt64(c); h = h &* 0x100000001b3 }
        return h
    }

    /// Marks a counted line's minute in `state.active`, and the minutes since the same session's previous one when
    /// that came at most UsageScanner.workGap before it (the Claude count's rule).
    private func mark(_ ts: Double, after last: Double?) {
        let to = Int(ts / 60)
        var from = to
        if let l = last, ts > l, ts - l <= UsageScanner.workGap { from = Int(l / 60) }
        for m in from...to {
            let (day, i) = local(m)
            state.active[day, default: Array(repeating: 0, count: 23)][i >> 6] |= UInt64(1) << UInt64(i & 63)
        }
    }

    /// The local day and minute of the day of a minute since 1970, a quarter hour at a time (as UsageScanner does).
    private func local(_ m: Int) -> (String, Int) {
        let q = m / 15
        if q != quarter.n {
            var tt = time_t(q * 15 * 60), lt = tm()
            localtime_r(&tt, &lt)
            quarter = (q, String(format: "%04d-%02d-%02d", Int(lt.tm_year) + 1900, Int(lt.tm_mon) + 1, Int(lt.tm_mday)),
                       Int(lt.tm_hour) * 60 + Int(lt.tm_min))
        }
        return (quarter.day, min(1439, quarter.minute + m - q * 15))
    }

    /// The words a line is recognised by (in its first 300 bytes) and the two session_meta keys taken.
    private enum Pat {
        static let tokenCount = UsageScanner.Pat("\"token_count\"", anchor: "k")
        static let record = UsageScanner.Pat("\"token_usage_record\"", anchor: "g")
        static let turnContext = UsageScanner.Pat("\"turn_context\"", anchor: "x")
        static let forked = UsageScanner.Pat("\"forked_from_id\":\"", anchor: "k")
        static let parentThread = UsageScanner.Pat("\"parent_thread_id\":\"", anchor: "p")
        static let originator = UsageScanner.Pat("\"originator\":\"", anchor: "g")
    }

    // MARK: snapshot

    /// `names`: Codex's own thread names (session_index.jsonl), read by the caller.
    func snapshot(_ p: Pass, names: [String: String]) -> CodexUsageSnapshot {
        func root(_ id: String) -> String {
            var cur = id, seen: Set<String> = [id]
            while let up = state.threads[cur]?.parent, seen.insert(up).inserted { cur = up }
            return cur
        }
        var byRoot: [String: CodexSessionUse] = [:]
        var recent: [String: [Int: Tok]] = [:]
        var cwd: [String: (start: String, dir: String)] = [:]
        var origin: [String: (start: String, o: CodexOrigin)] = [:]
        var roots: [String: String] = [:]
        for (id, t) in state.threads {
            let r = root(id)
            var s = byRoot[r] ?? CodexSessionUse(id: r, origin: .other, project: SessionUse.unassigned, rule: SessionUse.unassigned)
            for (d, u) in t.days { s.days[d] = (s.days[d] ?? CodexDay()) + u }
            if id != r { s.children += 1; roots[id] = r }
            if let z = t.last { s.last = max(s.last ?? Date(timeIntervalSince1970: z), Date(timeIntervalSince1970: z)) }
            for (m, v) in t.recent { recent[r, default: [:]][m, default: Tok()] += v }
            // The session's own file decides; without it, the earliest child.
            let rank = id == r ? "" : t.start
            if let c = t.cwd, cwd[r].map({ rank < $0.start }) ?? true { cwd[r] = (rank, c) }
            if t.metaSeen, origin[r].map({ rank < $0.start }) ?? true { origin[r] = (rank, t.origin) }
            byRoot[r] = s
        }
        for (r, var s) in byRoot {
            s.title = names[r]
            s.origin = origin[r]?.o ?? .other
            if let c = cwd[r]?.dir {
                // not UI text: the two below are stored codes, the same in every language; pages show them through SessionUse.ruleText / shown
                if c.hasPrefix(Codex.scratchRoot) { s.project = "Codex 工作文件夹"; s.rule = "工作目录" }  // not UI text: same as above
                else if c != Paths.dev, let p = projects.project(ofPath: c) { s.project = p; s.rule = "工作目录" }  // not UI text: same as above
            }
            byRoot[r] = s
        }
        let bad = state.threads.values.filter(\.unreadable).count
        return CodexUsageSnapshot(sessions: Array(byRoot.values), unreadable: bad, files: p.files, bytes: p.bytes,
                                  active: state.active, recent: recent, root: roots)
    }

    // MARK: compressed files

    /// The decompressed size a .zst file's frame header states; nil when it states none or the file is not zstd.
    static func contentSize(_ path: String) -> UInt64? {
        #if canImport(CZstd)
        guard let h = FileHandle(forReadingAtPath: path) else { return nil }
        defer { try? h.close() }
        let d = (try? h.read(upToCount: 18)) ?? Data()
        let n = d.withUnsafeBytes { ZSTD_getFrameContentSize($0.baseAddress, $0.count) }
        return n >= UInt64.max - 1 ? nil : n
        #else
        return nil
        #endif
    }

    /// Streams a .zst file through a fixed output buffer, drops the first `skip` decompressed bytes and hands every
    /// line after them to `each` (which returns false to stop). The frame header's size is never used to size a
    /// buffer; a window larger than 2^windowLogMax fails. `end`: decompressed bytes up to the last line handed over
    /// (a last line without a newline counts: the file is complete). `ok` false when the file does not decompress.
    static func decompressLines(_ path: String, skip: UInt64, _ each: (UnsafeRawPointer, Int, Int) -> Bool) -> (ok: Bool, end: UInt64) {
        #if canImport(CZstd)
        guard let src = try? Data(contentsOf: URL(fileURLWithPath: path), options: .alwaysMapped),
              let ds = ZSTD_createDStream() else { return (false, 0) }
        defer { ZSTD_freeDStream(ds) }
        guard ZSTD_isError(ZSTD_DCtx_setParameter(ds, ZSTD_d_windowLogMax, windowLogMax)) == 0 else { return (false, 0) }
        let chunk = 1 << 20
        var cap = 4 << 20
        var buf = UnsafeMutableRawPointer.allocate(byteCount: cap, alignment: 16)
        defer { buf.deallocate() }
        var used = 0, scan = 0          // bytes held (from the start of an unfinished line); where to look for a newline
        var base: UInt64 = 0            // decompressed offset of buf[0]
        var produced: UInt64 = 0
        var ok = true, stop = false
        src.withUnsafeBytes { raw in
            var inb = ZSTD_inBuffer(src: raw.baseAddress, size: raw.count, pos: 0)
            while !stop {
                if cap - used < chunk {
                    let bigger = max(cap * 2, used + chunk)
                    let nb = UnsafeMutableRawPointer.allocate(byteCount: bigger, alignment: 16)
                    nb.copyMemory(from: buf, byteCount: used)
                    buf.deallocate(); buf = nb; cap = bigger
                }
                var outb = ZSTD_outBuffer(dst: buf + used, size: chunk, pos: 0)
                let r = ZSTD_decompressStream(ds, &outb, &inb)
                if ZSTD_isError(r) != 0 { ok = false; return }
                var got = outb.pos
                produced += UInt64(got)
                if base < skip {
                    // Still inside the part already read: drop it, keep only what lies past it.
                    let drop = Int(min(UInt64(got), skip - base))
                    if drop < got { memmove(buf, buf + drop, got - drop) }
                    base += UInt64(drop); got -= drop
                }
                used += got
                autoreleasepool {
                    var s = 0
                    while !stop, scan < used, let q = memchr(buf + scan, 0x0A, used - scan) {
                        let e = UnsafeRawPointer(buf).distance(to: UnsafeRawPointer(q))
                        if !each(buf, s, e) { stop = true }
                        s = e + 1; scan = s
                    }
                    if !stop {
                        if s > 0 { memmove(buf, buf + s, used - s); used -= s; base += UInt64(s) }
                        scan = used
                    } else { base += UInt64(s); used = 0 }
                }
                if stop { return }
                if inb.pos == inb.size && outb.pos < outb.size {
                    if r != 0 { ok = false }
                    break
                }
            }
        }
        if stop { return (ok, base) }
        if ok, used > 0 { _ = each(buf, 0, used); base += UInt64(used) }
        return (ok, base < skip ? produced : base)
        #else
        return (false, 0)
        #endif
    }
}
