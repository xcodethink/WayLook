import Foundation

/// Two conversations writing files in the same working folder, both within the last `window`. They share one git index
/// there, so a commit can take the other's changes along, and two edits of one file can overwrite each other.
/// Separate worktrees of one repository are separate folders: they share no files on disk.
struct Clash: Hashable {
    /// The working folder: the git working tree both wrote in.
    let root: String
    /// LiveSession ids, `a` before `b`.
    let a: String
    let b: String
    /// Files both wrote, relative to the folder. Empty when each wrote different files there.
    let files: [String]

    /// How long a write counts as at the same time: the same 20 minutes the structure page calls now.
    static let window = ArchSeen.recent

    struct Write: Equatable {
        let session: String
        let path: String
        let time: Date
    }

    /// The pairs of conversations that wrote in one working folder within `window` of `now`. Same-file pairs first.
    /// A file in no working folder (a temporary file) counts for none.
    static func find(_ writes: [Write], now: Date) -> [Clash] {
        var byRoot: [String: [String: Set<String>]] = [:]
        for w in writes where now.timeIntervalSince(w.time) < window {
            guard let r = WorkFolder.root(of: w.path), w.path.hasPrefix(r + "/") else { continue }
            byRoot[r, default: [:]][w.session, default: []].insert(String(w.path.dropFirst(r.count + 1)))
        }
        var out: [Clash] = []
        for (r, by) in byRoot {
            let ids = by.keys.sorted()
            for i in ids.indices {
                for j in ids.indices where j > i {
                    out.append(Clash(root: r, a: ids[i], b: ids[j], files: by[ids[i]]!.intersection(by[ids[j]]!).sorted()))
                }
            }
        }
        return out.sorted { ($0.files.isEmpty ? 1 : 0, $0.root, $0.a, $0.b) < ($1.files.isEmpty ? 1 : 0, $1.root, $1.a, $1.b) }
    }

    /// The other conversation of the pair, seen from `id`.
    func other(than id: String) -> String { id == a ? b : a }

    /// The warning as one conversation's card shows it. `other` is the other conversation's title, `place` the folder's name.
    static func sentence(other: String, place: String, files: [String]) -> String {
        if files.isEmpty {
            return L("和「\(other)」同时在 \(place) 里改文件，各改各的；提交时可能把对方的改动一起带上")
        }
        let names = files.prefix(3).map { ($0 as NSString).lastPathComponent }.joined(separator: L("、"))
        return files.count > 3
            ? L("和「\(other)」同时在改 \(place) 的同一批文件（\(names) 等 \(num(files.count)) 个），可能互相覆盖")
            : L("和「\(other)」同时在改 \(place) 的同一个文件（\(names)），可能互相覆盖")
    }
}

extension AppModel {
    /// The clashes among the conversations still going, worked out once per tick.
    var clashes: [Clash] {
        if clashMemo.tick == tick { return clashMemo.list }
        let writes = sessions.filter { !$0.isStale(at: tick) }.flatMap { s in
            ArchSeen.writes(wrote: s.wrote, actions: s.actions, now: tick).compactMap { w in
                w.path.map { Clash.Write(session: s.id, path: $0, time: w.time) }
            }
        }
        let list = Clash.find(writes, now: tick)
        clashMemo = (tick, list)
        return list
    }

    /// The warnings on one conversation's card: one for each conversation it is writing alongside.
    func clashText(for s: LiveSession) -> [String] {
        clashes.filter { $0.a == s.id || $0.b == s.id }.compactMap { c in
            sessions.first { $0.id == c.other(than: s.id) }.map {
                Clash.sentence(other: $0.shownTitle, place: placeName(c.root), files: c.files)
            }
        }
    }

    /// A working folder by its project's name; a worktree inside a project adds its own folder's name.
    func placeName(_ root: String) -> String {
        guard let r = repos.filter({ root == $0.path || root.hasPrefix($0.path + "/") }).max(by: { $0.path.count < $1.path.count })
        else { return (root as NSString).lastPathComponent }
        return root == r.path ? r.name : r.name + " · " + (root as NSString).lastPathComponent
    }
}

/// Which git working tree a file is in: the nearest folder above it that holds `.git` (a folder, or the file a worktree
/// has instead). Remembered per folder, so writes into the same folder ask the disk once.
enum WorkFolder {
    private static var known: [String: String] = [:]
    private static var none: Set<String> = []

    static func root(of path: String) -> String? {
        var dir = (path as NSString).deletingLastPathComponent
        var passed: [String] = []
        defer { if known.count + none.count > 4000 { known = [:]; none = [] } }
        while dir.count > 1 {
            if let hit = known[dir] { for p in passed { known[p] = hit }; return hit }
            if none.contains(dir) { break }
            passed.append(dir)
            if FileManager.default.fileExists(atPath: dir + "/.git") {
                for p in passed { known[p] = dir }
                return dir
            }
            dir = (dir as NSString).deletingLastPathComponent
        }
        none.formUnion(passed)
        return nil
    }
}
