import Foundation
import SwiftUI

// MARK: - Codex sessions in Now
//
// Read-only. This part (what Now shows of Codex) reads only rollout files under ~/.codex/sessions and the thread names
// in ~/.codex/session_index.jsonl, and opens no other file there, the login file included. The first record of every
// rollout (session_meta) carries account ids: here those lines are dropped before any JSON parsing. The one look inside
// them is a search of the line, as text, for a single constant (`"originator":"codex_exec"`, see isExec); only whether
// it was there is kept. What the Allowance page reads of Codex is in CodexUsage.swift and CodexQuota.swift.
//
// Codex has no one-process-per-session (the VS Code extension and the ChatGPT app each run one server that hosts many
// threads), so whether a session is still there is judged from its rollout file, and the page says so:
//   written within 2 hours → shown; a turn started and not finished, and written within 10 minutes → working;
//   otherwise it stopped and is waiting.

enum Codex {
    /// Codex's folder.
    static let root = Paths.home + "/.codex"
    static let sessionsDir = realPath(root + "/sessions")
    static let indexFile = root + "/session_index.jsonl"
    static let showWithin: TimeInterval = 2 * 3600
    static let busyWithin: TimeInterval = 10 * 60
    /// Threads Codex opens by itself to review an approval request; nobody started them.
    static let internalNames: Set<String> = ["Guardian review"]
    static let entry = "codex"
    /// Codex desktop gives a thread started without a project its own folder here; it says nothing about the project.
    static let scratchRoot = Paths.home + "/Documents/Codex/"

    private static let uuidRe = try! NSRegularExpression(pattern: #"([0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12})\.jsonl$"#)
    static func threadId(of path: String) -> String? {
        let ns = path as NSString
        guard let m = uuidRe.firstMatch(in: path, range: NSRange(location: 0, length: ns.length)) else { return nil }
        return ns.substring(with: m.range(at: 1))
    }
    static func isRollout(_ path: String) -> Bool {
        let name = (path as NSString).lastPathComponent
        return name.hasPrefix("rollout-") && name.hasSuffix(".jsonl")
    }

    private static let execWord = try! NSRegularExpression(pattern: #""originator"\s*:\s*"codex_exec""#)
    /// True when a session_meta line names `codex exec` as what started the thread. The line is still not parsed: this
    /// looks for that one constant and nothing else in it is kept.
    static func isExec(_ meta: Data) -> Bool {
        let t = String(decoding: meta, as: UTF8.self)
        return execWord.firstMatch(in: t, range: NSRange(location: 0, length: (t as NSString).length)) != nil
    }

    /// True when the line may be a session_meta record. Errs on the side of dropping: rollout lines start
    /// {"timestamp":"…","ordinal":N,"type":"…" (the record's own type comes right after its time and ordinal), so any
    /// "session_meta" in the first 256 bytes drops the line, however it is spaced; a line whose head has no "type"
    /// at all is in a layout this code does not know, and is dropped if "session_meta" appears anywhere in it.
    private static let metaWord = Data(#""session_meta""#.utf8)
    private static let typeWord = Data(#""type""#.utf8)
    static func isMeta(_ line: Data) -> Bool {
        let head = line.prefix(256)
        if head.range(of: metaWord) != nil { return true }
        if head.range(of: typeWord) == nil { return line.range(of: metaWord) != nil }
        return false
    }
}

/// Like TranscriptTail, but for rollout files: session_meta lines are skipped before parsing.
final class CodexTail {
    let path: String
    private var offset: UInt64
    private var carry = Data()
    private var skipPartialFirstLine: Bool
    /// Where in the file the lines read here begin; 0 when it was read from the top. What lies before is for LookBack.
    private(set) var start: UInt64
    var turnOpen = false
    var turnStart: Date?
    var turnEnd: Date?
    /// What started the last turn (turn_attribution.turn_trigger); "automation_…" means a scheduled run, not the user.
    var lastTrigger: String?
    /// The last scheduled run's own decision: true = it asked to tell the user, false = it said not to.
    var heartbeatNotify: Bool?
    var isAutomation: Bool { lastTrigger?.hasPrefix("automation") == true }
    /// Started by a script or another program (`codex exec`), not by the user in the app.
    var isOneOff = false

    init(path: String) {
        self.path = path
        let size = ((try? FileManager.default.attributesOfItem(atPath: path))?[.size] as? NSNumber)?.uint64Value ?? 0
        let backfill: UInt64 = 2_000_000    // how much of the end is read at first
        offset = size > backfill ? size - backfill : 0
        skipPartialFirstLine = offset > 0
        start = offset
    }

    func readNew() -> [[String: Any]] {
        guard let h = FileHandle(forReadingAtPath: path) else { return [] }
        defer { try? h.close() }
        let size = (try? h.seekToEnd()) ?? 0
        if size < offset { offset = 0; carry = Data(); start = 0 }
        guard size > offset else { return [] }
        try? h.seek(toOffset: offset)
        var data = carry + ((try? h.readToEnd()) ?? Data())
        offset = size
        if skipPartialFirstLine, let nl = data.firstIndex(of: 0x0A) {
            start += UInt64(data.distance(from: data.startIndex, to: nl) + 1)
            data = Data(data[data.index(after: nl)...])
            skipPartialFirstLine = false
        }
        var parts = data.split(separator: 0x0A, omittingEmptySubsequences: false)
        carry = parts.isEmpty ? Data() : Data(parts.removeLast())
        return parts.compactMap { line in
            // Dropped without being parsed: only whether `codex exec` started the session is taken.
            if Codex.isMeta(line) { isOneOff = isOneOff || Codex.isExec(line); return nil }
            return try? JSONSerialization.jsonObject(with: Data(line)) as? [String: Any]
        }
    }

    /// From the top of the file, for a session whose tail started after it: the working directory of the first
    /// turn_context, and the projects-folder folders named by the user's messages and the tool calls there.
    /// Reads at most 512 KB; session_meta is skipped the same way.
    func head() -> (cwd: String?, tops: [String]) {
        guard let h = FileHandle(forReadingAtPath: path) else { return (nil, []) }
        defer { try? h.close() }
        let data = (try? h.read(upToCount: 512 << 10)) ?? Data()
        var cwd: String?, tops: [String] = []
        for line in data.split(separator: 0x0A) {
            if Codex.isMeta(line) { isOneOff = isOneOff || Codex.isExec(line); continue }
            guard let o = try? JSONSerialization.jsonObject(with: Data(line)) as? [String: Any] else { continue }
            let p = o["payload"] as? [String: Any] ?? [:]
            switch (o["type"] as? String, p["type"] as? String) {
            case ("turn_context", _):
                if cwd == nil, let c = p["cwd"] as? String, !c.isEmpty { cwd = c }
            case ("response_item", "message"?):
                if let w = codexOwnerText(p) { tops += codexTops(in: w) }
            case ("response_item", let k?) where k == "custom_tool_call" || k == "function_call":
                tops += codexTops(in: (p["input"] as? String) ?? (p["arguments"] as? String) ?? "")
            default: break
            }
        }
        return (cwd, tops)
    }
}

/// Tails, rollout paths worth watching, and thread names. AppModel is @Observable and its extensions cannot hold state.
final class CodexState {
    static let shared = CodexState()
    var tails: [String: CodexTail] = [:]
    var candidates = Set<String>()
    var names: [String: String] = [:]
    private var namesStamp: Date?
    private var scannedAll = false
    /// Whether the one walk of the whole tree has been done.
    var walked: Bool { scannedAll }

    /// Thread names from session_index.jsonl (id, thread_name, updated_at only), reread when the file changes.
    func refreshNames() {
        let stamp = Paths.changed(Codex.indexFile).map { Date(timeIntervalSince1970: $0) }
        guard stamp != namesStamp, let data = FileManager.default.contents(atPath: Codex.indexFile) else { return }
        namesStamp = stamp
        var out: [String: String] = [:]
        for line in data.split(separator: 0x0A) {
            guard let o = try? JSONSerialization.jsonObject(with: Data(line)) as? [String: Any],
                  let id = o["id"] as? String, let n = o["thread_name"] as? String else { continue }
            out[id] = n
        }
        names = out
    }

    /// Rollout files written within the show window. The first call walks the whole tree once (a thread resumed today
    /// still writes to the folder of the day it started); later calls look at today's and yesterday's folders for new
    /// files, and FSEvents adds any other rollout that gets written.
    func refreshCandidates(now: Date) {
        let from = candidates
        take(Self.recentRollouts(known: from, walkAll: !scannedAll, now: now), from: from)
        scannedAll = true
    }

    /// `found` was worked out from `from`, either just now (refreshCandidates) or earlier off the main thread; a
    /// rollout that a file event added since stays.
    func take(_ found: Set<String>, from: Set<String>) {
        candidates = found.union(candidates.subtracting(from))
        for p in tails.keys where !candidates.contains(p) { tails[p] = nil }
    }

    /// The reading for `refreshCandidates`: which of `known`, and of the files in the folders looked at, were written
    /// within the show window. Touches nothing but the disk, so the two-second look runs it off the main thread.
    static func recentRollouts(known: Set<String>, walkAll: Bool, now: Date) -> Set<String> {
        let fm = FileManager.default
        func recent(_ p: String) -> Bool {
            guard let d = Paths.changed(p) else { return false }
            return now.timeIntervalSince1970 - d < Codex.showWithin
        }
        var out = known
        if walkAll {
            if let e = fm.enumerator(atPath: Codex.sessionsDir) {
                for case let rel as String in e where Codex.isRollout(rel) {
                    let p = Codex.sessionsDir + "/" + rel
                    if recent(p) { out.insert(p) }
                }
            }
        } else {
            let cal = Calendar.current
            for back in 0...1 {
                guard let day = cal.date(byAdding: .day, value: -back, to: now) else { continue }
                let c = cal.dateComponents([.year, .month, .day], from: day)
                let dir = String(format: "%@/%04d/%02d/%02d", Codex.sessionsDir, c.year ?? 0, c.month ?? 0, c.day ?? 0)
                for f in (try? fm.contentsOfDirectory(atPath: dir)) ?? [] where Codex.isRollout(f) {
                    let p = dir + "/" + f
                    if !out.contains(p), recent(p) { out.insert(p) }
                }
            }
        }
        return out.filter(recent)
    }
}

/// What a Codex tool call did, in the same words as Claude's actions. Codex desktop can wrap a tool in one code-mode
/// "exec" call whose input is JavaScript; the inner tool and its main argument are pulled out by pattern. Messages
/// between Codex and its sub-agents are stored encrypted and are never shown. An empty result means "no action worth a
/// row" (storing a helper, reading the clock).
func describeCodex(name: String, input: String, cwd: String?) -> [(icon: String, verb: String, object: String, path: String?, act: Act)] {
    func abs(_ p: String) -> String { p.hasPrefix("/") ? p : ((cwd ?? "") + "/" + p) }
    func json() -> [String: Any] { (try? JSONSerialization.jsonObject(with: Data(input.utf8)) as? [String: Any]) ?? [:] }
    func plain(_ v: Any?) -> String { let t = (v as? String) ?? ""; return t.hasPrefix("gAAAA") ? "" : oneLine(t, 70) }
    // Every row but a file change and a shell command is `.other`; those two are the only ones a decision reads.
    func row(_ icon: String, _ verb: String, _ object: String) -> [(icon: String, verb: String, object: String, path: String?, act: Act)] {
        [(icon, verb, object, nil, .other)]
    }
    switch name {
    case "request_user_input_async":
        let q = ((json()["questions"] as? [[String: Any]])?.first?["title"]) ?? json()["title"]
        return row("questionmark.bubble", L("在问你问题"), plain(q))
    case "spawn_agent":
        let j = json(); return row("person.2", L("派子代理"), plain(j["task_name"] ?? j["agent_type"]))
    case "send_message": return row("person.2", L("给子代理发消息"), plain(json()["target"]))
    case "followup_task": return row("person.2", L("给子代理追加任务"), plain(json()["target"]))
    case "list_agents": return row("person.2", L("看子代理"), "")
    case "wait", "sleep": return row("hourglass", L("等结果"), "")
    case "send_message_to_user_async": return row("text.bubble", L("说"), plain(json()["message"]))
    case "js": return row("cursorarrow.click", L("操作电脑"), plain(json()["title"]))
    default: break
    }
    var out: [(icon: String, verb: String, object: String, path: String?, act: Act)] = []
    if input.contains("apply_patch") || name == "apply_patch" {
        let re = try! NSRegularExpression(pattern: #"\*\*\* (Update|Add|Delete) File: ([^\n\\`"]+)"#)
        let ns = input as NSString
        for m in re.matches(in: input, range: NSRange(location: 0, length: ns.length)) {
            let kind = ns.substring(with: m.range(at: 1)), p = ns.substring(with: m.range(at: 2)).trimmingCharacters(in: .whitespaces)
            let verb = kind == "Add" ? L("写") : kind == "Delete" ? L("删") : L("改")
            let act: Act = kind == "Add" ? .write : kind == "Delete" ? .delete : .edit
            out.append((kind == "Add" ? "square.and.pencil" : kind == "Delete" ? "trash" : "pencil", verb, (p as NSString).lastPathComponent, abs(p), act))
        }
        if !out.isEmpty { return out }
    }
    // The text inside the quotes that follow `key`, up to the matching quote or the end of the line.
    func quoted(after key: String) -> String? { input.range(of: key).flatMap { quoted(from: $0.upperBound) } }
    func quoted(from i: String.Index) -> String? {
        let rest = input[i...].drop(while: { $0 == " " || $0 == "(" || $0 == "{" })
        guard let q = rest.first, q == "`" || q == "\"" || q == "'" else { return nil }
        let body = rest.dropFirst().prefix(while: { $0 != q && $0 != "\n" })
        let t = String(body).replacingOccurrences(of: #"\$\{load\(["']([^"']+)["']\)\}"#, with: "<$1>", options: .regularExpression)
            .trimmingCharacters(in: .whitespaces)
        return t.isEmpty ? nil : t
    }
    // A shell helper stored earlier and called as eval(load('exec'))(`…`); Codex can store it under any name, and the
    // pattern takes any made of letters, digits and underscores.
    let helper = (try! NSRegularExpression(pattern: #"eval\(load\(["'][A-Za-z0-9_]+["']\)\)"#))
        .firstMatch(in: input, range: NSRange(input.startIndex..., in: input)).flatMap { Range($0.range, in: input) }
    if let c = helper.flatMap({ quoted(from: $0.upperBound) }) ?? quoted(after: "cmd:") ?? quoted(after: "cmd :") {
        return [("terminal", L("命令"), oneLine(c, 70), nil, .command)]
    }
    let inner = (try! NSRegularExpression(pattern: #"tools\.([A-Za-z0-9_]+)\("#)).matches(in: input, range: NSRange(location: 0, length: (input as NSString).length))
        .map { (input as NSString).substring(with: $0.range(at: 1)) }
    for t in inner {
        switch t {
        case "clock__curr_time", "exec_command", "apply_patch": continue
        case "view_image": return row("eye", L("看"), L("截图"))
        case let w where w.hasPrefix("web__"): return row("globe", L("查网页"), "")
        case let w where w.hasPrefix("mcp__memory"): return row("brain", L("读写记忆"), "")
        case let w where w.hasPrefix("mcp__"):
            let parts = w.split(separator: "_").filter { !$0.isEmpty }
            return row("puzzlepiece.extension", L("调用"), parts.count > 1 ? String(parts[1]) : w)
        default: return row("puzzlepiece.extension", L("调用"), t)
        }
    }
    let lead = input.trimmingCharacters(in: .whitespacesAndNewlines)
    if lead.hasPrefix("store(") || lead.contains("ALL_TOOLS") || (!inner.isEmpty && inner.allSatisfy { $0 == "clock__curr_time" }) { return [] }
    if name == "exec" || name == "js_repl" { return row("gearshape", L("运行"), L("脚本")) }
    return row("gearshape", name, "")
}

/// Top folders of the projects folder named in a tool call's input, for telling which project a Codex session in its own
/// scratch folder is working on.
func codexTops(in input: String) -> [String] {
    var out: [String] = []
    let shown = Paths.shown(Paths.dev)
    for prefix in shown == Paths.dev ? [Paths.dev + "/"] : [Paths.dev + "/", shown + "/"] {
        var from = input.startIndex
        while let r = input.range(of: prefix, range: from..<input.endIndex) {
            let top = input[r.upperBound...].prefix(while: { !" /\"'`\n)$;,".contains($0) })
            if !top.isEmpty { out.append(String(top)) }
            from = r.upperBound
        }
    }
    return out
}

/// A scheduled run's reply: <heartbeat><automation_id>…</automation_id><decision>NOTIFY|DONT_NOTIFY</decision>
/// <message>…</message></heartbeat>. Returns the message and whether it asks to tell the user; nil for other text.
func codexHeartbeat(_ raw: String) -> (message: String, notify: Bool)? {
    guard raw.contains("<heartbeat>") else { return nil }
    func tag(_ n: String) -> String? {
        guard let a = raw.range(of: "<\(n)>"), let b = raw.range(of: "</\(n)>", range: a.upperBound..<raw.endIndex) else { return nil }
        return raw[a.upperBound..<b.lowerBound].trimmingCharacters(in: .whitespacesAndNewlines)
    }
    let decision = tag("decision") ?? ""
    return (tag("message") ?? "", decision != "DONT_NOTIFY" && !decision.isEmpty)
}

/// How the sentence starts that Codex puts into the user's message for an attached picture it could not read.
private let codexUnreadPicture = "Codex could not read the local image at "

/// The user's own words in a Codex user message: drops the instruction blocks, environment context, image tags and
/// notes about unreadable pictures Codex adds around them. Empty for a picture without words; nil when nothing is left.
func codexOwnerText(_ payload: [String: Any]) -> String? {
    guard (payload["role"] as? String) == "user", let content = payload["content"] as? [[String: Any]] else { return nil }
    let texts = content.compactMap { ($0["type"] as? String) == "input_text" ? $0["text"] as? String : nil }
        .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
    let words = texts.filter { t in
        !t.isEmpty && !t.hasPrefix("<") && !t.hasPrefix("# AGENTS.md") && !t.hasPrefix("# Files mentioned") && !t.hasPrefix(codexUnreadPicture)
    }
    if let t = words.first { return t }
    let picture = content.contains { ($0["type"] as? String) == "input_image" } || texts.contains { $0.hasPrefix(codexUnreadPicture) }
    return picture ? "" : nil
}

extension AppModel {
    /// Called from reloadSessions(): adds the Codex sessions that are still there to `next`.
    /// `read` is the reading when it has been done already (off the main thread) and the candidates it started from.
    func reloadCodexSessions(into next: inout [LiveSession], read: (found: Set<String>, from: Set<String>)? = nil) {
        let st = CodexState.shared, now = Date()
        if let read { st.take(read.found, from: read.from) } else { st.refreshCandidates(now: now) }
        guard !st.candidates.isEmpty else { return }
        st.refreshNames()
        var seen = Set<String>()
        for path in st.candidates.sorted() {
            guard let tid = Codex.threadId(of: path) else { continue }
            if let n = st.names[tid], Codex.internalNames.contains(n) { continue }
            let key = "codex-" + tid
            // One row per thread even if the same file was reported under two spellings of its path.
            guard seen.insert(key).inserted else { continue }
            let s = sessions.first { $0.id == key } ?? LiveSession(id: key, pid: 0, sessionId: tid, profile: "Codex")
            if s.entry != Codex.entry { s.entry = Codex.entry }
            let known = st.tails[path] != nil
            if !known {
                let t = CodexTail(path: path)
                st.tails[path] = t
                let top = t.head()
                if let c = top.cwd { s.cwd = c; s.liveCwd = c }
                if !top.tops.isEmpty { s.recentTops = Array((top.tops + s.recentTops).suffix(40)) }
            }
            ingestCodex(s, path: path)
            if !known, let start = st.tails[path]?.start, start > 0 {
                let cwd = s.liveCwd ?? s.cwd
                lookBackForWrites(s) { LookBack.codexWrites(in: path, before: start, session: key, cwd: cwd, now: $0) }
            }
            // A scheduled run that finished and said not to tell the user is not waiting for anyone.
            if let t = st.tails[path], t.isAutomation, !s.busy, t.heartbeatNotify != true { continue }
            // A one-off run that has finished has nobody to answer to; while it works it shows like any other.
            if let t = st.tails[path], t.isOneOff, !s.busy { continue }
            let title = st.names[tid] ?? s.lastAsk.map { oneLine($0, 40) } ?? L("Codex 会话")
            if s.title != title { s.title = title }
            next.append(s)
        }
    }

    /// FSEvents under ~/.codex/sessions: read the files that changed; a rollout not seen before joins on the next reload.
    func codexChanged(_ paths: [String]) {
        let st = CodexState.shared
        var fresh = false
        for p in paths where Codex.isRollout(p) {
            if st.tails[p] != nil, let s = sessions.first(where: { $0.id == "codex-" + (Codex.threadId(of: p) ?? "") }) { ingestCodex(s, path: p) }
            else if !st.candidates.contains(p) { st.candidates.insert(p); fresh = true }
        }
        if fresh { reloadSessions() }
    }

    /// The project of a session working in Codex's scratch folder: the projects-folder folder its tool calls name most.
    func codexScratchProject(_ s: LiveSession) -> String {
        let counts = Dictionary(s.recentTops.suffix(30).map { ($0, 1) }, uniquingKeysWith: +)
        guard let best = counts.max(by: { $0.value < $1.value })?.key else { return "Codex 工作文件夹" }  // not UI text: key used as the project name; each page finds the project by it
        return repoName(forCwd: Paths.dev + "/" + best)
    }

    /// The tool call in a rollout record, nil for every other kind of record.
    static func codexCall(_ r: [String: Any]) -> (name: String, input: String)? {
        guard r["type"] as? String == "response_item", let p = r["payload"] as? [String: Any], let k = p["type"] as? String,
              k == "custom_tool_call" || k == "function_call" else { return nil }
        return (p["name"] as? String ?? "?", (p["input"] as? String) ?? (p["arguments"] as? String) ?? "")
    }

    /// The call as the board lists it: one row for each file a patch changes, one for any other call worth a row.
    static func codexActions(_ call: (name: String, input: String), id: String, cwd: String, at t: Date) -> [Action] {
        describeCodex(name: call.name, input: call.input, cwd: cwd).enumerated().map { j, d in
            Action(id: "\(id)-\(j)", time: t, icon: d.icon, verb: d.verb, object: d.object, path: d.path, act: d.act)
        }
    }

    /// What the ids of a record's rows start with. With its ordinal and its time, a record read twice gives the same one;
    /// without an ordinal, `i` stands in.
    static func codexRowID(_ session: String, _ r: [String: Any], _ i: Int, _ t: Date) -> String {
        "\(session)-\((r["ordinal"] as? NSNumber)?.intValue ?? i)-\(t.timeIntervalSince1970)"
    }

    func ingestCodex(_ s: LiveSession, path: String) {
        guard let tail = CodexState.shared.tails[path] else { return }
        let recs = tail.readNew()
        let first = s.actions.isEmpty
        var (acts, current, said, ask, progress, cwd, tops) = s.unshown.parts
        for (i, r) in recs.enumerated() {
            let type = r["type"] as? String
            let p = r["payload"] as? [String: Any] ?? [:]
            let t = (r["timestamp"] as? String).flatMap { Self.iso.date(from: $0) } ?? Date()
            let rid = Self.codexRowID(s.id, r, i, t)
            switch (type, p["type"] as? String) {
            case ("turn_context", _):
                if let c = p["cwd"] as? String, !c.isEmpty { cwd = c }
            case ("event_msg", "task_started"?):
                tail.turnOpen = true; tail.turnStart = t
                tail.lastTrigger = (p["turn_attribution"] as? [String: Any])?["turn_trigger"] as? String
                tail.heartbeatNotify = nil
            case ("event_msg", "task_complete"?):
                tail.turnOpen = false; tail.turnEnd = t; current = nil
                if let m = p["last_agent_message"] as? String, !m.isEmpty {
                    let hb = codexHeartbeat(m)
                    if let hb { tail.heartbeatNotify = hb.notify }
                    said = oneLine(plainText(hb?.message ?? m), 240)
                }
            case ("event_msg", "turn_aborted"?):
                // The user pressed stop: the turn is over, and no task_complete follows.
                tail.turnOpen = false; tail.turnEnd = t; current = nil
            case ("response_item", "message"?):
                if (p["role"] as? String) == "assistant" {
                    let full = ((p["content"] as? [[String: Any]]) ?? []).compactMap { $0["text"] as? String }.joined(separator: "\n")
                    let raw = codexHeartbeat(full)?.message ?? full
                    let txt = oneLine(raw, 90)
                    if !txt.isEmpty {
                        acts.append(Action(id: rid, time: t, icon: "text.bubble", verb: L("说"), object: txt))
                        said = oneLine(plainText(raw), 240)
                        if let pl = Self.parseProgress(raw, at: t) { progress = pl }
                    }
                } else if let words = codexOwnerText(p) {
                    current = nil
                    acts.append(Action(id: rid, time: t, icon: "person.fill", verb: L("你"), object: oneLine(words.isEmpty ? L("（发了截图）") : words, 90)))
                    if !words.isEmpty { ask = (oneLine(words, 400), t); tops += codexTops(in: words) }
                }
            default:
                guard let call = Self.codexCall(r) else { continue }
                tops += codexTops(in: call.input)
                let rows = Self.codexActions(call, id: rid, cwd: cwd ?? s.liveCwd ?? s.cwd, at: t)
                acts += rows; current = rows.last ?? current
            }
        }
        let mtime = ((try? FileManager.default.attributesOfItem(atPath: path))?[.modificationDate] as? Date) ?? .distantPast
        let busy = tail.turnOpen && Date().timeIntervalSince(mtime) < Codex.busyWithin
        // A tail that started in the middle of a turn does not know when it began; keep the first answer rather than
        // moving it (and redrawing) with every record.
        let since = (busy ? tail.turnStart ?? (s.busy ? s.statusSince : nil) : tail.turnEnd) ?? mtime
        s.unshown = Unshown(actions: acts, current: current, said: said, ask: ask, progress: progress, cwd: cwd, tops: tops)
        let turned = setState(s, busy: busy, since: since)
        if !recs.isEmpty || turned { post(s, now: turned || first || !busy) }
    }
}
