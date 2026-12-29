import Foundation
import SwiftUI
import Charts
import Darwin

// MARK: - Allowance · how much was used
//
// Reads Claude Code's own session records (~/.claude/projects/**/*.jsonl) and the board's task cards. For the
// Allowance page it also reads Codex's session records and thread names under ~/.codex, the one usage key
// (cachedUsageUtilization) in each account's .claude.json, what bin/board-statusline wrote, and the Grok app's usage
// cache; CodexUsage.swift, ClaudeQuota.swift and GrokQuota.swift say what each of those reads.
// It never opens a credential file or the Keychain.
//
// Counting rules:
// - One reply is written as several lines sharing message.id. A repeat line can carry a larger output count
//   than an earlier line of the same reply (it was still being written). So a reply counts once, with the largest
//   number any of its lines carries, field by field.
// - A reply can also appear in a second record file (resuming or forking a session copies its history).
//   A reply counts once on the whole machine, in whichever file was created first.
// - A stretch of replies is credited to the kind of file the next edit in the same record lands in: product code,
//   docs and records, rules and config, or temp files. Whatever follows the last edit is `UsageCat.none`.
// - A session belongs to: the project on its task card, when that is a repo name > the repo it was started in
//   > the repo it edited most > what the card says anyway > `未归属` (unassigned). Subagent records count toward their parent.
//   A folder in no repo counts as its first-level folder under the projects folder (Paths.dev).
//   (Cards are typed by the AI and may name a worktree, or the folder above all repos. Taken literally, those
//   split one project's numbers across names nobody can click.)

enum UsageCat: Int, CaseIterable, Identifiable, Codable {
    case code, docs, rules, temp, none
    var id: Int { rawValue }
    var label: String { [L("产品代码"), L("文档与记录"), L("规则与配置"), L("临时文件"), L("没改文件")][rawValue] }
    var hint: String {
        [L("项目里的代码、测试、配置"), L("说明文档、对话记录、进度和任务卡"), L("AI 规则、技能、钩子、设置"), L("临时目录里的脚本和草稿"),
         L("讨论、调研、等你回话，之后没有再改文件")][rawValue]
    }
    /// Stack order bottom-up is code, docs, rules, temp, none. Blue for the work that ships, a grey for records (close
    /// to the one of Process & records elsewhere in the app), aqua and yellow for the two side channels, a darker grey
    /// for talk with no edit after it. The three hues stay apart for people with the common kinds of colour blindness;
    /// blue and violet do not, so violet is not used.
    var color: Color {
        switch self {
        case .code: return .hex(0x338ced)
        case .docs: return .hex(0x7d7871)
        case .rules: return .hex(0x00a888)
        case .temp: return .hex(0xd28e05)
        case .none: return .hex(0x46433f)
        }
    }

    static func of(path p: String) -> UsageCat {
        if p.hasPrefix("/private/tmp/") || p.hasPrefix("/tmp/") || p.hasPrefix("/private/var/folders/")
            || p.hasPrefix("/var/folders/") { return .temp }
        let name = (p as NSString).lastPathComponent
        let home = Paths.home
        if name == "CLAUDE.md" || name == "AGENTS.md" || p.hasPrefix(home + "/.claude/") || Paths.profiles.map({ p.hasPrefix($0 + "/") }) == true
            || p.hasPrefix(home + "/.codex/") || (p.contains("/.claude/") && !p.contains("/.claude/worktrees/"))
            || UsageScanner.ruleRepos.contains(where: { p.hasPrefix(Paths.dev + "/" + $0 + "/") }) { return .rules }
        let ext = (name as NSString).pathExtension.lowercased()
        if ["md", "markdown", "mdx", "txt", "rst", "adoc"].contains(ext) || p.contains("/docs/")
            || p.hasPrefix(Paths.live + "/") { return .docs }
        return .code
    }
}

struct Tok: Codable, Equatable {
    var i = 0, c = 0, r = 0, o = 0      // input, cache creation, cache read, output
    var total: Int { i + c + r + o }
    var fresh: Int { i + c }
    var isZero: Bool { i == 0 && c == 0 && r == 0 && o == 0 }
    static func + (a: Tok, b: Tok) -> Tok { Tok(i: a.i + b.i, c: a.c + b.c, r: a.r + b.r, o: a.o + b.o) }
    static func - (a: Tok, b: Tok) -> Tok { Tok(i: a.i - b.i, c: a.c - b.c, r: a.r - b.r, o: a.o - b.o) }
    static func += (a: inout Tok, b: Tok) { a = a + b }
    func maxed(_ b: Tok) -> Tok { Tok(i: max(i, b.i), c: max(c, b.c), r: max(r, b.r), o: max(o, b.o)) }
}

struct DayUse: Codable, Equatable {
    var cat: [Tok] = Array(repeating: Tok(), count: UsageCat.allCases.count)
    var replies = 0
    /// The same tokens again, by the model that wrote each reply (the id Claude Code writes, "" when a line names none).
    /// Every reply lands in exactly one model, so these add up to `total` just as `cat` does.
    var models: [String: Tok] = [:]
    var total: Int { cat.reduce(0) { $0 + $1.total } }
    var tok: Tok { cat.reduce(Tok(), +) }
    static func + (a: DayUse, b: DayUse) -> DayUse {
        var m = a.models
        for (k, v) in b.models { m[k, default: Tok()] += v }
        return DayUse(cat: zip(a.cat, b.cat).map { $0 + $1 }, replies: a.replies + b.replies, models: m)
    }
}

/// Where one reply was counted, so a later line of the same reply can add its difference to the same place.
struct Placed: Codable {
    var t: Tok
    var day: String
    var cat: Int
    var foreign: Bool       // already counted in another record file: repeats here are skipped too
    var model = ""
    var minute = 0          // the minute (since 1970) its tokens went into `UsageState.recent`; 0 when they did not
}

/// What one record file has contributed so far, and how far it has been read.
struct FileUse: Codable {
    var size: UInt64 = 0
    var ino: UInt64
    /// Set when the record shrank or was replaced, and so is read again from its start: the time of the newest reply or
    /// edit counted before that. What its lines up to then say was counted already.
    var known: Double?
    var sid: String
    var sub: Bool
    var cwd: String?
    var ask: String?
    var askLines = 0
    var replies = 0
    var last: Double?
    var lastReply: Double?                          // the newest reply's time, for the minutes between two replies
    var lastEdit: Double?                           // the newest edit's time
    var days: [String: DayUse] = [:]
    var writes: [String: Int] = [:]                 // project → edits (temp files left out)
    var pendingDays: [String] = []                  // days holding `.none` tokens since the last edit
    var tailIds: [UInt64] = []                      // the last replies, in order …
    var tailPlaced: [Placed] = []                   // … and where each was counted
}

struct UsageState: Codable {
    /// Raise it when a counting or sorting rule changes for records already counted, or the cache changes shape so that
    /// one on disk no longer reads. A recount only finds the records still on disk, and Claude Code deletes old ones, so
    /// the counts are redone only then. An optional key that only steers how a record is read later needs no new number:
    /// the counts already kept stay right.
    static let current = 9
    /// The version before, whose counts follow the same rules: with no usable cache of its own, this version counts on from
    /// that one. It is only read, so a build of that version finds it as it left it.
    static let takesOver = 8
    var version = UsageState.current
    var stamp = UUID().uuidString
    var files: [String: FileUse] = [:]
    /// Per day, the minutes of the day (1440 bits in 23 words) in which some conversation was replying: the minute of
    /// each reply, and every minute between two replies of one record file at most `UsageScanner.workGap` apart.
    /// Conversations working at once share their minutes, so a minute counts once however many were at work.
    var active: [String: [UInt64]] = [:]
    /// Per conversation, its tokens by minute (minutes since 1970), over the last `UsageScanner.recentMinutes`.
    var recent: [String: [Int: Tok]] = [:]
}

// MARK: - Snapshot handed to the UI

struct SessionUse: Identifiable {
    let id: String
    var project: String
    var rule: String            // `任务卡` / `工作目录` / `改动最多` / `未归属` (task card / working folder / most edits / unassigned)
    /// The project and the rule of a session the board could not put anywhere. Pages compare with this, never with
    /// the word they show for it.
    static let unassigned = "未归属"  // not UI text: a constant for comparing; pages show it in the current language
    /// The project name of the board's own data folder (task cards, findings, caches), when that folder is inside the
    /// projects folder. It is not the WayLook repo, so it has a name of its own; usage groups and the cache go by it.
    static let dataFolder = "WayLook 数据"  // not UI text: a key used as the project name; pages show it through shown()
    /// A project name for the page: the board's own words when the session could not be put anywhere, worked in
    /// Codex's scratch folder, or in the board's own data folder. Those names stay Chinese as keys (grouping and the
    /// cache use them); only what the page shows follows the language. Every other name is shown as it is.
    static func shown(_ project: String) -> String {
        switch project {
        case unassigned: return L("未归属")
        case dataFolder: return L("WayLook 数据")
        case "Codex 工作文件夹": return L("Codex 工作文件夹")  // not UI text: the left side is a key used as the project name
        default: return project
        }
    }
    /// `rule` in the words the Allowance page uses under the project. `rule` itself stays the stored code, the same in
    /// every language.
    var ruleText: String {
        switch rule {
        case "任务卡": return L("按任务卡")  // not UI text: code for how the session was assigned
        case "工作目录": return L("按工作目录")  // not UI text: code for how the session was assigned
        case "改动最多": return L("按改动最多")  // not UI text: code for how the session was assigned
        default: return L("按无从判断")
        }
    }
    /// The rule alone, for the line saying how the project was assigned.
    var ruleWord: String {
        switch rule {
        case "任务卡": return L("任务卡")  // not UI text: code for how the session was assigned
        case "工作目录": return L("工作目录")  // not UI text: code for how the session was assigned
        case "改动最多": return L("改动最多")  // not UI text: code for how the session was assigned
        default: return L("无从判断")
        }
    }
    var title: String?
    var cardProject: String?    // what the task card said, when it was not used because it is not a repo name
    var days: [String: DayUse] = [:]
    var subagents = 0
    var replies = 0
    var last: Date?

    func use(in keys: Set<String>) -> DayUse { days.reduce(DayUse()) { keys.contains($1.key) ? $0 + $1.value : $0 } }
}

struct UsageSnapshot {
    let sessions: [SessionUse]
    /// Conversations' records in which the AI answered and no answer could be read (`UsageScanner.answersUnread`).
    /// Any count here is a warning: the record format may have changed.
    let unrecognized: Int
    let at: Date
    let files: Int
    let bytes: UInt64
    /// Per day, the minutes some conversation was replying in (see `UsageState.active`).
    let active: [String: [UInt64]]
    /// Per conversation, its tokens by minute over the last two hours (see `UsageState.recent`).
    let recent: [String: [Int: Tok]]
}

// MARK: - Scanner (runs on one background queue)

final class UsageScanner {
    /// Repositories in the projects folder that hold only rules for the AI (skills, agent definitions, shared
    /// instructions): an edit there counts as rules and configuration, not product code. None unless the user lists
    /// their folder names in the `ruleRepos` setting (no switch in Settings).
    static let ruleRepos = Paths.names(.ruleRepos)
    static let keepTail = 16
    /// Lines read between two autorelease drains. Path and JSON helpers hand back autoreleased objects, and a pass runs
    /// as one block on a background queue: without a drain they all stay until the pass ends, which for a first count is
    /// every record.
    static let linesPerPool = 2000
    /// How far into a record its first reply is looked for (`answersUnread`), in bytes: enough for what Claude Code writes
    /// before one, while a very long record in a format not known here is not read through again on every count.
    static let openingAtMost = 16 << 20
    /// How far back each conversation's tokens are kept by minute: the now card (UsageNowCard) shows the last hour of it.
    static let recentMinutes = 120
    /// Two replies of one record file at most this far apart: the AI was at work in every minute between them
    /// (running a tool, reading files). Further apart, only each reply's own minute counts.
    static let workGap: Double = 300

    let root: String
    let cacheDir: String?
    var state = UsageState()
    var seen = Set<UInt64>()
    /// The oldest minute a pass keeps in `state.recent`.
    private var floorMinute = 0
    /// The local day and minute of the day where the last quarter hour looked up starts (`local`).
    private var quarter = (n: -1, day: "", minute: 0)
    private var projectByDir: [String: String?] = [:]
    private var cardProject: [String: (mtime: Double, project: String?, title: String?)] = [:]
    /// Records that gave no tokens, by path: the size each was opened at and what `answersUnread` said. Opened again
    /// once it has been read further.
    private var looked: [String: (size: UInt64, unread: Bool)] = [:]

    init(root: String, cacheDir: String?, olderCacheDir: String? = nil) {
        self.root = root
        self.cacheDir = cacheDir
        if let cacheDir, load(cacheDir, version: UsageState.current) { return }
        if let olderCacheDir, load(olderCacheDir, version: UsageState.takesOver) { state.version = UsageState.current }
    }

    // MARK: cache

    private static func statePath(_ dir: String) -> String { dir + "/state.json" }
    private static func seenPath(_ dir: String) -> String { dir + "/seen.bin" }

    /// Takes up the counts kept in a cache folder; false, and nothing taken, when it holds none of that version.
    private func load(_ dir: String, version: Int) -> Bool {
        guard let d = FileManager.default.contents(atPath: Self.statePath(dir)),
              let st = try? JSONDecoder().decode(UsageState.self, from: d), st.version == version,
              let b = FileManager.default.contents(atPath: Self.seenPath(dir)), b.count >= 36,
              String(data: b.prefix(36), encoding: .utf8) == st.stamp else { return false }
        let n = (b.count - 36) / 8
        var s = Set<UInt64>(minimumCapacity: n)
        b.withUnsafeBytes { raw in
            for k in 0..<n { s.insert(raw.loadUnaligned(fromByteOffset: 36 + k * 8, as: UInt64.self)) }
        }
        state = st; seen = s
        return true
    }

    /// The two files are written together under one stamp; when they do not match on load, the cache is not used.
    func save() {
        guard let dir = cacheDir else { return }
        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        state.stamp = UUID().uuidString
        guard let js = try? JSONEncoder().encode(state) else { return }
        var b = Data(state.stamp.utf8)
        b.reserveCapacity(36 + seen.count * 8)
        for h in seen { withUnsafeBytes(of: h) { b.append(contentsOf: $0) } }
        try? b.write(to: URL(fileURLWithPath: Self.seenPath(dir)), options: .atomic)
        try? js.write(to: URL(fileURLWithPath: Self.statePath(dir)), options: .atomic)
    }

    // MARK: listing

    struct Rec { let path: String; let sid: String; let sub: Bool; let size: UInt64; let ino: UInt64; let born: Double }

    func list() -> [Rec] {
        let fm = FileManager.default
        var out: [Rec] = []
        func add(_ p: String, sid: String, sub: Bool) {
            var st = stat()
            guard stat(p, &st) == 0 else { return }
            out.append(Rec(path: p, sid: sid, sub: sub, size: UInt64(st.st_size), ino: UInt64(st.st_ino),
                           born: Double(st.st_birthtimespec.tv_sec) + Double(st.st_birthtimespec.tv_nsec) / 1e9))
        }
        for d in ((try? fm.contentsOfDirectory(atPath: root)) ?? []).sorted() {
            let dp = root + "/" + d
            for f in ((try? fm.contentsOfDirectory(atPath: dp)) ?? []).sorted() {
                if f.hasSuffix(".jsonl") { add(dp + "/" + f, sid: String(f.dropLast(6)), sub: false); continue }
                let sd = dp + "/" + f + "/subagents"
                for s in ((try? fm.contentsOfDirectory(atPath: sd)) ?? []).sorted() where s.hasSuffix(".jsonl") {
                    add(sd + "/" + s, sid: f, sub: true)
                }
            }
        }
        return out
    }

    // MARK: one pass

    struct Pass { var files = 0; var bytes: UInt64 = 0; var read: UInt64 = 0; var changed = false }

    /// Reads whatever is new in every record file.
    @discardableResult
    func pass(progress: (Int, Int) -> Void) -> Pass {
        var recs = list()
        // A file that shrank or was replaced is read again from its start. What it has counted stays, the replies it no
        // longer holds included, and only what is new in it is added.
        for r in recs {
            guard var f = state.files[r.path], f.ino != r.ino || r.size < f.size else { continue }
            f.ino = r.ino; f.size = 0; f.known = [f.lastReply, f.lastEdit].compactMap { $0 }.max()
            state.files[r.path] = f
        }
        // Oldest file first, so a copied reply is credited to the record it was first written in.
        recs.sort { $0.born != $1.born ? $0.born < $1.born : $0.path < $1.path }
        floorMinute = Int(Date().timeIntervalSince1970 / 60) - Self.recentMinutes
        var p = Pass()
        let todo = recs.filter { (state.files[$0.path]?.size ?? 0) < $0.size }
        for r in recs { p.files += 1; p.bytes += r.size }
        for (k, r) in todo.enumerated() {
            var f = state.files[r.path] ?? FileUse(ino: r.ino, sid: r.sid, sub: r.sub)
            autoreleasepool { p.read += read(r.path, into: &f, upTo: r.size) }   // the file's mapping goes with it
            state.files[r.path] = f
            p.changed = true
            if k % 25 == 0 { progress(k, todo.count) }
        }
        // Minutes older than the last two hours are let go, whether or not their record was read this time.
        for sid in Array(state.recent.keys) {
            guard let m = state.recent[sid], m.keys.contains(where: { $0 < floorMinute }) else { continue }
            let kept = m.filter { $0.key >= floorMinute }
            state.recent[sid] = kept.isEmpty ? nil : kept
        }
        return p
    }

    /// A record file, mapped rather than read into memory.
    private static func record(_ path: String) -> Data? { try? Data(contentsOf: URL(fileURLWithPath: path), options: .alwaysMapped) }

    private func read(_ path: String, into f: inout FileUse, upTo size: UInt64) -> UInt64 {
        guard let data = Self.record(path) else { return 0 }
        let end = min(Int(size), data.count)
        let start = Int(f.size)
        guard end > start else { return 0 }
        var placed: [UInt64: Placed] = [:]
        for (h, pl) in zip(f.tailIds, f.tailPlaced) { placed[h] = pl }
        var order = f.tailIds
        var pendingIds: [UInt64] = f.tailIds.enumerated().compactMap { f.tailPlaced[$0.offset].cat == UsageCat.none.rawValue && !f.tailPlaced[$0.offset].foreign ? $0.element : nil }
        var consumed = start
        data.withUnsafeBytes { (raw: UnsafeRawBufferPointer) in
            guard let base = raw.baseAddress else { return }
            var s = start, more = true
            while more, s < end {
                autoreleasepool {
                    var n = 0
                    while n < Self.linesPerPool, s < end {
                        guard let q = memchr(base + s, 0x0A, end - s) else { more = false; return }
                        let e = base.distance(to: UnsafeRawPointer(q))
                        line(base, s, e, &f, &placed, &order, &pendingIds)
                        s = e + 1; n += 1
                    }
                }
            }
            consumed = s
        }
        f.size = UInt64(consumed)
        let keep = order.suffix(Self.keepTail)
        f.tailIds = Array(keep)
        f.tailPlaced = keep.compactMap { placed[$0] }
        return UInt64(consumed - start)
    }

    /// Whether the AI answered in this record and its answers cannot be read: the first reply holds no token counts under
    /// the names known here, or there is no reply line at all, only what comes of one (a tool's result, a token count).
    /// A conversation closed before its first reply has none of these, however much was written when it opened. Only the
    /// opening is looked through, up to the first reply.
    private func answersUnread(_ path: String, upTo size: UInt64) -> Bool {
        guard let data = Self.record(path) else { return false }
        let end = min(Int(size), data.count, Self.openingAtMost)
        return data.withUnsafeBytes { (raw: UnsafeRawBufferPointer) in
            guard let b = raw.baseAddress else { return false }
            var s = 0, answered = false
            while s < end, let q = memchr(b + s, 0x0A, end - s) {
                let e = b.distance(to: UnsafeRawPointer(q))
                let (isReply, mid) = Self.replyLine(b, s, e)
                if isReply {
                    guard let u = Pat.usage.find(b, mid ?? s, e), let (_, after) = Self.usage(b, u + Pat.usage.count, e) else { return true }
                    return Pat.outputTokens.find(b, u, after) == nil
                }
                if !answered { answered = Pat.toolUseResult.find(b, s, min(e, s + 65536)) != nil || Pat.outputTokens.find(b, s, e) != nil }
                s = e + 1
            }
            return answered
        }
    }

    // MARK: one line

    /// Whether a line is a reply, and where its message id starts. "type":"assistant" sits near the end of a reply line,
    /// so the tail is searched first; the whole line is searched when a reply id is near the start but the tail did not
    /// match.
    private static func replyLine(_ b: UnsafeRawPointer, _ s: Int, _ e: Int) -> (isReply: Bool, mid: Int?) {
        let tailFrom = max(s, e - 8192)
        let mid = Pat.msgId.find(b, s, min(e, s + 4096))
        if Pat.assistant.find(b, tailFrom, e) != nil { return (true, mid) }
        return (mid != nil && tailFrom > s && Pat.assistant.find(b, s, e) != nil, mid)
    }

    private func line(_ b: UnsafeRawPointer, _ s: Int, _ e: Int, _ f: inout FileUse,
                      _ placed: inout [UInt64: Placed], _ order: inout [UInt64], _ pendingIds: inout [UInt64]) {
        guard e - s > 16 else { return }
        if f.cwd == nil, let k = Pat.cwd.find(b, s, min(e, s + 16384)) { f.cwd = Self.string(b, k + Pat.cwd.count, e) }

        let (isReply, mid) = Self.replyLine(b, s, e)
        if isReply {
            if let u = Pat.usage.find(b, mid ?? s, e) { reply(b, s, e, u, mid, &f, &placed, &order, &pendingIds) }
            return
        }

        // An edit: "toolUseResult" sits near the start of an edit line.
        if let j = Pat.toolUseResult.find(b, s, min(e, s + 65536)) {
            let v = j + Pat.toolUseResult.count
            var pathAt: Int?
            if Pat.createFP.at(b, v, e) { pathAt = v + Pat.createFP.count }
            else if Pat.updateFP.at(b, v, e) { pathAt = v + Pat.updateFP.count }
            else if Pat.editFP.at(b, v, e), Pat.structuredPatch.find(b, v, e) != nil { pathAt = v + Pat.editFP.count }
            guard let a = pathAt, let path = Self.string(b, a, e), !path.isEmpty else { return }
            let ts = Self.time(b, s, e)
            // In a record read again, an edit can only be told by its time; one without a time is taken as counted before.
            if let k = f.known, (ts ?? k) <= k { return }
            if let ts { f.lastEdit = max(f.lastEdit ?? ts, ts) }
            edit(path, &f, &placed, &pendingIds)
            return
        }

        // The user's first words, as the session's name when it has no task card.
        if !f.sub, f.ask == nil, f.askLines < 80, e - s < 400_000 {
            f.askLines += 1
            if let o = try? JSONSerialization.jsonObject(with: Data(bytes: b + s, count: e - s)) as? [String: Any],
               let t = AppModel.ownerText(o), !t.isEmpty {
                f.ask = String(t.split(separator: "\n").first ?? "").trimmingCharacters(in: .whitespaces).prefix(80).description
            }
        }
    }

    private func reply(_ b: UnsafeRawPointer, _ s: Int, _ e: Int, _ u: Int, _ mid: Int?, _ f: inout FileUse,
                       _ placed: inout [UInt64: Placed], _ order: inout [UInt64], _ pendingIds: inout [UInt64]) {
        guard let (t, uEnd) = Self.usage(b, u + Pat.usage.count, e) else { return }
        let h: UInt64? = mid.map { Self.fnv(b, $0 + 6, e) }      // hash of msg_…
        if let h, var pl = placed[h] {
            if pl.foreign { return }
            let m = pl.t.maxed(t), d = m - pl.t
            if !d.isZero {
                f.days[pl.day, default: DayUse()].cat[pl.cat] += d
                f.days[pl.day, default: DayUse()].models[pl.model, default: Tok()] += d
                if pl.minute > 0, pl.minute >= floorMinute { state.recent[f.sid, default: [:]][pl.minute, default: Tok()] += d }
                pl.t = m; placed[h] = pl
            }
            return
        }
        if let h, seen.contains(h) {
            // In a record read again these are its own earlier replies, which would push the last ones out of the tail.
            if f.known == nil { placed[h] = Placed(t: t, day: "", cat: 0, foreign: true); order.append(h) }
            return
        }
        // The message object opens near the start of a reply line, so the line's own
        // timestamp is the first one after the usage object.
        let ts = Self.time(b, uEnd, e) ?? Self.time(b, s, e)
        // A reply with an id was looked up above; one without can only be told by its time.
        if h == nil, let k = f.known, (ts ?? k) <= k { return }
        let day = ts.map(Self.dayKey) ?? "unknown"
        let model = Self.model(b, s, e, mid)
        f.days[day, default: DayUse()].cat[UsageCat.none.rawValue] += t
        f.days[day, default: DayUse()].models[model, default: Tok()] += t
        f.days[day, default: DayUse()].replies += 1
        if !f.pendingDays.contains(day) { f.pendingDays.append(day) }
        f.replies += 1
        var minute = 0
        if let ts {
            f.last = max(f.last ?? ts, ts)
            mark(ts, after: f.lastReply)
            if f.lastReply.map({ ts > $0 }) ?? true { f.lastReply = ts }
            let mi = Int(ts / 60)
            if mi >= floorMinute { state.recent[f.sid, default: [:]][mi, default: Tok()] += t; minute = mi }
        }
        if let h {
            seen.insert(h)
            placed[h] = Placed(t: t, day: day, cat: UsageCat.none.rawValue, foreign: false, model: model, minute: minute)
            order.append(h); pendingIds.append(h)
        }
    }

    /// Marks a reply's minute in `state.active`, and the minutes since the same file's previous reply when that came at
    /// most `workGap` before it.
    private func mark(_ ts: Double, after last: Double?) {
        let to = Int(ts / 60)
        var from = to
        if let l = last, ts > l, ts - l <= Self.workGap { from = Int(l / 60) }
        for m in from...to {
            let (day, i) = local(m)
            state.active[day, default: Array(repeating: 0, count: 23)][i >> 6] |= UInt64(1) << UInt64(i & 63)
        }
    }

    /// The local day and minute of the day of a minute since 1970. Every time zone is a whole number of quarter hours
    /// away from UTC and changes its clock only on a quarter hour, so a quarter hour of UTC is one unbroken stretch of
    /// one local day; the last quarter hour looked up is kept, since replies come in order.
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

    private func edit(_ path: String, _ f: inout FileUse, _ placed: inout [UInt64: Placed], _ pendingIds: inout [UInt64]) {
        let c = UsageCat.of(path: path)
        if c != .temp, let p = project(ofPath: path) { f.writes[p, default: 0] += 1 }
        let none = UsageCat.none.rawValue
        for d in f.pendingDays {
            guard var u = f.days[d] else { continue }
            u.cat[c.rawValue] += u.cat[none]; u.cat[none] = Tok(); f.days[d] = u
        }
        f.pendingDays = []
        for h in pendingIds { placed[h]?.cat = c.rawValue }
        pendingIds = []
    }

    // MARK: projects

    /// The repo a path belongs to, named the way the board names repos (a worktree counts as its main repo).
    func project(ofPath p: String) -> String? {
        let dev = Paths.dev
        guard p.hasPrefix(dev + "/") else { return nil }
        if Paths.inData(p) { return SessionUse.dataFolder }
        var d = p
        var walked: [String] = []
        var found: String??
        while d.hasPrefix(dev + "/") {
            if let hit = projectByDir[d] { found = .some(hit); break }
            walked.append(d)
            var isDir: ObjCBool = false
            if FileManager.default.fileExists(atPath: d + "/.git", isDirectory: &isDir) {
                found = .some(isDir.boolValue ? (d as NSString).lastPathComponent : Self.worktreeRepo(d))
                break
            }
            d = (d as NSString).deletingLastPathComponent
        }
        let first = p.dropFirst(dev.count + 1).split(separator: "/").first.map(String.init)
        let name: String? = (found ?? nil) ?? first
        for w in walked { projectByDir[w] = name }
        return name
    }

    private static func worktreeRepo(_ dir: String) -> String {
        guard let s = try? String(contentsOfFile: dir + "/.git", encoding: .utf8),
              let r = s.range(of: "gitdir:") else { return (dir as NSString).lastPathComponent }
        let gd = s[r.upperBound...].trimmingCharacters(in: .whitespacesAndNewlines)
        if let k = gd.range(of: "/.git/") { return (String(gd[..<k.lowerBound]) as NSString).lastPathComponent }
        return (dir as NSString).lastPathComponent
    }

    /// Repo names as the board names them: every folder directly under the projects folder that has .git, plus the
    /// board's own data folder (`SessionUse.dataFolder`).
    private func knownRepos() -> [String] {
        var out = [SessionUse.dataFolder]
        for d in (try? FileManager.default.contentsOfDirectory(atPath: Paths.dev)) ?? [] where !d.hasPrefix(".") {
            if FileManager.default.fileExists(atPath: Paths.dev + "/" + d + "/.git"), let n = project(ofPath: Paths.dev + "/" + d + "/x") { out.append(n) }
        }
        return out
    }

    private func card(_ sid: String) -> (project: String?, title: String?) {
        let p = Paths.live + "/" + sid + ".json"
        var st = stat()
        guard stat(p, &st) == 0 else { return (nil, nil) }
        let mt = Double(st.st_mtimespec.tv_sec)
        if let c = cardProject[sid], c.mtime == mt { return (c.project, c.title) }
        var out: (String?, String?) = (nil, nil)
        if let d = FileManager.default.contents(atPath: p), let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any] {
            out = ((o["project"] as? String).flatMap { $0.isEmpty ? nil : $0 }, o["title"] as? String)
        }
        cardProject[sid] = (mt, out.0, out.1)
        return out
    }

    // MARK: snapshot

    func snapshot(_ p: Pass) -> UsageSnapshot {
        var bySid: [String: SessionUse] = [:]
        var writes: [String: [String: Int]] = [:]
        var cwd: [String: String] = [:]
        var ask: [String: String] = [:]
        for (_, f) in state.files {
            var s = bySid[f.sid] ?? SessionUse(id: f.sid, project: SessionUse.unassigned, rule: SessionUse.unassigned)
            for (d, u) in f.days { s.days[d] = (s.days[d] ?? DayUse()) + u }
            if f.sub { s.subagents += 1 } else {
                if let c = f.cwd { cwd[f.sid] = c }
                if let a = f.ask { ask[f.sid] = a }
            }
            s.replies += f.replies
            if let z = f.last { s.last = max(s.last ?? Date(timeIntervalSince1970: z), Date(timeIntervalSince1970: z)) }
            for (k, v) in f.writes { writes[f.sid, default: [:]][k, default: 0] += v }
            bySid[f.sid] = s
        }
        let repos = knownRepos()
        for (sid, var s) in bySid {
            let c = card(sid)
            s.title = c.title ?? ask[sid]
            let cardRepo = c.project.flatMap { p in repos.first { $0.caseInsensitiveCompare(p) == .orderedSame } }
            // not UI text: the four below are stored codes for how the session was assigned, the same in every language; pages show them in the current language through SessionUse.ruleText
            if let p = cardRepo { s.project = p; s.rule = "任务卡" }  // not UI text: same as above
            else if let w = cwd[sid], w != Paths.dev, let p = project(ofPath: w) { s.project = p; s.rule = "工作目录" }  // not UI text: same as above
            else if let best = writes[sid]?.max(by: { $0.value != $1.value ? $0.value < $1.value : $0.key > $1.key }) {
                s.project = best.key; s.rule = "改动最多"  // not UI text: same as above
            }
            else if let p = c.project { s.project = p; s.rule = "任务卡" }  // not UI text: same as above
            if cardRepo == nil, let p = c.project, s.project != p { s.cardProject = p }
            bySid[sid] = s
        }
        // Only a record that gave no tokens at all is opened again to see why.
        let odd = state.files.filter { path, f in
            guard !f.sub, f.days.values.allSatisfy({ $0.total == 0 }) else { return false }
            if let l = looked[path], l.size == f.size { return l.unread }
            let unread = autoreleasepool { answersUnread(path, upTo: f.size) }
            looked[path] = (f.size, unread)
            return unread
        }.count
        return UsageSnapshot(sessions: Array(bySid.values), unrecognized: odd, at: Date(), files: p.files, bytes: p.bytes,
                             active: state.active, recent: state.recent)
    }

    // MARK: byte helpers

    struct Pat {
        let b: [UInt8]
        let a: Int                    // index of the rarest byte: memchr jumps to it, then the whole pattern is compared
        var count: Int { b.count }
        init(_ s: String, anchor: Character) { b = Array(s.utf8); a = b.firstIndex(of: anchor.asciiValue!)! }
        func find(_ base: UnsafeRawPointer, _ s: Int, _ e: Int) -> Int? {
            guard e - s >= b.count else { return nil }
            var i = s + a
            let last = e - b.count + a           // last position the anchor byte can sit at
            let c = Int32(b[a])
            while i <= last {
                guard let q = memchr(base + i, c, last - i + 1) else { return nil }
                let at = base.distance(to: UnsafeRawPointer(q)) - a
                if b.withUnsafeBytes({ memcmp(base + at, $0.baseAddress!, b.count) }) == 0 { return at }
                i = at + a + 1
            }
            return nil
        }
        func at(_ base: UnsafeRawPointer, _ i: Int, _ e: Int) -> Bool {
            e - i >= b.count && b.withUnsafeBytes { memcmp(base + i, $0.baseAddress!, b.count) } == 0
        }
        static let cwd = Pat("\"cwd\":\"", anchor: "w")
        static let msgId = Pat("\"id\":\"msg_", anchor: "_")
        static let assistant = Pat("\"type\":\"assistant\"", anchor: "y")
        static let usage = Pat("\"usage\":", anchor: "g")
        static let outputTokens = Pat("\"output_tokens\":", anchor: "k")
        static let timestamp = Pat("\"timestamp\":\"", anchor: "p")
        static let toolUseResult = Pat("\"toolUseResult\":", anchor: "R")
        static let model = Pat("\"model\":\"", anchor: "d")
        static let createFP = Pat("{\"type\":\"create\",\"filePath\":\"", anchor: "P")
        static let updateFP = Pat("{\"type\":\"update\",\"filePath\":\"", anchor: "P")
        static let editFP = Pat("{\"filePath\":\"", anchor: "P")
        static let structuredPatch = Pat("\"structuredPatch\"", anchor: "P")
    }

    /// FNV-1a over the id's bytes, from `msg_` up to the closing quote. Stable across runs, unlike Hasher.
    static func fnv(_ b: UnsafeRawPointer, _ s: Int, _ e: Int) -> UInt64 {
        var h: UInt64 = 0xcbf29ce484222325
        var i = s
        while i < e {
            let c = b.load(fromByteOffset: i, as: UInt8.self)
            if c == 0x22 { break }
            h ^= UInt64(c); h = h &* 0x100000001b3
            i += 1
        }
        return h
    }

    /// The model that wrote a reply. Claude Code writes the message object as {"model":"…","id":"msg_…",…}, so the
    /// model sits just before the reply's id; only that stretch is searched, never the reply's content (a tool call
    /// in the content can carry a "model" key of its own). "" when the line names none.
    static func model(_ b: UnsafeRawPointer, _ s: Int, _ e: Int, _ mid: Int?) -> String {
        let from = mid.map { max(s, $0 - 512) } ?? s
        let to = mid ?? min(e, s + 4096)
        guard let k = Pat.model.find(b, from, to) else { return "" }
        return string(b, k + Pat.model.count, e) ?? ""
    }

    /// A JSON string value starting right after its opening quote.
    static func string(_ b: UnsafeRawPointer, _ s: Int, _ e: Int) -> String? {
        var i = s, escaped = false
        while i < e {
            let c = b.load(fromByteOffset: i, as: UInt8.self)
            if c == 0x5C { escaped = true; i += 2; continue }
            if c == 0x22 { break }
            i += 1
        }
        guard i < e else { return nil }
        let raw = Data(bytes: b + s, count: i - s)
        if !escaped { return String(data: raw, encoding: .utf8) }
        var q = Data([0x22]); q.append(raw); q.append(0x22)
        return (try? JSONSerialization.jsonObject(with: q, options: .fragmentsAllowed)) as? String
    }

    /// The usage object right after `"usage":` — the braces are matched (strings respected) and only that slice is parsed.
    static func usage(_ b: UnsafeRawPointer, _ s: Int, _ e: Int) -> (Tok, Int)? {
        var i = s
        while i < e, b.load(fromByteOffset: i, as: UInt8.self) != 0x7B { i += 1 }
        guard i < e else { return nil }
        var depth = 0, inStr = false, j = i
        while j < e {
            let c = b.load(fromByteOffset: j, as: UInt8.self)
            if inStr { if c == 0x5C { j += 2; continue }; if c == 0x22 { inStr = false } }
            else if c == 0x22 { inStr = true }
            else if c == 0x7B { depth += 1 }
            else if c == 0x7D { depth -= 1; if depth == 0 { break } }
            j += 1
        }
        guard j < e, let o = try? JSONSerialization.jsonObject(with: Data(bytes: b + i, count: j - i + 1)) as? [String: Any] else { return nil }
        func n(_ k: String) -> Int { (o[k] as? NSNumber)?.intValue ?? 0 }
        return (Tok(i: n("input_tokens"), c: n("cache_creation_input_tokens"), r: n("cache_read_input_tokens"), o: n("output_tokens")), j + 1)
    }

    /// "timestamp":"YYYY-MM-DDThh:mm:ss.sssZ" → seconds since 1970 (UTC).
    static func time(_ b: UnsafeRawPointer, _ s: Int, _ e: Int) -> Double? {
        guard let k = Pat.timestamp.find(b, s, e) else { return nil }
        let v = k + Pat.timestamp.count
        guard e - v >= 19 else { return nil }
        func num(_ at: Int, _ len: Int) -> Int32? {
            var x: Int32 = 0
            for i in 0..<len {
                let c = b.load(fromByteOffset: v + at + i, as: UInt8.self)
                guard c >= 0x30, c <= 0x39 else { return nil }
                x = x * 10 + Int32(c - 0x30)
            }
            return x
        }
        guard let y = num(0, 4), let mo = num(5, 2), let d = num(8, 2), let h = num(11, 2), let mi = num(14, 2), let se = num(17, 2) else { return nil }
        var t = tm()
        t.tm_year = y - 1900; t.tm_mon = mo - 1; t.tm_mday = d; t.tm_hour = h; t.tm_min = mi; t.tm_sec = se
        return Double(timegm(&t))
    }

    /// Local calendar day, "YYYY-MM-DD".
    static func dayKey(_ t: Double) -> String {
        var tt = time_t(t), lt = tm()
        localtime_r(&tt, &lt)
        return String(format: "%04d-%02d-%02d", Int(lt.tm_year) + 1900, Int(lt.tm_mon) + 1, Int(lt.tm_mday))
    }
}

// MARK: - Store the UI reads

@Observable final class UsageStore {
    static let shared = UsageStore()

    var snap: UsageSnapshot?
    /// When the records were last looked at. Only the line saying when the counts are from reads it, so a look that
    /// found nothing new changes those words and not the page.
    var checkedAt: Date?
    var progress: (done: Int, total: Int)?
    // Page state kept here so it survives switching pages.
    var range: UsageRange = .thisWeek
    var look: UsageLook = .detail
    var showTable = false
    /// What the day bars are split by: read at launch, written down the moment it changes, so the next launch opens the
    /// same way.
    var split = DaySplit.saved {
        didSet { if split != oldValue { UserDefaults.standard.set(split.rawValue, forKey: DaySplit.key) } }
    }
    var allSessions = false
    /// The Codex card: the newest rate limits Codex wrote, whether each window had reset at that look, and the name of
    /// the thread they came with. Set only when something on the card would read differently.
    var codex: CodexQuota?
    var codexReset: [Bool] = []
    var codexName: String?
    /// The Grok card: the weekly usage the Grok app last kept, whether the week had reset at that look, and whether
    /// the app counted the numbers out of date by then. Set only when something on the card would read differently.
    var grok: GrokQuota?
    var grokReset = false
    var grokStale = false
    /// The Claude card: per account, the newer of what /usage kept and what the status line brought, and whether its
    /// windows had reset at that look. Set only when something on the card would read differently.
    var claude: [ClaudeQuota] = []
    var claudeResets: [ClaudeQuota.Resets] = []
    /// Per account, the pace words as worked out at that look; nil where there is nothing to work it from.
    var claudePace: [String?] = []
    /// Whether a notification goes out as an account's week passes 80% and 95% (the switch on the Claude card).
    var claudeNotify = Notify.quotaOn
    /// Each account's earlier looks at its week, for the recent pace. Kept while the app runs, at most 64 each.
    @ObservationIgnored private var claudeSamples: [String: [ClaudeSample]] = [:]
    /// Codex's count, kept apart from Claude's: its own scanner, queue and cache (CodexUsage.swift). Only the Allowance
    /// page reads it; the menu bar panel and the dispatch window go on counting Claude alone.
    var codexUse: CodexUsageSnapshot?
    /// While the first count of Codex's whole history runs: sessions done and to do. Only `CodexCounting` reads it, so
    /// its steps redraw that line and not the page.
    var codexProgress: (done: Int, total: Int)?
    @ObservationIgnored private var codexScanner: CodexUsageScanner?
    /// Below Claude's queue, so the first count of Codex's history never holds up Claude's numbers or the quota cards.
    @ObservationIgnored private let codexQueue = DispatchQueue(label: "board.usage.codex", qos: .background)
    @ObservationIgnored private var codexRunning = false
    @ObservationIgnored private var codexSaved = Date.distantPast
    @ObservationIgnored private var heldCodexUse: CodexUsageSnapshot?
    /// Where each Claude conversation was opened (UsageSources.swift), for the day bars split by source. Looked up on
    /// Claude's queue after each count that read something, and put on the page with the numbers.
    var claudeSources: [String: ClaudeOrigin] = [:]
    @ObservationIgnored private var sources: ClaudeSources?
    @ObservationIgnored private var heldSources: [String: ClaudeOrigin]?

    @ObservationIgnored private var scanner: UsageScanner?
    @ObservationIgnored private let queue = DispatchQueue(label: "board.usage", qos: .utility)
    @ObservationIgnored private var running = false
    @ObservationIgnored private var timer: Timer?
    @ObservationIgnored private var lastSave = Date.distantPast
    /// The newest numbers not yet on the page, and when they were looked at: kept while no window can be seen.
    @ObservationIgnored private var held: UsageSnapshot?
    @ObservationIgnored private var lookedAt: Date?
    @ObservationIgnored private var heldCodex: (quota: CodexQuota, reset: [Bool], name: String?)?
    @ObservationIgnored private var heldGrok: (quota: GrokQuota, reset: Bool, stale: Bool)?
    @ObservationIgnored private var heldClaude: (quotas: [ClaudeQuota], resets: [ClaudeQuota.Resets], pace: [String?])?

    /// One folder per cache version (usage-<version>), so two builds with different cache versions can share one data folder
    /// without either overwriting the other's cache in a shape it cannot read. Folders of other cache versions are left
    /// as they are; only the one before is read (`UsageState.takesOver`).
    static let cacheDir = Paths.data + "/cache/usage-\(UsageState.current)"
    static let olderCacheDir = Paths.data + "/cache/usage-\(UsageState.takesOver)"
    /// Codex's cache, one folder per its own cache version, beside Claude's.
    static let codexCacheDir = Paths.data + "/cache/usage-codex-\(CodexUsageState.current)"

    func start() {
        guard timer == nil else { return }
        refresh()
        timer = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { [weak self] _ in self?.refresh() }
    }

    func refresh() {
        refreshCodex()
        guard !running else { return }
        running = true
        queue.async { [weak self] in
            guard let self else { return }
            let sc = self.scanner ?? UsageScanner(root: Paths.projects, cacheDir: Self.cacheDir, olderCacheDir: Self.olderCacheDir)
            self.scanner = sc
            let p = sc.pass { done, total in
                if total > 50 { DispatchQueue.main.async { self.progress = (done, total) } }
            }
            let snap = sc.snapshot(p)
            // A new conversation's source, from the top of its record: only when some record grew, and always the first time.
            let src = self.sources ?? ClaudeSources()
            let first = self.sources == nil
            self.sources = src
            let codes = (p.changed || first) && (src.update(sc.list().filter { !$0.sub }) || first) ? src.codes : nil
            var saved = false
            if p.changed, Date().timeIntervalSince(self.lastSave) > 300 || p.read > 50_000_000 { sc.save(); saved = true }
            let cq = CodexQuotaReader.read()
            let gq = GrokQuotaReader.read()
            let clq = ClaudeQuotaReader.read()
            DispatchQueue.main.async {
                if saved { self.lastSave = Date() }
                self.running = false
                if self.progress != nil { self.progress = nil }
                let now = Date(), reset = cq.windows.map { $0.resetsAt <= now }
                let name = cq.thread.flatMap { CodexState.shared.names[$0] }
                if cq != self.codex || reset != self.codexReset || name != self.codexName { self.heldCodex = (cq, reset, name) }
                let gr = gq.reset, gs = gq.stale
                if gq != self.grok || gr != self.grokReset || gs != self.grokStale { self.heldGrok = (gq, gr, gs) }
                let clr = clq.map { $0.resets(at: now) }
                let clp = self.pace(clq, resets: clr, now: now)
                if clq != self.claude || clr != self.claudeResets || clp != self.claudePace { self.heldClaude = (clq, clr, clp) }
                // Notifications do not wait for a window: telling the user while the board is out of sight is the point.
                Notify.shared.quota(clq, resets: clr, pace: clp)
                // Whose each open conversation is, for the account → project → conversation card (UsageFlow.swift).
                SessionAccounts.shared.note(AppModel.shared.sessions)
                // A page that shows these numbers is laid out and drawn again whole when they change, so a look that
                // read nothing new leaves them as they are, and while no window can be seen new ones wait for one
                // (`catchUp`). The first numbers go up at once.
                if p.changed || self.snap == nil { self.held = snap }
                if let codes { self.heldSources = codes }
                self.lookedAt = snap.at
                if self.snap == nil || RefreshGate.anySeen { self.catchUp() }
            }
        }
    }

    /// Codex's records, on their own queue: whatever was written since the last look, or the whole history the first
    /// time, which keeps its place every half minute so quitting halfway does not start it over.
    private func refreshCodex() {
        guard !codexRunning else { return }
        codexRunning = true
        // Thread names are kept on the main thread (the Now page reads them there): read here, handed over as a copy.
        CodexState.shared.refreshNames()
        let names = CodexState.shared.names
        codexQueue.async { [weak self] in
            guard let self else { return }
            let sc = self.codexScanner ?? CodexUsageScanner()
            self.codexScanner = sc
            var shown = Date.distantPast, kept = Date()
            let p = sc.pass(progress: { done, total in
                guard !sc.state.firstDone, Date().timeIntervalSince(shown) >= 1 || done == total else { return }
                shown = Date()
                DispatchQueue.main.async { self.codexProgress = (done, total) }
            }, save: {
                if Date().timeIntervalSince(kept) >= 30 { sc.save(); kept = Date() }
            })
            let snap = sc.snapshot(p, names: names)
            var saved = false
            if p.changed, Date().timeIntervalSince(self.codexSaved) > 300 || p.read > 50_000_000 || p.todo > 50 { sc.save(); saved = true }
            DispatchQueue.main.async {
                if saved { self.codexSaved = Date() }
                self.codexRunning = false
                if self.codexProgress != nil { self.codexProgress = nil }
                if p.changed || self.codexUse == nil { self.heldCodexUse = snap }
                if self.codexUse == nil || RefreshGate.anySeen { self.catchUp() }
            }
        }
    }

    /// Puts the numbers held back while no window could be seen on the page.
    func catchUp() {
        if let h = held { snap = h; held = nil }
        if let c = heldCodexUse { codexUse = c; heldCodexUse = nil }
        if let n = heldSources { if n != claudeSources { claudeSources = n }; heldSources = nil }
        if let t = lookedAt, t != checkedAt { checkedAt = t }
        if let c = heldCodex {
            if c.quota != codex { codex = c.quota }
            if c.reset != codexReset { codexReset = c.reset }
            if c.name != codexName { codexName = c.name }
            heldCodex = nil
        }
        if let g = heldGrok {
            if g.quota != grok { grok = g.quota }
            if g.reset != grokReset { grokReset = g.reset }
            if g.stale != grokStale { grokStale = g.stale }
            heldGrok = nil
        }
        if let c = heldClaude {
            if c.quotas != claude { claude = c.quotas }
            if c.resets != claudeResets { claudeResets = c.resets }
            if c.pace != claudePace { claudePace = c.pace }
            heldClaude = nil
        }
    }

    /// Each account's pace words at this look, from its newest numbers and the looks before them.
    private func pace(_ qs: [ClaudeQuota], resets: [ClaudeQuota.Resets], now: Date) -> [String?] {
        qs.indices.map { i in
            let q = qs[i]
            guard q.kind == .found, let w = q.week, let at = q.at, !(resets.indices.contains(i) && resets[i].week) else { return nil }
            let s = ClaudeSample(at: at, used: w.used, resetsAt: w.resetsAt)
            var h = claudeSamples[q.account] ?? []
            if h.last.map({ $0.at < s.at }) ?? true { h.append(s); claudeSamples[q.account] = Array(h.suffix(64)) }
            return ClaudePace.text(ClaudePace.estimate(s, history: h), at: at, now: now)
        }
    }

    /// The switch on the Claude card. Turning it on asks macOS to let the board notify, as the other switch does.
    func setClaudeNotify(_ on: Bool) {
        claudeNotify = on
        Notify.quotaOn = on
        if on { Notify.shared.ask() }
    }
}
