import Foundation

/// One Claude Code status file whose process is still running.
struct SessionFile {
    let profile: String, pid: Int32, sid: String, cwd: String, title: String, entry: String
    let busy: Bool
    /// Claude's 「waitingFor」 while its status is "waiting" (「permission prompt」), else nil.
    let waitingFor: String?
    let sinceMs: Double?
    /// Its conversation record, once there is one.
    let transcript: String?

    /// The title of a session Claude has not named yet. Pages that look for "no name" compare with this, never with
    /// the word they show.
    static let unnamed = "（未命名）"  // not UI text: the constant for an unnamed session; pages show LiveSession.shownTitle
}

/// What the board rereads from disk every two seconds and on every change to a status file: the status files, whether
/// their processes still run, where each conversation's record is, and Codex's recent rollouts. The plan files' dates,
/// and whether the closed conversations still have their record, are looked at on every fifth two-second look; the
/// closed conversations also on every two-second look and status-file event until the first answer about them has
/// come back.
///
/// The two-second look and the file events run it on `queue`, never on the main thread. With the board out of sight the
/// system lowers its priority, and on a busy machine these listings and file checks, done on the main thread, can hold
/// it long enough that a click on the menu bar icon waits. AppModel.reloadSessions() still calls `look` directly (at
/// start-up, after a language switch, when a Codex record not seen before appears), where waiting for the answer is the
/// point.
final class SessionScan: @unchecked Sendable {
    static let shared = SessionScan()
    static let queue = DispatchQueue(label: "board.scan", qos: .userInitiated)

    struct Found {
        var files: [SessionFile] = []
        /// Plan file dates by project folder, for the folders asked about.
        var stamps: [String: Double] = [:]
        /// Codex rollouts still worth showing, when asked.
        var codex: Set<String>?
        /// The closed conversations whose record is gone, when asked.
        var lost: Set<String>?
    }

    private let lock = NSLock()
    private var pathBySid: [String: String] = [:]
    private var missAt: [String: Date] = [:]

    func look(plans: [String] = [], codex known: Set<String>? = nil, closed: [ClosedWork]? = nil) -> Found {
        var out = Found()
        var seen = Set<String>()
        let fm = FileManager.default
        for (profile, dir) in Paths.sessionDirs {
            for f in ((try? fm.contentsOfDirectory(atPath: dir)) ?? []) where f.hasSuffix(".json") {
                guard let data = fm.contents(atPath: dir + "/" + f),
                      let o = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                      let pid = (o["pid"] as? NSNumber)?.int32Value,
                      let sid = o["sessionId"] as? String else { continue }
                let key = "\(pid)-\(sid)"
                guard !seen.contains(key), ProcInfo.alive(pid: pid, lstartText: o["procStart"] as? String) else { continue }
                seen.insert(key)
                out.files.append(SessionFile(
                    profile: profile, pid: pid, sid: sid, cwd: o["cwd"] as? String ?? "",
                    title: (o["name"] as? String) ?? SessionFile.unnamed, entry: o["entrypoint"] as? String ?? "",
                    busy: (o["status"] as? String) == "busy",
                    waitingFor: (o["status"] as? String) == "waiting" ? (o["waitingFor"] as? String ?? "") : nil,
                    sinceMs: ((o["statusUpdatedAt"] ?? o["updatedAt"]) as? NSNumber)?.doubleValue,
                    transcript: transcript(sid)))
            }
        }
        for p in plans { out.stamps[p] = RepoState.stamp(p) }
        if let closed { out.lost = ClosedWork.lost(closed) }
        if let known { out.codex = CodexState.recentRollouts(known: known, walkAll: false, now: Date()) }
        return out
    }

    /// A record that a file event has just reported.
    func found(_ sid: String, at path: String) {
        lock.lock(); pathBySid[sid] = path; missAt[sid] = nil; lock.unlock()
    }

    private func transcript(_ sid: String) -> String? {
        lock.lock(); let known = pathBySid[sid], miss = missAt[sid]; lock.unlock()
        if let known { return known }
        // Looked for again on every look (2 s): a new conversation can have its status file before its record, and a
        // question asked right at the start should show at once. It costs one listing of the record folders.
        if let miss, Date().timeIntervalSince(miss) < 1.5 { return nil }
        var hit: String?
        for d in (try? FileManager.default.contentsOfDirectory(atPath: Paths.projects)) ?? [] {
            let p = Paths.projects + "/" + d + "/" + sid + ".jsonl"
            if Paths.changed(p) != nil { hit = p; break }
        }
        lock.lock(); defer { lock.unlock() }
        // A file event may have reported it in the meantime.
        if let p = pathBySid[sid] ?? hit { pathBySid[sid] = p; missAt[sid] = nil; return p }
        missAt[sid] = Date()
        return nil
    }
}
