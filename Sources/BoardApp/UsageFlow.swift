import SwiftUI
import AppKit

// MARK: - Where the allowance went: account → project → conversation
//
// Three columns joined by curves: each Claude account (and Codex, whose quota is counted on its own, under them), the
// projects its conversations worked in, and the conversations.
// Every column adds up to the page's total for the chosen range; what does not fit is gathered in one node at the bottom
// of its column, so the sums still hold. A curve takes its account's colour and is wider the more it carries. Light runs
// along the curves of conversations working now (FlowLightLayer, the same beat as the structure page); nothing moves when
// none is working or when the system asks for less motion.
//
// Which account a conversation belongs to is not in its record, and the records of every account are read from one
// folder (~/.claude/projects). The board sees it while the conversation is open (each account's sessions folder, which it
// already reads for the Now page) and keeps that in its own data folder (SessionAccounts). A conversation it never saw
// open counts under the unknown account.

/// The three columns and the curves between them, worked out from one range's conversations.
struct FlowGraph: Equatable {
    enum Column: Int, CaseIterable { case account, project, session }

    struct Node: Equatable, Identifiable {
        let id: String
        let column: Column
        let title: String
        let tok: Int
        /// The account's colour for an account or a conversation; for a project, the colour of the account that used most.
        let tint: UInt32
        let running: Bool
        /// Under the title: how many conversations, or the conversation's project.
        var sub: String?
        /// The node that gathers what does not fit, or the account nobody saw.
        var rest = false
        /// Where a conversation was opened, shown after its project; nil for every other node.
        var source: UsageSource?
    }

    struct Link: Equatable, Identifiable {
        let from: String
        let to: String
        let tint: UInt32
        let tok: Int
        let running: Bool
        var id: String { from + ">" + to }
    }

    /// One conversation's way through the three columns: the nodes it sits in (a rest node when it is gathered).
    struct Trail: Equatable {
        let a: String
        let p: String
        let s: String
        let sid: String
        let tok: Int
        let acct: String?
        let run: Bool
    }

    var accounts: [Node] = []
    var projects: [Node] = []
    var sessions: [Node] = []
    var links: [Link] = []
    var trails: [Trail] = []
    var total = 0
    /// How many accounts (the one nobody saw is none), projects and conversations the range has, drawn or gathered.
    var accountCount = 0, projectCount = 0, sessionCount = 0

    static let unknownTint: UInt32 = 0x6b7280
    static let maxProjects = 6
    static let maxSessions = 7
    /// Where Codex's sessions stand in the account column (and in the day bars split by account). Not a name an
    /// account's folder is given.
    static let codex = "@codex"

    func nodes(_ c: Column) -> [Node] { c == .account ? accounts : c == .project ? projects : sessions }
    /// The number at the top of a column: what the range has, not the nodes drawn.
    func head(_ c: Column) -> Int { c == .account ? accountCount : c == .project ? projectCount : sessionCount }
    var running: Bool { links.contains { $0.running } }

    static func accountTitle(_ a: String?) -> String {
        guard let a else { return L("没对上账号") }
        if a == codex { return "Codex" }  // not UI text: a product name, the same in every language
        return a == "default" ? L("默认账号") : L("账号 ") + a
    }

    static func tint(_ a: String?) -> UInt32 { a.map { $0 == codex ? QuotaLook.codexTint : QuotaLook.tint(claude: $0) } ?? unknownTint }

    /// `rows` are one range's conversations with what each used in it (UsageSlice.sessions); `account` says whose a
    /// conversation is, nil when the board never saw it open; `running` holds the conversations working now; `codex`
    /// is Codex's sessions in the range (UsageSlice.codex), all under Codex. `source` says where a Claude conversation
    /// was opened (nil: not shown); a Codex session's comes with it.
    static func build(_ rows: [(SessionUse, DayUse)], account: (String) -> String?, running: Set<String>,
                      codex: [(CodexSessionUse, CodexDay)], source: (String) -> UsageSource?) -> FlowGraph {
        struct Row { let id: String; let project: String; let title: String?; let tok: Int; let acct: String?; let run: Bool; let src: UsageSource? }
        let claude = rows.map { Row(id: $0.0.id, project: $0.0.project, title: $0.0.title, tok: $0.1.total, acct: account($0.0.id), run: running.contains($0.0.id),
                                    src: source($0.0.id)) }
        let other = codex.map { Row(id: $0.0.id, project: $0.0.project, title: $0.0.title, tok: $0.1.t.total, acct: Self.codex, run: running.contains($0.0.id),
                                    src: UsageSource($0.0.origin)) }
        let rs = (claude + other).filter { $0.tok > 0 }
        var g = FlowGraph()
        g.total = rs.reduce(0) { $0 + $1.tok }
        guard g.total > 0 else { return g }

        struct Sum { var tok = 0; var n = 0; var run = false; var by: [String: Int] = [:]
            mutating func add(_ r: Row) { tok += r.tok; n += 1; run = run || r.run; by[r.acct ?? "?", default: 0] += r.tok }
            /// The account that used most, nil for the account nobody saw.
            var lead: String? { by.max { $0.value != $1.value ? $0.value < $1.value : $0.key > $1.key }.flatMap { $0.key == "?" ? nil : $0.key } }
        }
        func biggest<K: Comparable>(_ d: [K: Sum]) -> [K] {
            d.keys.sorted { d[$0]!.tok != d[$1]!.tok ? d[$0]!.tok > d[$1]!.tok : $0 < $1 }
        }

        // Accounts: biggest first, then the one nobody saw, and Codex under them.
        var byAcct: [String: Sum] = [:]
        for r in rs { byAcct[r.acct ?? "?", default: Sum()].add(r) }
        let ranked = biggest(byAcct)
        let claudeAccts: [String] = ranked.filter { $0 != "?" && $0 != Self.codex }
        let accts: [String] = claudeAccts + ranked.filter { $0 == "?" } + ranked.filter { $0 == Self.codex }
        g.accountCount = accts.filter { $0 != "?" }.count
        g.accounts = accts.map { k in
            let a: String? = k == "?" ? nil : k, e = byAcct[k]!
            return Node(id: "a:" + k, column: .account, title: accountTitle(a), tok: e.tok, tint: tint(a), running: e.run,
                        sub: L("\(e.n) 个会话"), rest: a == nil)
        }

        // Projects: the biggest ones, and the rest in one node.
        var byProj: [String: Sum] = [:]
        for r in rs { byProj[r.project, default: Sum()].add(r) }
        let projs = biggest(byProj)
        g.projectCount = projs.count
        g.sessionCount = rs.count
        let shownP = projs.count > maxProjects ? Array(projs.prefix(maxProjects - 1)) : projs
        let pIndex = Dictionary(uniqueKeysWithValues: shownP.enumerated().map { ($1, $0) })
        func pid(_ p: String) -> String { pIndex[p] != nil ? "p:" + p : "p:*" }
        g.projects = shownP.map { p in
            let e = byProj[p]!
            return Node(id: "p:" + p, column: .project, title: SessionUse.shown(p), tok: e.tok, tint: tint(e.lead), running: e.run,
                        sub: L("\(e.n) 个会话"))
        }
        if projs.count > shownP.count {
            var e = Sum()
            for p in projs.dropFirst(shownP.count) { for r in rs where r.project == p { e.add(r) } }
            g.projects.append(Node(id: "p:*", column: .project, title: L("其余 \(projs.count - shownP.count) 个项目"), tok: e.tok,
                                   tint: tint(e.lead), running: e.run, sub: L("\(e.n) 个会话"), rest: true))
        }

        // Conversations: the biggest ones, ordered by their project so the curves cross less, and the rest in one node.
        let bySize = rs.sorted { $0.tok != $1.tok ? $0.tok > $1.tok : $0.id < $1.id }
        var shownS = rs.count > maxSessions ? Array(bySize.prefix(maxSessions - 1)) : bySize
        shownS.sort { a, b in
            let x = pIndex[a.project] ?? maxProjects, y = pIndex[b.project] ?? maxProjects
            return x != y ? x < y : a.tok != b.tok ? a.tok > b.tok : a.id < b.id
        }
        let sShown = Set(shownS.map(\.id))
        func sid(_ r: Row) -> String { sShown.contains(r.id) ? "s:" + r.id : "s:*" }
        g.sessions = shownS.map { r in
            Node(id: "s:" + r.id, column: .session, title: r.title ?? L("（没有名字）"), tok: r.tok, tint: tint(r.acct), running: r.run,
                 sub: SessionUse.shown(r.project), source: r.src)
        }
        if rs.count > shownS.count {
            var e = Sum()
            for r in rs where !sShown.contains(r.id) { e.add(r) }
            g.sessions.append(Node(id: "s:*", column: .session, title: L("其余 \(rs.count - shownS.count) 个会话"), tok: e.tok,
                                   tint: tint(e.lead), running: e.run, sub: nil, rest: true))
        }

        // Curves: account → project, project → conversation, each the sum of the conversations it carries.
        var ap: [String: (from: String, to: String, sum: Sum)] = [:], ps: [String: (from: String, to: String, sum: Sum)] = [:]
        for r in rs {
            let a = "a:" + (r.acct ?? "?"), p = pid(r.project), s = sid(r)
            ap[a + ">" + p, default: (a, p, Sum())].sum.add(r)
            ps[p + ">" + s, default: (p, s, Sum())].sum.add(r)
            g.trails.append(Trail(a: a, p: p, s: s, sid: r.id, tok: r.tok, acct: r.acct, run: r.run))
        }
        func links(_ d: [String: (from: String, to: String, sum: Sum)]) -> [Link] {
            d.values.map { Link(from: $0.from, to: $0.to, tint: tint($0.sum.lead), tok: $0.sum.tok, running: $0.sum.run) }
                .sorted { $0.running != $1.running ? !$0.running : $0.tok != $1.tok ? $0.tok < $1.tok : $0.id < $1.id }
        }
        // Quiet curves first and working ones last, so the working ones are drawn on top.
        g.links = links(ap) + links(ps)
        return g
    }
}

/// What lights up when one node is pointed at: every conversation that passes through it, with its account, project and
/// the two curves it runs along.
struct FlowLit: Equatable {
    var nodes: Set<String> = []
    var links: Set<String> = []
}

/// What the board knows now of an open conversation, for the card beside it.
struct FlowLive: Equatable {
    let busy: Bool
    /// What it is doing this moment (its current step in the record), while it works.
    var doing: String?
    /// The current step and the step count from its task card, or the progress it reported.
    var step: String?
    /// Distinct files it wrote in the last hour (the board keeps an hour of writes, 200 at most).
    var files = 0
    /// The question it is waiting on you for.
    var asking: String?
    /// What it said last, when it stopped without asking.
    var said: String?
}

/// How much of an account's week is used and when it resets, as the quota panel says it.
struct FlowQuota: Equatable {
    let used: String
    let reset: String?
}

/// The card beside a node: a title, label–value rows and a closing sentence.
struct FlowFacts: Equatable {
    struct Row: Equatable { let label: String; let value: String }
    let title: String
    var rows: [Row] = []
    var note: String?
    /// The conversation the pinned card can open.
    var open: String?

    /// For the hover bubble and a screen reader: one line a row.
    var lines: [String] { rows.map { L("\($0.label)：\($0.value)") } + [note].compactMap { $0 } }
}

extension FlowGraph {
    func node(_ id: String) -> Node? { (accounts + projects + sessions).first { $0.id == id } }

    func related(_ id: String) -> FlowLit {
        var lit = FlowLit()
        for t in trails where t.a == id || t.p == id || t.s == id {
            lit.nodes.formUnion([t.a, t.p, t.s])
            lit.links.formUnion([t.a + ">" + t.p, t.p + ">" + t.s])
        }
        if node(id) != nil { lit.nodes.insert(id) }
        return lit
    }

    private func used(_ tok: Int) -> String {
        let share = Double(tok) / Double(max(total, 1))
        return tokText(tok) + " · " + shareText(share)
    }

    /// `live` holds the open conversations by id, `quota` each account's week by name. `pinned`: the card is the one held
    /// open under the map, which does not need to say it can be pinned.
    func facts(_ id: String, live: [String: FlowLive], quota: [String: FlowQuota], pinned: Bool) -> FlowFacts? {
        guard let n = node(id) else { return nil }
        let mine = trails.filter { $0.a == id || $0.p == id || $0.s == id }
        let working = mine.filter(\.run).count
        typealias Row = FlowFacts.Row
        switch n.column {
        case .account:
            let a = String(id.dropFirst(2))
            var f = FlowFacts(title: n.title)
            if a != "?" && a != FlowGraph.codex {
                let q = quota[a]
                f.rows.append(Row(label: L("本周已用"), value: q?.used ?? L("没读到")))
                if let r = q?.reset { f.rows.append(Row(label: L("重置"), value: r)) }
            }
            f.rows += [Row(label: L("用了"), value: used(n.tok)), Row(label: L("会话"), value: L("\(mine.count) 个")),
                       Row(label: L("在干活"), value: L("\(working) 个"))]
            if a == "?" { f.note = L("看板在会话开着时记下它是哪个账号，只留最近记下的 4000 个；看板没见它开着过的会话（比如看板装上以前就结束的），或者已经被挤出这 4000 个的，对不上账号。") }
            if a == FlowGraph.codex { f.note = L("Codex 的额度单独算，在额度卡的 Codex 那一行。") }
            return f
        case .project:
            var by: [String: Int] = [:]
            for t in mine { by[t.acct ?? "?", default: 0] += t.tok }
            let who = by.keys.sorted { by[$0]! != by[$1]! ? by[$0]! > by[$1]! : $0 < $1 }
                .map { FlowGraph.accountTitle($0 == "?" ? nil : $0) }
            var f = FlowFacts(title: n.title, rows: [Row(label: L("用了"), value: used(n.tok)), Row(label: L("会话"), value: L("\(mine.count) 个"))])
            if working > 0 { f.rows.append(Row(label: L("在干活"), value: L("\(working) 个"))) }
            f.rows.append(Row(label: L("花的是"), value: who.joined(separator: L("、"))))
            return f
        case .session:
            guard let t = mine.first, !n.rest else {
                return FlowFacts(title: n.title, rows: [Row(label: L("用了"), value: used(n.tok)), Row(label: L("会话"), value: L("\(mine.count) 个"))])
            }
            var f = FlowFacts(title: n.title)
            if let l = live[t.sid] {
                f.rows.append(Row(label: L("在干什么"), value: l.busy ? (l.doing ?? L("在想下一步")) : l.asking != nil ? L("在等你回答") : L("停下来了")))
                if let s = l.step { f.rows.append(Row(label: L("做到"), value: s)) }
                f.rows.append(Row(label: L("最近一小时改过的文件"), value: L("\(l.files) 个")))
                f.open = t.sid
                if let q = l.asking { f.note = L("在等你：\(q)") }
                else if !l.busy, let s = l.said { f.note = L("停下前说的：\(s)") }
            } else {
                f.rows.append(Row(label: L("在干什么"), value: L("现在没开着")))
            }
            f.rows += [Row(label: L("用了"), value: used(n.tok)), Row(label: L("花的额度"), value: FlowGraph.accountTitle(t.acct))]
            if f.note == nil, f.open != nil, !pinned { f.note = L("点一下钉住，钉住后可以打开这个对话。") }
            return f
        }
    }
}

/// Which node the pointer or the keyboard is on and which one is pinned, shared by the map and the quota rows beside
/// it. `graph` is the map on screen, so a quota row knows its chain.
@Observable final class FlowFocus {
    static let shared = FlowFocus()
    var hover: String?
    var pinned: String?
    var graph = FlowGraph()
    var active: String? { hover ?? pinned.flatMap { graph.node($0) != nil ? $0 : nil } }
    var lit: FlowLit? { active.map { graph.related($0) } }

    func point(_ id: String, _ on: Bool) {
        if on { hover = id } else if hover == id { hover = nil }
    }
    func pin(_ id: String) { pinned = pinned == id ? nil : id }
}

/// Whose each conversation is, as the board saw it while the conversation was open. Kept in the board's data folder so
/// it holds across restarts; the oldest are let go past `cap`. Used from the main thread; the lock only guards against
/// a stray call from elsewhere.
final class SessionAccounts: @unchecked Sendable {
    static let shared = SessionAccounts()
    static let cap = 4000
    private let lock = NSLock()
    private var map: [String: String] = [:]
    private var seen: [String: Double] = [:]
    private var loaded = false

    static let file = Paths.data + "/cache/session-accounts.json"

    func account(_ sid: String) -> String? { lock.withLock { load(); return map[sid] } }

    /// The Claude conversations open now and their accounts (Codex ones have none here).
    func note(_ live: [LiveSession]) {
        let open = live.filter { !$0.isCodex && !$0.sessionId.isEmpty && !$0.profile.isEmpty }.map { ($0.sessionId, $0.profile) }
        let now = Date().timeIntervalSince1970
        lock.withLock {
            load()
            var changed = false
            for (sid, profile) in open where map[sid] != profile {
                map[sid] = profile; seen[sid] = now; changed = true
            }
            guard changed else { return }
            if map.count > Self.cap {
                for k in seen.sorted(by: { $0.value < $1.value }).prefix(map.count - Self.cap).map(\.key) { map[k] = nil; seen[k] = nil }
            }
            save()
        }
    }

    private func load() {
        guard !loaded else { return }
        loaded = true
        guard let d = FileManager.default.contents(atPath: Self.file),
              let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any],
              let s = o["sessions"] as? [String: [Any]] else { return }
        for (k, v) in s {
            guard let a = v.first as? String else { continue }
            map[k] = a; seen[k] = v.count > 1 ? (v[1] as? Double ?? 0) : 0
        }
    }

    private func save() {
        let o: [String: Any] = ["version": 1, "sessions": Dictionary(uniqueKeysWithValues: map.map { ($0.key, [$0.value, seen[$0.key] ?? 0] as [Any]) })]
        guard let d = try? JSONSerialization.data(withJSONObject: o, options: [.sortedKeys]) else { return }
        try? FileManager.default.createDirectory(atPath: (Self.file as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        try? d.write(to: URL(fileURLWithPath: Self.file), options: .atomic)
    }
}

/// Where each node sits: three columns of weights 1 : 1 : 1.45 with a gap for the curves, nodes from the top.
/// On a wide card the account and project columns stop at capW (their names are short); the width they leave widens
/// the two gaps the curves run in, up to gapMax each, and the rest goes to the conversations. Below the caps nothing
/// changes.
struct FlowPlace {
    static let nodeH: CGFloat = 50, gapY: CGFloat = 8, headH: CGFloat = 26, gapX: CGFloat = 44, gapMax: CGFloat = 180
    static let weights: [CGFloat] = [1, 1, 1.45]
    static let capW: [CGFloat] = [260, 280]

    let x: [CGFloat]
    let w: [CGFloat]
    let gap: CGFloat
    private(set) var rects: [String: CGRect] = [:]

    init(width: CGFloat, g: FlowGraph) {
        let sum = Self.weights.reduce(0, +), free = max(0, width - Self.gapX * 2)
        var w = Self.weights.map { free * $0 / sum }
        var spare: CGFloat = 0
        for i in Self.capW.indices where w[i] > Self.capW[i] { spare += w[i] - Self.capW[i]; w[i] = Self.capW[i] }
        let more = min(spare / 2, Self.gapMax - Self.gapX)
        w[2] += spare - more * 2
        gap = Self.gapX + more
        self.w = w
        x = [0, w[0] + gap, w[0] + w[1] + gap * 2]
        for c in FlowGraph.Column.allCases {
            for (i, n) in g.nodes(c).enumerated() {
                rects[n.id] = CGRect(x: x[c.rawValue], y: Self.headH + CGFloat(i) * (Self.nodeH + Self.gapY), width: w[c.rawValue], height: Self.nodeH)
            }
        }
    }

    static func height(_ g: FlowGraph) -> CGFloat {
        let n = CGFloat(FlowGraph.Column.allCases.map { g.nodes($0).count }.max() ?? 0)
        return headH + n * nodeH + max(0, n - 1) * gapY
    }

    /// From the right edge of one node to the left edge of the next, leaving and arriving level.
    func curve(_ l: FlowGraph.Link) -> (path: Path, length: CGFloat)? {
        guard let a = rects[l.from], let b = rects[l.to] else { return nil }
        let p0 = CGPoint(x: a.maxX, y: a.midY), p3 = CGPoint(x: b.minX, y: b.midY), m = (p3.x - p0.x) / 2
        let p1 = CGPoint(x: p0.x + m, y: p0.y), p2 = CGPoint(x: p3.x - m, y: p3.y)
        var p = Path()
        p.move(to: p0)
        p.addCurve(to: p3, control1: p1, control2: p2)
        var len: CGFloat = 0, last = p0
        for i in 1...24 {
            let t = CGFloat(i) / 24, u = 1 - t
            let q = CGPoint(x: u * u * u * p0.x + 3 * u * u * t * p1.x + 3 * u * t * t * p2.x + t * t * t * p3.x,
                            y: u * u * u * p0.y + 3 * u * u * t * p1.y + 3 * u * t * t * p2.y + t * t * t * p3.y)
            len += hypot(q.x - last.x, q.y - last.y); last = q
        }
        return (p, len)
    }
}

/// The card on the Allowance page.
struct UsageFlowCard: View {
    let rows: [(SessionUse, DayUse)]
    let range: UsageRange
    /// Codex's sessions in the range, with what each used in it (UsageSlice.codex).
    let codex: [(CodexSessionUse, CodexDay)]
    @Environment(AppModel.self) private var m
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        // The conversations working now, what the cards say of open ones, and each account's week.
        let busy = Set(UsageNow.busy(m).map(\.sid)), live = Self.live(m), quota = Self.quota()
        let g = FlowGraph.build(rows, account: { SessionAccounts.shared.account($0) }, running: busy, codex: codex,
                                source: { UsageSource(UsageStore.shared.claudeSources[$0]) })
        let focus = FlowFocus.shared
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(L("谁的额度花在哪")).font(T.section)   // the same title as the page's other cards
                Text([L("账号"), L("项目"), L("会话")].joined(separator: " → ") + " · " + range.title)
                    .font(T.meta).foregroundStyle(Color.faint).lineLimit(1)
                Spacer(minLength: 8)
                Text(L("指着一格看它的一串，点一下钉住")).font(T.meta).foregroundStyle(Color.faint).lineLimit(1)
            }
            .frame(height: UsageBoard.head)
            FlowColumns(g: g, lit: focus.lit, active: focus.active, pinned: focus.pinned,
                        facts: { g.facts($0, live: live, quota: quota, pinned: $0 == focus.pinned) },
                        animate: !reduceMotion && g.running)
            if let id = focus.pinned, let f = g.facts(id, live: live, quota: quota, pinned: true) {
                FlowPinnedCard(f: f, session: f.open.flatMap { sid in m.sessions.first { $0.sessionId == sid } })
                    .transition(.opacity)
            }
        }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.16), value: focus.active)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.16), value: focus.pinned)
        .padding(UsageBoard.inset)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .glassCard()
        .onAppear { focus.graph = g }
        .onChange(of: g) { _, v in focus.graph = v }
        .onDisappear { focus.hover = nil; focus.pinned = nil; focus.graph = FlowGraph() }
    }

    /// What the board knows now of each open conversation, by its id; a forked Codex thread under the session it is
    /// counted in (its own thread first, when both are open).
    static func live(_ m: AppModel) -> [String: FlowLive] {
        var out: [String: FlowLive] = [:]
        let codex = UsageStore.shared.codexUse
        for s in m.sessions where !s.sessionId.isEmpty {
            let id = s.isCodex ? codex?.counted(in: s.sessionId) ?? s.sessionId : s.sessionId
            if s.isCodex, id != s.sessionId, out[id] != nil { continue }
            out[id] = FlowLive.make(s, card: m.card(for: s))
        }
        return out
    }

    /// Each Claude account's week as the quota panel says it, by account name.
    static func quota() -> [String: FlowQuota] {
        let store = UsageStore.shared
        var out: [String: FlowQuota] = [:]
        for (i, q) in store.claude.enumerated() {
            let line = QuotaLook.claude(q, resets: i < store.claudeResets.count ? store.claudeResets[i] : .init(), pace: nil)
            // The share and the time alone: the rows already name the share and the reset. Not read, or reset:
            // the panel's own words.
            if line.used != nil, let w = q.week {
                out[q.account] = FlowQuota(used: "\(w.percent)%", reset: CodexQuotaText.when(w.resetsAt))
            } else {
                out[q.account] = FlowQuota(used: line.value, reset: nil)
            }
        }
        return out
    }
}

private struct FlowColumns: View {
    let g: FlowGraph
    let lit: FlowLit?
    let active: String?
    let pinned: String?
    let facts: (String) -> FlowFacts?
    let animate: Bool
    @FocusState private var keyboard: String?

    var body: some View {
        GeometryReader { geo in
            let place = FlowPlace(width: geo.size.width, g: g)
            let curves = g.links.compactMap { l in place.curve(l).map { (l, $0.path, $0.length) } }
            let total = Double(max(g.total, 1))
            ZStack(alignment: .topLeading) {
                Canvas { ctx, _ in
                    // With a node pointed at, its chain is drawn last and bright; the other curves step back.
                    let order = curves.filter { lit?.links.contains($0.0.id) != true } + curves.filter { lit?.links.contains($0.0.id) == true }
                    for (l, p, _) in order {
                        let c = Color(nsColor: NSColor(hex: l.tint))
                        let share = Double(l.tok) / total
                        let on = lit?.links.contains(l.id)
                        let a = on == true ? 0.85 : on == false ? 0.07 : l.running ? 0.6 : 0.3
                        ctx.stroke(p, with: .color(c.opacity(a)), style: StrokeStyle(lineWidth: 1.2 + 2.4 * share.squareRoot() + (on == true ? 0.6 : 0), lineCap: .round))
                    }
                }
                .allowsHitTesting(false)
                if animate {
                    FlowLightLayer(links: curves.filter { $0.0.running }.map { l, p, len in
                        FlowLink(id: l.id, path: p, length: len, color: NSColor(hex: l.tint), delay: l.from.hasPrefix("a:") ? 0 : FlowClock.relay,
                                 weight: lit.map { $0.links.contains(l.id) ? 1 : 0.12 } ?? 1)
                    })
                    .allowsHitTesting(false)
                }
                ForEach(FlowGraph.Column.allCases, id: \.self) { c in
                    HStack {
                        Text([L("账号"), L("项目"), L("会话")][c.rawValue])
                        Spacer()
                        Text("\(g.head(c))").monospacedDigit()
                    }
                    .font(.system(size: 10.5, weight: .semibold)).foregroundStyle(Color.faint)
                    .frame(width: place.w[c.rawValue], height: 16, alignment: .leading)
                    .offset(x: place.x[c.rawValue])
                }
                ForEach(FlowGraph.Column.allCases, id: \.self) { c in
                    ForEach(g.nodes(c)) { n in
                        if let r = place.rects[n.id] {
                            let f = facts(n.id)
                            Button { FlowFocus.shared.pin(n.id) } label: {
                                FlowNode(n: n, share: Double(n.tok) / total, on: active == n.id, pinned: pinned == n.id)
                            }
                            .buttonStyle(.plain)
                            .focused($keyboard, equals: n.id)
                            .frame(width: r.width, height: r.height)
                            .opacity(lit.map { $0.nodes.contains(n.id) ? 1 : 0.28 } ?? 1)
                            .hovering { FlowFocus.shared.point(n.id, $0) }
                            .floatNote(f?.title ?? n.title, pinned == n.id ? [] : f?.lines ?? [])
                            .accessibilityElement(children: .combine)
                            .accessibilityHint((f?.lines ?? []).joined(separator: "\n"))
                            .accessibilityAddTraits(pinned == n.id ? [.isButton, .isSelected] : .isButton)
                            // Placed by padding, not offset: the hover sensor and the bubble's anchor are AppKit views and
                            // must sit where the node is drawn.
                            .padding(.leading, r.minX).padding(.top, r.minY)
                        }
                    }
                }
            }
        }
        .frame(height: FlowPlace.height(g))
        // The keyboard lights a chain the way the pointer does.
        .onChange(of: keyboard) { old, new in
            if let new { FlowFocus.shared.point(new, true) } else if let old { FlowFocus.shared.point(old, false) }
        }
    }
}

private struct FlowNode: View {
    let n: FlowGraph.Node
    let share: Double
    let on: Bool
    let pinned: Bool

    var body: some View {
        let c = Color(nsColor: NSColor(hex: n.tint))
        let shape = RoundedRectangle(cornerRadius: 9, style: .continuous)
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 6) {
                Circle().fill(c).frame(width: 7, height: 7).shadow(color: n.running ? c : .clear, radius: 4)
                Text(n.title).font(.system(size: 12, weight: .semibold)).lineLimit(1).truncationMode(.tail)
                Spacer(minLength: 4)
                Text(tokText(n.tok)).font(.system(size: 11.5).monospacedDigit()).foregroundStyle(.secondary).fixedSize()
            }
            HStack(spacing: 6) {
                Text(n.sub ?? "").lineLimit(1).truncationMode(.tail)
                if let s = n.source?.short { Text("· " + s).lineLimit(1).fixedSize() }
                Spacer(minLength: 4)
                Text(n.running ? L("在干活") : shareText(share)).fixedSize()
            }
            .font(.system(size: 10.5)).foregroundStyle(Color.faint)
            GeometryReader { g in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.primary.opacity(0.07))
                    Capsule().fill(c.opacity(0.85)).frame(width: max(2, g.size.width * min(1, share)))
                }
            }
            .frame(height: 2)
        }
        .padding(.horizontal, 10).padding(.vertical, 7)
        .background(shape.fill(Color.primary.opacity(0.045)))
        .background(shape.fill(c.opacity(on || pinned ? 0.14 : 0)))
        .overlay(shape.strokeBorder(on || pinned ? c.opacity(0.85) : n.running ? c.opacity(0.5) : Color.primary.opacity(0.08),
                                    lineWidth: pinned ? 1.5 : 1))
        .shadow(color: on || pinned ? c.opacity(0.35) : .clear, radius: 8)
        .opacity(n.rest ? 0.82 : 1)
        .contentShape(shape)
    }
}

/// The card held open under the map: what the pinned node is, and for an open conversation a way to it. The Structure
/// page holds a pinned conversation the same way (SessionChain.swift).
struct FlowPinnedCard: View {
    let f: FlowFacts
    let session: LiveSession?
    var unpin: () -> Void = { FlowFocus.shared.pinned = nil }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Image(systemName: "pin.fill").font(.system(size: 10)).foregroundStyle(.secondary).accessibilityHidden(true)
                Text(f.title).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                Spacer(minLength: 8)
                Button(L("取消钉住"), action: unpin).buttonStyle(.link).font(T.meta)
            }
            Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 14, verticalSpacing: 5) {
                ForEach(Array(f.rows.enumerated()), id: \.offset) { _, r in
                    GridRow {
                        Text(r.label).font(T.meta).foregroundStyle(Color.faint).gridColumnAlignment(.leading)
                        Text(r.value).font(T.small).lineLimit(2).fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            if let n = f.note { Text(n).font(T.small).foregroundStyle(.secondary).lineLimit(3).fixedSize(horizontal: false, vertical: true) }
            if let s = session { ShowSessionButton(s: s) }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            shape.fill(Color(nsColor: NSColor(hex: 0x10141b)))
            shape.fill(LinearGradient(colors: [Color.white.opacity(0.06), .clear], startPoint: .top, endPoint: .center))
        }
        .overlay(shape.strokeBorder(Color.primary.opacity(0.14)))
        .overlay(alignment: .top) {
            LinearGradient(colors: [.clear, Color(nsColor: NSColor(hex: 0xcfe0ff)).opacity(0.75), .clear], startPoint: .leading, endPoint: .trailing)
                .frame(height: 1).padding(.horizontal, 14)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(L("已钉住：\(f.title)"))
    }
}
