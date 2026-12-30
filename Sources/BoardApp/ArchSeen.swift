import Foundation

// MARK: - What the structure page can see of an AI's changes
//
// An AI can change files with commands as well as with the write and edit tools, also in working copies it made for
// itself outside the project's folder (`git worktree add`, in a temporary folder). Counting only writes that name a path
// inside the project's folder would show such a project as untouched. So:
//  1. A file written in one of the project's registered working copies is the project's file. The copies are read from
//     <repo>/.git/worktrees/<name>/gitdir, which holds the path of that copy's .git file. git is not run.
//  2. When nothing was seen but a conversation of the project is running commands, the page does not say that no AI
//     is changing anything: what a command changed is not in the record, and the page says exactly that.
// What a command changed is not shown.

enum ArchSeen {
    // MARK: The project's folders

    /// The working copies git has registered for this repository, wherever they are. A copy that was removed without
    /// telling git is still listed; nothing is written under its path any more, so it does no harm.
    static func copies(repo: String) -> [String] {
        let dir = repo + "/.git/worktrees", fm = FileManager.default
        var out: [String] = []
        for name in ((try? fm.contentsOfDirectory(atPath: dir)) ?? []).sorted().prefix(2000) {
            guard let d = fm.contents(atPath: dir + "/" + name + "/gitdir") else { continue }
            let line = String(decoding: d, as: UTF8.self).split(separator: "\n").first.map(String.init)?.trimmingCharacters(in: .whitespaces) ?? ""
            guard line.hasPrefix("/"), line.hasSuffix("/.git") else { continue }
            out.append(String(line.dropLast("/.git".count)))
        }
        return out
    }

    /// Every way a path inside the project can begin, the longest first: a copy inside the project's own folder
    /// (.claude/worktrees/…) is that copy, not a folder of the project.
    static func roots(repo: String, copies: [String]) -> [String] {
        var set = Set<String>()
        for p in [repo, realPath(repo)] + copies {
            let r = p.hasSuffix("/") ? String(p.dropLast()) : p
            guard !r.isEmpty else { continue }
            set.insert(r + "/")
            // The same temporary folder is written both ways, depending on who names it.
            if r.hasPrefix("/private/tmp/") || r.hasPrefix("/private/var/") { set.insert(String(r.dropFirst("/private".count)) + "/") }
            else if r.hasPrefix("/tmp/") || r.hasPrefix("/var/") { set.insert("/private" + r + "/") }
        }
        return set.sorted { $0.count != $1.count ? $0.count > $1.count : $0 < $1 }
    }

    /// The file's path inside the project; nil when it is not in the project or one of its copies.
    static func rel(_ path: String, roots: [String]) -> String? {
        guard let root = roots.first(where: { path.hasPrefix($0) }) else { return nil }
        return String(path.dropFirst(root.count))
    }

    private static let lock = NSLock()
    private static var known: [String: (at: Date, roots: [String])] = [:]
    private static var reading = Set<String>()

    /// `roots` for a project, kept for half a minute. The first time it is read on the spot; later the list is read again
    /// in the background and the page uses what it has until then.
    static func roots(of repo: String, now: Date) -> [String] {
        lock.lock()
        if let k = known[repo] {
            let again = now.timeIntervalSince(k.at) > 30 && reading.insert(repo).inserted
            lock.unlock()
            if again {
                DispatchQueue.global(qos: .utility).async {
                    let r = roots(repo: repo, copies: copies(repo: repo))
                    lock.lock(); known[repo] = (Date(), r); reading.remove(repo); lock.unlock()
                }
            }
            return k.roots
        }
        lock.unlock()
        let r = roots(repo: repo, copies: copies(repo: repo))
        lock.lock(); known[repo] = (now, r); lock.unlock()
        return r
    }

    // MARK: What a conversation wrote, kept apart from its last forty actions
    //
    // A conversation's list of actions holds the last forty, of every kind. Commands can push a write out
    // of it, so 「wrote within the last 20 minutes」 would really mean 「within the last forty
    // actions」.

    /// How long a write or a command still counts as recent: the same 20 minutes on both sides.
    static let recent: Double = 20 * 60

    /// The conversation's writes so far plus the ones that just arrived. An hour is kept, 200 at most.
    static func remember(_ have: [Action], _ fresh: [Action], now: Date) -> [Action] {
        let add = fresh.filter { $0.writes && $0.path != nil }
        guard !add.isEmpty else { return have }
        return Array((have + add).filter { now.timeIntervalSince($0.time) < 3 * recent }.suffix(200))
    }

    /// Writes found further back in the record (LookBack), put in with the ones already kept. A record read a second time
    /// gives the same ones again; those are left out.
    static func earlier(_ found: [Action], _ have: [Action]) -> [Action] {
        let known = Set(have.map(\.id))
        return Array((found.filter { !known.contains($0.id) } + have).sorted { $0.time < $1.time }.suffix(200))
    }

    /// What the structure page goes by: the writes of the last 20 minutes, however many commands came after them, and
    /// also the writes among the last forty actions, however old (a conversation that wrote and then went quiet).
    static func writes(wrote: [Action], actions: [Action], now: Date) -> [Action] {
        var seen = Set<String>()
        return (wrote.filter { now.timeIntervalSince($0.time) < recent } + actions.filter { $0.writes && $0.path != nil })
            .filter { seen.insert($0.id).inserted }.sorted { $0.time < $1.time }
    }

    // MARK: When nothing was seen

    /// Of these conversations, the ones that are busy and ran a command a short while ago. What they changed with it is
    /// not in the record.
    static func commanding(_ all: [(busy: Bool, command: Date?)], now: Date) -> Int {
        all.filter { $0.busy && $0.command.map { now.timeIntervalSince($0) < recent } == true }.count
    }

    /// The sentence at the top right of the map when no block is being changed as far as the page can see.
    static func quiet(commanding n: Int) -> String {
        n > 0 ? L("\(n) 个对话在跑命令 · 命令改了哪一块，这里看不出来") : L("这一层现在没有 AI 在改")
    }

    /// The project's conversations for `commanding`.
    static func commanding(_ m: AppModel, _ r: RepoState) -> Int {
        commanding(m.sessions.filter { !$0.isStale(at: m.tick) && ($0.repo == r.name || m.card(for: $0)?.project == r.name) }
            .map { s in (s.busy, s.actions.last { $0.act == .command }?.time) }, now: m.tick)
    }
}
