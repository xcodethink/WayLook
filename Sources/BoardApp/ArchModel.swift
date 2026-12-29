import Foundation
import SwiftUI

// MARK: - Structure map data (from arch_scan.mjs; read-only on the project, cached in the board's data folder)

struct ArchService: Identifiable, Hashable {
    let id: String
    let name: String
    let kind: String
    let how: String
    let files: Int
    /// arch_scan.mjs names services and their kinds from a fixed table, some in Chinese (`浏览器自动化` (browser automation), `数据库` (database)).
    /// The page looks each one up in the word list; a name the list does not have (PostgreSQL) shows as it is.
    /// `how` is a sentence the scanner writes; ToolWords.shown puts it in the page's language outside Chinese.
    var shownName: String { L(Words(stringLiteral: name)) }
    var shownKind: String { L(Words(stringLiteral: kind)) }
}

struct ArchEdge {
    let a: String
    let b: String
    let n: Int
    /// How many of the n references come from test files. t == n: only tests use this link.
    let t: Int
    let names: [String]
    let pairs: [[String]]
}

struct ArchFix: Hashable {
    let hash: String
    let subject: String
    let time: Date
}

final class ArchNode: Identifiable {
    let id: String
    let name: String
    let kind: String          // root | system | dir | file
    let parent: String?
    let kids: [String]
    let layer: String         // F M B T O
    let desc: String?
    let files: Int
    let tests: Int
    let loc: Int
    let todo: Int
    let churn: Int
    let fix: Int
    let sec: Int
    let last: Date?
    let why: [(String, Int)]
    let svc: [ArchService]
    let fixes: [ArchFix]

    /// Commit titles as they were written, for text that goes to an AI. The Chinese shown on screen is only for reading.
    func fixTitles(_ n: Int) -> String { fixes.prefix(n).map { L("「\($0.subject)」") }.joined(separator: L("；")) }

    let out: [String: Int]
    let inn: [String: Int]
    let edges: [ArchEdge]
    let mix: [String: Int]
    /// The languages section: most lines first. Empty for single files.
    let langs: [(name: String, files: Int, loc: Int)]

    var isFile: Bool { kind == "file" }
    var canOpen: Bool { !isFile && !kids.isEmpty }
    var kindText: String { kind == "system" ? L("子系统") : kind == "root" ? L("整个项目") : isFile ? L("文件") : L("目录") }

    init(id: String, _ o: [String: Any]) {
        func int(_ k: String) -> Int { (o[k] as? NSNumber)?.intValue ?? 0 }
        func counts(_ k: String) -> [String: Int] {
            (o[k] as? [String: Any] ?? [:]).reduce(into: [:]) { $0[$1.key] = ($1.value as? NSNumber)?.intValue ?? 0 }
        }
        self.id = id
        name = o["name"] as? String ?? id
        kind = o["kind"] as? String ?? "dir"
        parent = o["parent"] as? String
        kids = o["kids"] as? [String] ?? []
        layer = o["layer"] as? String ?? "M"
        desc = (o["desc"] as? String).flatMap { $0.isEmpty ? nil : $0 }
        files = int("files"); tests = int("tests"); loc = int("loc"); todo = int("todo")
        churn = int("churn"); fix = int("fix"); sec = int("sec")
        last = (o["last"] as? NSNumber).map { Date(timeIntervalSince1970: $0.doubleValue) }
        why = (o["why"] as? [[Any]] ?? []).compactMap { p in
            guard p.count >= 2, let s = p[0] as? String else { return nil }
            return (s, (p[1] as? NSNumber)?.intValue ?? 0)
        }
        svc = (o["svc"] as? [String: [String: Any]] ?? [:]).map { k, v in
            ArchService(id: k, name: v["name"] as? String ?? k, kind: v["kind"] as? String ?? "",
                        how: v["how"] as? String ?? "", files: (v["files"] as? NSNumber)?.intValue ?? 0)
        }.sorted { ($0.files, $1.name) > ($1.files, $0.name) }
        fixes = (o["fixes"] as? [[Any]] ?? []).compactMap { f in
            guard f.count >= 3, let h = f[0] as? String, let s = f[1] as? String, let t = f[2] as? NSNumber else { return nil }
            return ArchFix(hash: h, subject: s, time: Date(timeIntervalSince1970: t.doubleValue))
        }
        out = counts("out")
        inn = counts("inn")
        mix = counts("mix")
        langs = (o["lang"] as? [[Any]] ?? []).compactMap { p in
            guard p.count >= 3, let s = p[0] as? String, let f = p[1] as? NSNumber, let l = p[2] as? NSNumber else { return nil }
            return (s, f.intValue, l.intValue)
        }
        edges = (o["edges"] as? [[String: Any]] ?? []).compactMap { e in
            guard let a = e["a"] as? String, let b = e["b"] as? String else { return nil }
            return ArchEdge(a: a, b: b, n: (e["n"] as? NSNumber)?.intValue ?? 0, t: (e["t"] as? NSNumber)?.intValue ?? 0,
                            names: e["names"] as? [String] ?? [], pairs: e["pairs"] as? [[String]] ?? [])
        }
    }
}

/// The newest commit in the analysed window that changed code on the map.
struct ArchLastChange {
    let hash: String
    let subject: String
    let time: Date
    /// The code files it changed, by today's paths (at most 200).
    let files: [String]
    /// Changed code files past the ones listed.
    let more: Int
    /// Newer commits that changed no code on the map (docs, settings, deleted files).
    let skipped: Int
}

struct ArchGraph {
    /// The analyzer's output version this app expects. Keys added to the output keep the version; a cache with a lower
    /// version, or without the `last` key, is analysed again.
    static let version = 2
    let version: Int
    /// nil when no commit in the window changed code on the map.
    let last: ArchLastChange?
    /// Whether the output has a `last` key; output without one is analysed again.
    let hasLast: Bool
    /// The commit it was read at; empty in a repository with no commit yet.
    let head: String
    let generatedAt: Date?
    /// The days the change counts cover: the analyzer's window, or fewer when the repository's history is shorter
    /// (a project with a shorter history counts only the days it has). Without `span` in the output, the window.
    let days: Int
    let codeFiles: Int
    let fileEdges: Int
    let relResolved: Int
    let relUnresolved: Int
    let ms: Int
    let start: String
    let nodes: [String: ArchNode]
    /// The top level drawn by modules: real folders at
    /// mixed depths, big containers opened until the modules show, with links summed from file-level references.
    /// nil when the top level already is the modules (small projects).
    let overview: (focus: String, kids: [String], edges: [ArchEdge])?

    init?(data: Data) {
        guard let o = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let raw = o["nodes"] as? [String: [String: Any]], let head = o["head"] as? String else { return nil }
        let st = o["stats"] as? [String: Any] ?? [:]
        func s(_ k: String) -> Int { (st[k] as? NSNumber)?.intValue ?? 0 }
        version = (o["version"] as? NSNumber)?.intValue ?? 1
        hasLast = o.keys.contains("last")
        if let l = o["last"] as? [String: Any], let h = l["h"] as? String, let t = l["t"] as? NSNumber {
            last = ArchLastChange(hash: h, subject: l["subj"] as? String ?? "", time: Date(timeIntervalSince1970: t.doubleValue),
                                  files: l["files"] as? [String] ?? [], more: (l["more"] as? NSNumber)?.intValue ?? 0,
                                  skipped: (l["skipped"] as? NSNumber)?.intValue ?? 0)
        } else {
            last = nil
        }
        self.head = head
        generatedAt = (o["generatedAt"] as? String).flatMap { AppModel.iso.date(from: $0) ?? ISO8601DateFormatter().date(from: $0) }
        let window = (o["days"] as? NSNumber)?.intValue ?? 56
        days = (o["span"] as? NSNumber).map { min(window, max(1, $0.intValue)) } ?? window
        codeFiles = s("codeFiles"); fileEdges = s("fileEdges")
        relResolved = s("relImportsResolved"); relUnresolved = s("relImportsUnresolved"); ms = s("ms")
        var n: [String: ArchNode] = [:]
        for (k, v) in raw { n[k] = ArchNode(id: k, v) }
        nodes = n
        let st0 = o["start"] as? String ?? ""
        start = n[st0] != nil ? st0 : ""
        if let ov = o["overview"] as? [String: Any], let f = ov["focus"] as? String, n[f] != nil,
           let kids = ov["kids"] as? [String], !kids.isEmpty, kids.allSatisfy({ n[$0] != nil }) {
            let edges = (ov["edges"] as? [[String: Any]] ?? []).compactMap { e -> ArchEdge? in
                guard let a = e["a"] as? String, let b = e["b"] as? String else { return nil }
                return ArchEdge(a: a, b: b, n: (e["n"] as? NSNumber)?.intValue ?? 0, t: (e["t"] as? NSNumber)?.intValue ?? 0,
                                names: e["names"] as? [String] ?? [], pairs: e["pairs"] as? [[String]] ?? [])
            }
            overview = (f, kids, edges)
        } else {
            overview = nil
        }
    }

    var rootNode: ArchNode? { nodes[""] }
    var current: Bool { version >= ArchGraph.version && hasLast }

    /// Where opening `id` lands: through wrapper folders (src, Sources/App) whose only code folder holds 80 % or more
    /// of the files, so opening a package shows its modules and not a single 「src」 block. Tests and tools beside
    /// the wrapper stay one level up, where the path bar leads back.
    func through(_ id: String) -> String {
        var cur = id
        var n = 0
        while n < 10, let x = nodes[cur] {
            let dirs = x.kids.compactMap { nodes[$0] }.filter { !$0.isFile && $0.layer != "T" && $0.layer != "O" }
            guard dirs.count == 1, let only = dirs.first, only.canOpen, Double(only.files) >= 0.8 * Double(x.files) else { break }
            cur = only.id; n += 1
        }
        return cur
    }

    /// Root first, `id` last.
    func chain(_ id: String) -> [ArchNode] {
        var out: [ArchNode] = []
        var cur: String? = id
        var guardN = 0
        while let c = cur, let node = nodes[c], guardN < 200 { out.append(node); cur = node.parent; guardN += 1 }
        return out.reversed()
    }

    /// The node a repo-relative path belongs to: the file itself, else its nearest folder that is a node.
    /// New files that git does not track yet land on their folder.
    func nodeFor(rel: String) -> String {
        if nodes[rel] != nil { return rel }
        var parts = rel.split(separator: "/").map(String.init)
        while !parts.isEmpty {
            parts.removeLast()
            let p = parts.joined(separator: "/")
            if nodes[p] != nil { return p }
        }
        return ""
    }

    /// The direct child of `focus` that contains node `id`; nil when `id` is not inside `focus`.
    func kid(of focus: String, containing id: String) -> String? {
        var cur = id
        var guardN = 0
        while guardN < 200, let node = nodes[cur] {
            if node.parent == focus { return cur }
            guard let p = node.parent else { return nil }
            cur = p; guardN += 1
        }
        return nil
    }

    /// The level-edge that carries the references from `x` to `target` (an id at the level where they part).
    func edge(from x: String, to target: String) -> ArchEdge? {
        guard let p = nodes[target]?.parent, let level = nodes[p] else { return nil }
        let up = Set(chain(x).map(\.id))
        return level.edges.first { $0.b == target && up.contains($0.a) }
    }
    func edge(into x: String, from source: String) -> ArchEdge? {
        guard let p = nodes[source]?.parent, let level = nodes[p] else { return nil }
        let up = Set(chain(x).map(\.id))
        return level.edges.first { $0.a == source && up.contains($0.b) }
    }
}

/// An AI session that wrote files inside the repo, with where it wrote.
struct ArchLiveSession: Identifiable {
    let id: String               // LiveSession.id
    let session: LiveSession
    let card: TaskCard?
    let writes: [(rel: String, time: Date)]
    /// Busy and wrote within the last 20 minutes.
    let now: Bool

    var typeText: String { card?.type ?? L("类型没登记") }
    var planText: String? {
        if let it = card?.plan?.item, !it.isEmpty { return L("计划条目 \(it)") }
        if card?.plan?.inPlan == false { return L("计划外") }
        return nil
    }
    var title: String { card?.title ?? session.shownTitle }
}

// MARK: - Store

@Observable final class ArchStore {
    static let shared = ArchStore()
    enum Tab: Hashable { case plan, structure }

    var tab: Tab = .plan
    var graphs: [String: ArchGraph] = [:]          // by RepoState.id
    var running: Set<String> = []
    var errors: [String: String] = [:]
    var focus: [String: String] = [:]
    var selected: [String: String] = [:]
    var expanded: Set<String> = []                 // "<repo>|<focus>|<lane>"
    /// Projects whose top level is drawn by package (the folders one level down) instead of by module.
    var byPackage: Set<String> = []
    /// Projects whose map lights the blocks the last code commit changed (the last-change button on). Not kept
    /// across launches.
    var lastOn: Set<String> = []

    @ObservationIgnored private let queue: OperationQueue = {
        let q = OperationQueue(); q.maxConcurrentOperationCount = 1; q.qualityOfService = .userInitiated; return q
    }()

    static let cacheDir = Paths.data + "/cache/arch"
    static let scanner = Paths.appDir + "/arch_scan.mjs"

    static func cacheFile(_ r: RepoState) -> String {
        let safe = r.name.replacingOccurrences(of: "/", with: "_")
        return cacheDir + "/\(safe).json"
    }

    func focusId(_ r: RepoState) -> String {
        if let f = focus[r.id], graphs[r.id]?.nodes[f] != nil { return f }
        return graphs[r.id]?.start ?? ""
    }

    func setFocus(_ r: RepoState, _ id: String) {
        focus[r.id] = id
        selected[r.id] = nil
    }

    func select(_ r: RepoState, _ id: String?) {
        selected[r.id] = id
    }

    /// Load the cached map when it was made from the current commit, else run the analyzer. Never writes into the repo.
    func ensure(_ r: RepoState, force: Bool = false) {
        guard !running.contains(r.id) else { return }
        running.insert(r.id)
        let path = r.path, id = r.id, file = Self.cacheFile(r), have = graphs[r.id]?.head, haveCurrent = graphs[r.id]?.current ?? false
        queue.addOperation { [weak self] in
            let head = Shell.run("/usr/bin/git", ["-C", path, "rev-parse", "HEAD"])?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            var graph: ArchGraph?
            var err: String?
            if !force, !head.isEmpty, head == have, haveCurrent {
                DispatchQueue.main.async { self?.running.remove(id) }
                return
            }
            if !force, let d = FileManager.default.contents(atPath: file), let g = ArchGraph(data: d), g.head == head, !head.isEmpty, g.current {
                graph = g
            } else if !DevTools.installed {
                err = L("这台电脑上没有 git，代码分析跑不了")
            } else {
                let r = ScriptRunner.run(Self.scanner, [path, "--out", file], cwd: path, timeout: 180)
                if r.text != nil, let d = FileManager.default.contents(atPath: file) {
                    graph = ArchGraph(data: d)
                    if graph == nil { err = L("分析结果读不出来（\(file)）") }
                } else {
                    if case .late = r { err = L("代码分析 3 分钟还没跑完，先停掉了") } else { err = r.trouble(L("代码分析")) }
                }
            }
            DispatchQueue.main.async {
                guard let self else { return }
                self.running.remove(id)
                if let graph { self.graphs[id] = graph; self.errors[id] = nil } else if let err { self.errors[id] = err }
            }
        }
    }

    /// Sessions that wrote inside this repo (any session, wherever it started), newest writes last. Inside here
    /// includes the working copies git has registered for it, wherever they are (ArchSeen), so an AI working in a
    /// copy of its own, in a temporary folder, still shows.
    static func live(_ m: AppModel, _ r: RepoState) -> [ArchLiveSession] {
        let now = m.tick
        let roots = ArchSeen.roots(of: r.path, now: now)
        var out: [ArchLiveSession] = []
        for s in m.sessions where !s.isStale(at: now) {
            // Not the last forty actions alone: commands can push a write out of those.
            let writes: [(rel: String, time: Date)] = ArchSeen.writes(wrote: s.wrote, actions: s.actions, now: now).compactMap { a in
                guard let p = a.path, let rel = ArchSeen.rel(p, roots: roots) else { return nil }
                return (rel, a.time)
            }
            guard let last = writes.last else { continue }
            out.append(ArchLiveSession(id: s.id, session: s, card: m.cards[s.sessionId], writes: writes,
                                       now: s.busy && now.timeIntervalSince(last.time) < ArchSeen.recent))
        }
        return out
    }
}
