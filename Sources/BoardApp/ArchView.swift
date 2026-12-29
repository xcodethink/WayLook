import SwiftUI
import AppKit

// MARK: - Palette for the structure screen
// This screen is an instrument panel: always dark, glass panels, thin numerals, colour only on data.
// The data colours are the app's dark data colours, so one colour language runs through.

enum AP {
    static func hx(_ v: UInt32, _ a: Double = 1) -> Color { Color(nsColor: NSColor(hex: v)).opacity(a) }
    static let panel = Color.white.opacity(0.035)
    static let line = Color.white.opacity(0.075)
    static let ink = hx(0xecebe8)
    static let ink2 = hx(0xb5b3b0)   // light enough that ink3 can reach 4.5 : 1 and stay below it
    static let ink3 = hx(0x9a9894)   // ≥ 4.5 : 1 on the panels
    static let defect = hx(0xe26aaa)
    static let risk = hx(0x9178e6)
    static let busy = hx(0xd1d1d6)
    static func work(_ c: WorkClass?) -> Color {
        switch c {
        case .feature: return hx(0x3f86ee)
        case .defect: return defect
        case .risk: return hx(0x9178e6)
        case .debt: return hx(0x1ea2b0)
        case .pending: return hx(0x8fa03a)
        case .process: return hx(0x8a847d)
        case nil: return busy
        }
    }
    static let laneName = ["F": "前端", "M": "中端", "B": "后端", "S": "外部服务", "T": "测试", "O": "工具与部署"]  // not UI text: glossary key; shown through laneTitle
    /// A row's name on screen. `laneName` stays the Chinese word: the glossary table is keyed by it.
    static func laneTitle(_ lane: String) -> String {
        switch lane {
        case "F": return L("前端")
        case "M": return L("中端")
        case "B": return L("后端")
        case "S": return L("外部服务")
        case "T": return L("测试")
        case "O": return L("工具与部署")
        default: return lane
        }
    }
    static func laneSubTitle(_ lane: String) -> String {
        switch lane {
        case "F": return L("用户看到的")
        case "M": return L("接口与业务逻辑")
        case "B": return L("数据与存储")
        case "S": return L("代码直接调用的")
        default: return ""
        }
    }
    /// Headline numbers here have the one face of every page's headline numbers.
    static func big(_ s: CGFloat) -> Font { BigNumber.font(s) }
    static let label = Font.system(size: 10.5, weight: .semibold)
}

func wan(_ n: Int) -> String {
    if Lang.shared.isEnglish { return n >= 1_000_000 ? String(format: "%.1fM", Double(n) / 1e6) : n >= 10_000 ? String(format: "%.1fK", Double(n) / 1e3) : num(n) }
    // The other translations: the language's own short form.
    if !Lang.shared.isChinese {
        return n >= 10_000 ? n.formatted(.number.notation(.compactName).precision(.fractionLength(0...1)).locale(Lang.shared.locale)) : num(n)
    }
    return n >= 10_000 ? String(format: "%.1f 万", Double(n) / 10_000) : "\(n)"  // not UI text: number units for Chinese pages; English pages use K and M, the others their own short form
}

// MARK: - One level of the map, computed from the graph

struct LiveTag: Hashable {
    let sid: String
    let color: Color
    let now: Bool
}

struct LevelCard: Identifiable {
    enum Kind { case node, others, loose, service }
    let id: String
    let kind: Kind
    let lane: String
    let title: String
    let sub: String
    let members: [String]
    /// The package a module belongs to when the top level is drawn by module (two 「data」 told apart).
    var pkg: String? = nil
    var files = 0, loc = 0, churn = 0, fix = 0
    var canOpen = false
    var live: [LiveTag] = []

    /// What a screen reader says for the block: its name, its row, and the same numbers the picture shows.
    func spoken(live: Bool) -> String {
        [title, AP.laneTitle(lane), files > 0 ? L("\(num(files)) 个文件") : nil, churn > 0 ? L("改动 \(num(churn)) 次") : nil,
         fix > 0 ? L("其中修复 \(num(fix)) 次") : nil, live ? L("AI 正在改") : nil].compactMap { $0 }.joined(separator: L("，"))
    }
}

struct LevelEdge: Identifiable {
    var id: String { from + ">" + to }
    let from: String
    let to: String
    var n: Int
    var t: Int
    let toService: Bool
}

struct ArchLevel {
    let focus: ArchNode
    var lanes: [String: [LevelCard]] = [:]     // F M B S drawn; T O in the strip
    var edges: [LevelEdge] = []
    var cardOf: [String: String] = [:]        // node id -> card id
    var elsewhere: [(kid: String, sessions: [ArchLiveSession])] = []
    /// Files the AI wrote that are not code (docs, config, images): the map has no block for them. Top folder → files.
    var offMap: [(dir: String, files: Int)] = []
    var liveCards = 0
    /// The cards on this level holding a file the last code commit changed (ArchGraph.last).
    var lastBlocks: Set<String> = []
    /// For the files it changed outside this level, by name: the block under this level's nearest ancestor that holds the file.
    var lastAway: [String] = []

    /// Blocks per row before the rest fold into one card that counts them: as many as fit the map's width (4–8), so a
    /// narrow window does not squeeze the numbers off the blocks or push the row past the card.
    static func cap(forWidth w: CGFloat) -> Int { max(4, min(8, Int((w - ArchRowLayout.labelW) / 190))) }
    /// At most 6 service cards (5, and one that counts the rest), so the row fits the card and the domain names stay
    /// readable.
    static let svcCap = 6

    let kidIds: [String]

    /// First folder of a repo-relative path, or the root's label for a file at the top.
    static func topDir(_ rel: String) -> String {
        let parts = rel.split(separator: "/")
        return parts.count > 1 ? String(parts[0]) : L("根目录")
    }

    init(g: ArchGraph, focus fid: String, live: [ArchLiveSession], modules: Bool, cap: Int, expanded: (String) -> Bool) {
        let f = g.nodes[fid] ?? g.rootNode!
        focus = f
        let ov = modules ? g.overview.flatMap { $0.focus == f.id ? $0 : nil } : nil
        kidIds = ov?.kids ?? f.kids
        let kids = kidIds.compactMap { g.nodes[$0] }
        let hasDirs = kids.contains { !$0.isFile }
        let memberSet = Set(kidIds)
        /// The block on this level that holds node `nid`: a direct child, or with modules the member it sits in.
        func member(_ nid: String) -> String? {
            guard ov != nil else { return g.kid(of: f.id, containing: nid) }
            var cur: String? = nid
            var n = 0
            while let c = cur, n < 200 { if memberSet.contains(c) { return c }; cur = g.nodes[c]?.parent; n += 1 }
            return nil
        }
        /// For a module deeper than this level: the package it belongs to, so two 「lib」 can be told apart.
        func package(_ x: ArchNode) -> String? {
            guard ov != nil, x.parent != f.id, let top = g.kid(of: f.id, containing: x.id), let t = g.nodes[top] else { return nil }
            return t.name
        }

        // Where each session wrote, as children of this level.
        var tagsByKid: [String: [LiveTag]] = [:]
        var away: [String: [ArchLiveSession]] = [:]
        var notCode: [String: Set<String>] = [:]
        for s in live {
            let tag = LiveTag(sid: s.id, color: AP.work(s.card?.workClass), now: s.now)
            var seen = Set<String>()
            for w in s.writes.reversed() {
                let nid = g.nodeFor(rel: w.rel)
                if nid.isEmpty {
                    // Not a code file: name its top folder instead of calling the project root "elsewhere".
                    notCode[ArchLevel.topDir(w.rel), default: []].insert(w.rel)
                } else if let k = member(nid) {
                    if seen.insert(k).inserted { tagsByKid[k, default: []].append(tag) }
                } else {
                    // Outside this level: name the top-level block it sits in.
                    let top = g.kid(of: "", containing: nid) ?? nid
                    if seen.insert("away:" + top).inserted { away[top, default: []].append(s) }
                }
            }
        }
        elsewhere = away.map { ($0.key, $0.value) }.sorted { $0.kid < $1.kid }
        offMap = notCode.map { ($0.key, $0.value.count) }.sorted { ($0.files, $1.dir) > ($1.files, $0.dir) }

        func nodeCard(_ x: ArchNode) -> LevelCard {
            let size = x.isFile ? L("\(num(x.loc)) 行") : L("\(num(x.files)) 个文件 · \(wan(x.loc)) 行")
            var c = LevelCard(id: x.id, kind: .node, lane: x.layer, title: x.name,
                              sub: package(x).map { $0 + " · " + size } ?? x.desc ?? size, members: [x.id])
            c.files = x.files; c.loc = x.loc; c.churn = x.churn; c.fix = x.fix
            c.canOpen = x.canOpen
            c.live = tagsByKid[x.id] ?? []
            c.pkg = package(x)
            return c
        }
        func group(_ id: String, _ kind: LevelCard.Kind, _ lane: String, _ title: String, _ xs: [ArchNode]) -> LevelCard {
            var c = LevelCard(id: id, kind: kind, lane: lane, title: title,
                              sub: L("\(xs.reduce(0) { $0 + $1.files }) 个文件 · \(wan(xs.reduce(0) { $0 + $1.loc })) 行"), members: xs.map(\.id))
            c.files = xs.reduce(0) { $0 + $1.files }; c.loc = xs.reduce(0) { $0 + $1.loc }
            c.churn = xs.map(\.churn).max() ?? 0          // commits are not additive across blocks; show the busiest
            c.fix = xs.map(\.fix).max() ?? 0
            c.live = Array(Set(xs.flatMap { tagsByKid[$0.id] ?? [] }))
            return c
        }

        for lane in ["F", "M", "B", "T", "O"] {
            let inLane = kids.filter { $0.layer == lane }
            let loose = hasDirs ? inLane.filter(\.isFile) : []
            var blocks = inLane.filter { !hasDirs || !$0.isFile }.map(nodeCard)
            blocks.sort { a, b in
                (a.live.isEmpty ? 0 : 1, a.files, a.loc, b.title) > (b.live.isEmpty ? 0 : 1, b.files, b.loc, a.title)
            }
            var cards: [LevelCard] = []
            let strip = lane == "T" || lane == "O"
            let room = cap - (loose.isEmpty ? 0 : 1)
            if !strip, blocks.count > room, !expanded(lane) {
                cards = Array(blocks.prefix(room - 1))
                let rest = blocks.dropFirst(room - 1).compactMap { g.nodes[$0.id] }
                cards.append(group("others:\(lane)", .others, lane, L("其他 \(rest.count) 块"), rest))
            } else {
                cards = blocks
            }
            if !loose.isEmpty {
                cards.append(group("loose:\(lane)", .loose, lane, L("散落文件 \(loose.count) 个"), loose))
            }
            lanes[lane] = cards
            for c in cards { for mId in c.members { cardOf[mId] = c.id } }
        }
        liveCards = lanes.values.joined().filter { !$0.live.isEmpty }.count

        // External services this level calls.
        var svcCards: [LevelCard] = []
        let svcs = f.svc
        let svcCap = Self.svcCap
        let shown = svcs.count > svcCap ? Array(svcs.prefix(svcCap - 1)) : svcs
        for s in shown {
            var c = LevelCard(id: "svc:" + s.id, kind: .service, lane: "S", title: s.shownName, sub: s.shownKind + L(" · \(num(s.files)) 个文件"), members: [])
            c.files = s.files
            svcCards.append(c)
        }
        if svcs.count > shown.count {
            let rest = svcs.dropFirst(shown.count)
            var c = LevelCard(id: "svc:others", kind: .service, lane: "S", title: L("其他 \(rest.count) 个服务"),
                              sub: rest.prefix(3).map(\.shownName).joined(separator: L("、")), members: [])
            c.files = rest.reduce(0) { $0 + $1.files }
            svcCards.append(c)
        }
        lanes["S"] = svcCards
        let svcCardOf: [String: String] = Dictionary(uniqueKeysWithValues: svcs.map { s in
            (s.id, shown.contains(s) ? "svc:" + s.id : "svc:others")
        })

        // Links between blocks on this level (tests and tools are listed, not drawn).
        let co = cardOf
        let drawn: (String) -> Bool = { id in
            guard let c = co[id] else { return false }
            return !(c.hasPrefix("loose:T") || c.hasPrefix("loose:O") || c.hasPrefix("others:T") || c.hasPrefix("others:O"))
                && !["T", "O"].contains(g.nodes[id]?.layer ?? "")
        }
        var agg: [String: LevelEdge] = [:]
        for e in (ov?.edges ?? f.edges) where drawn(e.a) && drawn(e.b) {
            guard let a = cardOf[e.a], let b = cardOf[e.b], a != b else { continue }
            agg[a + ">" + b, default: LevelEdge(from: a, to: b, n: 0, t: 0, toService: false)].n += e.n
            agg[a + ">" + b]!.t += e.t
        }
        for k in kids where drawn(k.id) {
            guard let a = cardOf[k.id] else { continue }
            for s in k.svc {
                guard let b = svcCardOf[s.id] else { continue }
                agg[a + ">" + b, default: LevelEdge(from: a, to: b, n: 0, t: 0, toService: true)].n += s.files
            }
        }
        edges = agg.values.sorted { $0.id < $1.id }

        // The last code commit, the same way: the cards here that hold one of its files; for a file outside this level,
        // the block beside this one's ancestors that holds it (from 「ui」, a change in 「db」 next to it reads 「db」).
        if let l = g.last {
            var away = Set<String>()
            for rel in l.files {
                let nid = g.nodeFor(rel: rel)
                if nid.isEmpty { continue }
                if let k = member(nid), let c = cardOf[k] { lastBlocks.insert(c); continue }
                var up = f.parent, n = 0
                while let p = up, n < 200 {
                    if let k = g.kid(of: p, containing: nid), let t = g.nodes[k] { away.insert(t.name); break }
                    up = g.nodes[p]?.parent; n += 1
                }
            }
            lastAway = away.sorted()
        }
    }

    /// The layer count in the map card's title: the columns that hold something.
    var laneCount: Int { ["F", "M", "B", "S"].filter { !(lanes[$0] ?? []).isEmpty }.count }
    var blockCount: Int { kidIds.count }
    var refs: Int { edges.filter { !$0.toService }.reduce(0) { $0 + $1.n } }
}

// MARK: - Screen

struct ArchScreen: View {
    let repo: RepoState
    @Environment(AppModel.self) private var m
    private var store: ArchStore { ArchStore.shared }

    var body: some View {
        Group {
            if let g = store.graphs[repo.id] {
                // What the AIs are doing here is worked out against the clock in this thin view; the page below is
                // worked out again only when that comes out differently (ArchBody ==).
                ArchBody(repo: repo, g: g, live: ArchStore.live(m, repo), commanding: ArchSeen.commanding(m, repo)).equatable()
            } else if let e = store.errors[repo.id] {
                VStack(spacing: 10) {
                    Image(systemName: "exclamationmark.triangle").font(.system(size: 26, weight: .light))
                    Text(e).font(T.body)
                    Button(L("再试一次")) { store.ensure(repo, force: true) }
                }.foregroundStyle(AP.ink2)
            } else {
                VStack(spacing: 10) {
                    Text(L("正在读代码，画结构图…")).font(T.section).foregroundStyle(AP.ink)
                    Text(L("只读：按 git 里登记的文件分析，不改项目里的任何文件。")).font(T.small).foregroundStyle(AP.ink2)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(alignment: .top) { EdgeLight() }      // the light along the top edge, as on the other pages
        .task(id: repo.commits.first?.id ?? "none") { store.ensure(repo) }
    }
}

extension ArchLiveSession: Equatable {
    static func == (a: Self, b: Self) -> Bool {
        a.id == b.id && a.session === b.session && a.card == b.card && a.now == b.now
            && a.writes.map(\.rel) == b.writes.map(\.rel) && a.writes.map(\.time) == b.writes.map(\.time)
    }
}

/// The structure page. Equal when given the same graph (a new one is only ever put in whole, with its own time) and the
/// same live work; what it reads from the stores itself still updates it as usual.
struct ArchBody: View, Equatable {
    let repo: RepoState
    let g: ArchGraph
    let live: [ArchLiveSession]
    /// Busy conversations here that ran a command a short while ago (ArchSeen.commanding).
    let commanding: Int
    @Environment(AppModel.self) private var m
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hover: String?
    private var store: ArchStore { ArchStore.shared }

    static func == (a: Self, b: Self) -> Bool {
        a.repo === b.repo && a.g.head == b.g.head && a.g.generatedAt == b.g.generatedAt && a.live == b.live && a.commanding == b.commanding
    }

    var body: some View {
        let fid = store.focusId(repo)
        GeometryReader { geo in
            let mapW = max(geo.size.width - 94, 700)   // page padding 26 × 2 + card padding 20 × 2, minus 2
            let level = ArchLevel(g: g, focus: fid, live: live, modules: !store.byPackage.contains(repo.id), cap: ArchLevel.cap(forWidth: mapW)) { lane in
                store.expanded.contains("\(repo.id)|\(fid)|\(lane)|\(store.byPackage.contains(repo.id) ? "p" : "m")")
            }
            let info = archBlockLive(level: level, g: g, live: live, m: m)
            ScrollView(.vertical) {
                VStack(alignment: .leading, spacing: 14) {
                    header(level)
                    ArchStatusCards(repo: repo, g: g, live: live)
                    mapCard(level, info, width: mapW)
                    ArchNumberStrip(repo: repo, g: g, level: level, live: live)
                    HStack(alignment: .top, spacing: 14) {
                        ArchInspector(repo: repo, g: g, level: level, live: live)
                            .padding(20).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading).archGlass()
                        DiagnosticsPanel(repo: repo, g: g, level: level, live: live)
                            .padding(20).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading).archGlass()
                    }
                    .fixedSize(horizontal: false, vertical: true)   // both cards end on the same line
                    strip(level)
                }
                // The window itself is the glass (WindowBackdrop), so no window-in-a-window here. No drop shadow:
                // a blurred shadow round this tall panel is re-blurred every frame while the pulses animate.
                .padding(.horizontal, 26).padding(.bottom, 26)
            }
        }
        .id(repo.id + "|" + fid)
    }

    private func open(_ cardId: String, _ level: ArchLevel) {
        if cardId.hasPrefix("others:") {
            let lane = String(cardId.dropFirst(7))
            store.expanded.insert("\(repo.id)|\(level.focus.id)|\(lane)|\(store.byPackage.contains(repo.id) ? "p" : "m")")
        } else if let n = g.nodes[cardId], n.canOpen {
            store.setFocus(repo, g.through(cardId))
        } else {
            store.select(repo, cardId)
        }
    }

    /// Left of the map card's top line: the title, the counts and, on the overview, how blocks are split.
    @ViewBuilder private func mapTitle(_ level: ArchLevel) -> some View {
        Text(L("系统结构")).font(.system(size: 15, weight: .semibold)).foregroundStyle(AP.ink)
        Text(L("\(level.laneCount) 层 · \(level.blockCount) 块 · \(num(level.refs)) 处块之间的引用")).font(.system(size: 11.5)).foregroundStyle(AP.ink3).explain("引用")  // not UI text: glossary key
        if g.overview?.focus == level.focus.id {
            Picker(L("怎么分块"), selection: Binding(get: { store.byPackage.contains(repo.id) },
                                                 set: { p in if p { store.byPackage.insert(repo.id) } else { store.byPackage.remove(repo.id) }; store.select(repo, nil) })) {
                Text(L("按模块")).tag(false)
                Text(L("按包")).tag(true)
            }
            .pickerStyle(.segmented).labelsHidden().fixedSize()
            .help(L("按模块：大的包拆开到 services、db、routes 这一级，每块写明属于哪个包；按包：只画最上面一级目录。"))
        }
        Toggle(isOn: Binding(get: { store.lastOn.contains(repo.id) },
                             set: { on in if on { store.lastOn.insert(repo.id) } else { store.lastOn.remove(repo.id) } })) {
            Label(L("最近一次改动"), systemImage: "clock.arrow.circlepath")
        }
        .toggleStyle(.button).fixedSize()
        .disabled(g.last == nil)
        .help(g.last == nil ? L("近 \(g.days) 天没有改到图上代码的提交。") : L("点亮最近一次改到代码的提交改过的块；再点一下关掉。"))
    }

    /// While the last-change button is on: which commit it was and where on this level it landed.
    @ViewBuilder private func lastLine(_ level: ArchLevel) -> some View {
        if store.lastOn.contains(repo.id), let l = g.last {
            let rows = Set(["F", "M", "B"].flatMap { level.lanes[$0] ?? [] }.map(\.id))
            let lit = level.lastBlocks.intersection(rows).count
            let place = lit == 1 ? L("这一层亮着 1 块") : lit > 0 ? L("这一层亮着 \(num(lit)) 块")
                : !level.lastAway.isEmpty ? L("这一层没有被改到的块，改的在 \(level.lastAway.prefix(3).joined(separator: L("、")))")
                : !level.lastBlocks.isEmpty ? L("这一层只改了测试或工具，在下面的条里")
                : L("这一层没有被改到的块")
            VStack(alignment: .leading, spacing: 3) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Circle().fill(AP.blue).frame(width: 7, height: 7)
                    CommitTitle(subject: l.subject, font: .system(size: 13, weight: .semibold)).foregroundStyle(AP.ink)
                    ClockText { now in "\(l.hash) · \(ago(l.time, now))" }.font(.system(size: 11, design: .monospaced)).foregroundStyle(AP.ink2)
                }
                Text(place + (l.more > 0 ? L("（它还改了 \(num(l.more)) 个代码文件，没算进来）") : "")
                     + (l.skipped == 1 ? L("；之后还有 1 个提交只改了文档、设置或删了文件")
                        : l.skipped > 1 ? L("；之后还有 \(num(l.skipped)) 个提交只改了文档、设置或删了文件") : ""))
                    .font(T.small).foregroundStyle(AP.ink2).fixedSize(horizontal: false, vertical: true)
            }
            .accessibilityElement(children: .combine)
        }
    }

    /// Right of the map card's top line: what the AIs are changing on this map, as far as the page can see.
    @ViewBuilder private func mapChip(live liveN: Int, bad anyBad: Bool) -> some View {
        if anyBad { ArchChip(text: L("有 AI 改到计划外或范围外"), tone: .bad, dot: true) }
        else if liveN > 0 { ArchChip(text: L("AI 正在改 \(liveN) 块 · 都在范围内"), tone: .live, dot: true) }
        // Nothing seen is not nothing happening: a conversation running commands may be changing files (ArchSeen).
        else { ArchChip(text: ArchSeen.quiet(commanding: commanding)) }
    }

    /// The System map card: title and counts, the one-line summary, the rows, the legend.
    private func mapCard(_ level: ArchLevel, _ info: [String: BlockLive], width: CGFloat) -> some View {
        let liveN = info.filter { $0.value.now }.count
        let anyBad = info.values.contains { $0.bad }
        return VStack(alignment: .leading, spacing: 12) {
            // One line when it fits; otherwise the sentence on the right takes the line below, so it is not cut short.
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .firstTextBaseline, spacing: 10) { mapTitle(level); Spacer(); mapChip(live: liveN, bad: anyBad) }
                VStack(alignment: .leading, spacing: 8) {
                    HStack(alignment: .firstTextBaseline, spacing: 10) { mapTitle(level); Spacer() }
                    mapChip(live: liveN, bad: anyBad)
                }
            }
            hotLine(level)
            lastLine(level)
            ScrollView(.horizontal, showsIndicators: false) {
                ArchRowMap(level: level, width: width, selected: store.selected[repo.id], hover: $hover,
                           animate: !reduceMotion && liveN > 0, liveInfo: info,
                           last: store.lastOn.contains(repo.id) && g.last != nil ? level.lastBlocks : nil,
                           onSelect: { store.select(repo, $0) }, onOpen: { open($0, level) })
                    .padding(.vertical, 6)
            }
            ArchLegend(days: g.days)
        }
        .padding(20)
        .archGlass()
    }

    // Breadcrumb + where the numbers come from. One line when both halves fit; otherwise the read-out line and the
    // button go under the breadcrumb, so neither is pressed into a column of single words.
    private func header(_ level: ArchLevel) -> some View {
        LineOrStack(spacing: 16, lineSpacing: 8, lastAtEnd: true) {
            crumbs(level)
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                ClockText { now in
                    let read = g.generatedAt.map { ago($0, now) } ?? "", secs = String(format: "%.1f", Double(g.ms) / 1000)
                    return g.head.isEmpty
                        ? L("还没有提交 · \(read)读出 · \(num(g.codeFiles)) 个代码文件 · \(num(g.fileEdges)) 条文件间引用 · 用时 \(secs) 秒")
                        : L("按提交 \(g.head.prefix(7)) 读出 · \(read) · \(num(g.codeFiles)) 个代码文件 · \(num(g.fileEdges)) 条文件间引用 · 用时 \(secs) 秒")
                }
                    .font(T.meta).foregroundStyle(AP.ink)   // top-right row sits under the key light: primary ink keeps it ≥ 4.5 : 1
                    .help(L("只统计 git 里登记的代码文件；还没提交的新文件不在图上。相对路径的引用解析到 \(num(g.relResolved))/\(num(g.relResolved + g.relUnresolved))。"))
                Button { store.ensure(repo, force: true) } label: {
                    Label(store.running.contains(repo.id) ? L("分析中") : L("重新分析"), systemImage: "arrow.clockwise").font(T.meta).roomy(6)
                }
                .buttonStyle(.plain).foregroundStyle(AP.ink).disabled(store.running.contains(repo.id)).fixedSize()
            }
        }
        .padding(.horizontal, 4).padding(.top, 18).padding(.bottom, 2)
    }

    private func crumbs(_ level: ArchLevel) -> some View {
        let chain = g.chain(level.focus.id)
        return HStack(spacing: 6) {
            Image(systemName: "point.3.connected.trianglepath.dotted").font(.system(size: 13, weight: .medium)).foregroundStyle(AP.ink).padding(.trailing, 4)
            ForEach(Array(chain.enumerated()), id: \.element.id) { i, n in
                if i > 0 { Image(systemName: "chevron.right").font(.system(size: 9, weight: .semibold)).foregroundStyle(AP.ink3).flipsForRightToLeftLayoutDirection(true) }
                Button { store.setFocus(repo, n.id) } label: {
                    Text(n.id.isEmpty ? repo.name : n.name).lineLimit(1)
                        .font(.system(size: 13, weight: i == chain.count - 1 ? .semibold : .regular))
                        .foregroundStyle(i == chain.count - 1 ? AP.ink : AP.ink2).roomy()
                }.buttonStyle(.plain)
            }
            if chain.count > 1 {
                Button {
                    // Up past a level that only holds the wrapper this one came through (a package with just 「src」).
                    var i = chain.count - 2
                    while i > 0, g.through(chain[i].id) == level.focus.id { i -= 1 }
                    store.setFocus(repo, chain[i].id)
                } label: {
                    Label(L("上一层"), systemImage: "arrow.up.left").font(T.meta).roomy(6)
                }.buttonStyle(.plain).foregroundStyle(AP.ink2).padding(.leading, 8).fixedSize()
            }
            // The chip gives way first and is cut at its end; the version card below says the same in full, and so
            // does the tooltip.
            if let a = repo.contract?.active {
                let text = L("当前版本 \(a.id) \(a.title ?? "")") + " · " + (repo.itemCount?.stage ?? L("已定版，在做"))
                ArchChip(text: text).help(text).padding(.leading, 10).layoutPriority(-1)
            } else if let d = repo.contract?.draft {
                ArchChip(text: L("版本 \(d.id) 还是草稿"), tone: .amber).padding(.leading, 10).layoutPriority(-1)
            }
        }
    }

    /// The one sentence a reader needs before the picture: where the fixes pile up, and what the AI is touching.
    @ViewBuilder private func hotLine(_ level: ArchLevel) -> some View {
        let blocks = ["F", "M", "B"].flatMap { level.lanes[$0] ?? [] }.filter { $0.kind == .node }
        let hot = blocks.max { ($0.fix, $0.churn) < ($1.fix, $1.churn) }
        let livers = blocks.filter { !$0.live.isEmpty }
        VStack(alignment: .leading, spacing: 8) {
            if let hot, hot.fix > 0, level.focus.fix > 0 {
                Button { store.select(repo, hot.id); SendCenter.shared.draft = ArchCommand.fix.draft(repo: repo, node: g.nodes[hot.id]) } label: {
                    HStack(spacing: 8) {
                        Circle().fill(AP.defect).frame(width: 7, height: 7)
                        Text(L("修 bug 最集中：\(hot.title)")).font(.system(size: 13, weight: .semibold)).foregroundStyle(AP.ink)
                        Text(L("近 \(g.days) 天 \(num(hot.fix)) 次修复提交，这一层一共 \(num(level.focus.fix)) 次")).font(T.small).foregroundStyle(AP.ink2)
                        Text(L("看修复指令 ›")).font(T.small).foregroundStyle(AP.defect)
                    }
                    .roomy()
                }.buttonStyle(.plain)
            }
            if !livers.isEmpty {
                HStack(spacing: 8) {
                    Circle().fill(AP.busy).frame(width: 7, height: 7)
                    Text(L("AI 正在改：") + livers.map(\.title).joined(separator: L("、"))).font(.system(size: 13, weight: .semibold)).foregroundStyle(AP.ink)
                }
            }
            if !level.offMap.isEmpty {
                HStack(spacing: 8) {
                    Circle().stroke(AP.busy, lineWidth: 1.2).frame(width: 7, height: 7)
                    Text(L("AI 改的不是代码，结构图里没有对应的块：") + level.offMap.prefix(4).map { L("\($0.dir) \($0.files) 个文件") }.joined(separator: L("、")))
                        .font(T.small).foregroundStyle(AP.ink2)
                }
                .help(L("结构图只画代码文件。文档、配置、图片这类改动在右侧详情的「改过的文件」里能看到。"))
            }
            if !level.elsewhere.isEmpty {
                HStack(spacing: 8) {
                    Circle().stroke(AP.busy, lineWidth: 1.2).frame(width: 7, height: 7)
                    Text(L("这一层以外 AI 也在改：")).font(T.small).foregroundStyle(AP.ink2)
                    ForEach(level.elsewhere, id: \.kid) { e in
                        WordButton(g.nodes[e.kid]?.name ?? (e.kid.isEmpty ? L("项目根目录") : e.kid)) {
                            store.setFocus(repo, g.nodes[e.kid]?.parent ?? "")
                        }.font(T.small).foregroundStyle(AP.ink)
                    }
                }
            }
        }
    }

    @ViewBuilder private func strip(_ level: ArchLevel) -> some View {
        let cards = (level.lanes["T"] ?? []) + (level.lanes["O"] ?? [])
        if !cards.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                Text(L("测试与工具 · 不画连线，点开看")).font(AP.label).tracking(0.6).foregroundStyle(AP.ink3)
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 190), spacing: 8)], alignment: .leading, spacing: 8) {
                    ForEach(cards) { c in
                        let sel = store.selected[repo.id] == c.id
                        Button { store.select(repo, c.id) } label: {
                            HStack(spacing: 8) {
                                Text(AP.laneTitle(c.lane)).font(.system(size: 10, weight: .semibold)).foregroundStyle(AP.ink3)
                                Text(c.title).font(T.small).foregroundStyle(AP.ink).lineLimit(1)
                                Spacer(minLength: 4)
                                Text("\(c.files)").font(T.meta.monospacedDigit()).foregroundStyle(AP.ink3)
                                if !c.live.isEmpty { Circle().fill(c.live[0].color).frame(width: 6, height: 6) }
                            }
                            .padding(.horizontal, 10).padding(.vertical, 7)
                            .background(Color.white.opacity(sel ? 0.07 : 0.03), in: RoundedRectangle(cornerRadius: 8))
                            .overlay(RoundedRectangle(cornerRadius: 8).stroke(sel ? AP.blue : AP.glassLine, lineWidth: sel ? 1.5 : 1))
                        }
                        .buttonStyle(.plain)
                        .simultaneousGesture(TapGesture(count: 2).onEnded { open(c.id, level) })
                    }
                }
            }
        }
    }
}

// MARK: - System overview
// The whole project, or the block selected on the map: files, lines of code, languages. Ready-made instructions are on
// the Now page (beside each session's progress) and in the menu here; the other half is Diagnostics (Diagnostics.swift).

struct ArchInspector: View {
    let repo: RepoState
    let g: ArchGraph
    let level: ArchLevel
    let live: [ArchLiveSession]
    @Environment(AppModel.self) private var m
    private var store: ArchStore { ArchStore.shared }

    var body: some View {
        let sel = store.selected[repo.id]
        VStack(alignment: .leading, spacing: 18) {
            head(sel)
            if let sel, sel.hasPrefix("svc:") {
                serviceView(sel)
            } else if let sel, sel.hasPrefix("others:") || sel.hasPrefix("loose:") {
                groupView(sel)
            } else if let n = g.nodes[sel ?? level.focus.id] {
                nodeView(n, isLevel: sel == nil)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// Instructions are about a block of code: the selected one, else this whole level.
    private func head(_ sel: String?) -> some View {
        let n = sel.flatMap { g.nodes[$0] } ?? level.focus
        let title = Text(L("系统概况")).font(.system(size: 15, weight: .semibold)).foregroundStyle(AP.ink).lineLimit(1)
        let menu = Menu {
            Section(L("针对\(n.id.isEmpty ? L("整个 \(repo.name)") : L("「\(n.name)」"))")) { ArchCommandButtons(repo: repo, node: n) }
        } label: { Label(L("发指令"), systemImage: "paperplane") }
            .menuStyle(.button).fixedSize()
            .help(L("验收、查 bug、模拟测试、安全审计、找差距。先让你看全文和去处，点发送才走。"))
        let hint = Text(L("点地图上任意一块，就只看那一块")).font(.system(size: 11.5)).foregroundStyle(AP.ink3)
        let back = WordButton(L("看回整体")) { store.select(repo, nil) }.font(.system(size: 11.5)).foregroundStyle(AP.ink2)
        // Title, hint and menu on one line when they fit; otherwise the hint goes under the title.
        return ViewThatFits(in: .horizontal) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                title
                if sel == nil { hint.lineLimit(1) } else { back }
                Spacer(minLength: 8)
                menu
            }
            VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .firstTextBaseline, spacing: 8) { title; Spacer(minLength: 8); menu }
                if sel == nil { hint.fixedSize(horizontal: false, vertical: true) } else { back }
            }
        }
    }

    private func section<C: View>(_ title: String, @ViewBuilder _ c: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(AP.label).tracking(0.6).foregroundStyle(AP.ink3)
            c()
        }
    }

    @ViewBuilder private func nodeView(_ n: ArchNode, isLevel: Bool) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Text(AP.laneTitle(n.layer)).font(.system(size: 10.5, weight: .semibold)).foregroundStyle(AP.ink)
                    .padding(.horizontal, 7).padding(.vertical, 2).background(Color.white.opacity(0.08), in: Capsule()).explain(AP.laneName[n.layer] ?? "")
                Text(isLevel ? L("这一层整体 · \(n.kindText)") : n.kindText).font(T.meta).foregroundStyle(AP.ink3)
            }
            Text(n.id.isEmpty ? repo.name : n.name).font(.system(size: 19, weight: .semibold)).foregroundStyle(AP.ink)
            if !n.id.isEmpty { Text(n.id).font(.system(size: 11, design: .monospaced)).foregroundStyle(AP.ink3).textSelection(.enabled).lineLimit(2) }
            if let d = n.desc { Text(d).font(T.small).foregroundStyle(AP.ink2).fixedSize(horizontal: false, vertical: true) }
            if !isLevel && n.canOpen {
                let into = g.nodes[g.through(n.id)] ?? n
                Button { store.setFocus(repo, into.id) } label: {
                    Label(L("拆开看里面的 \(into.kids.count) 块"), systemImage: "square.split.2x2").font(T.small).roomy()
                }.buttonStyle(.plain).foregroundStyle(AP.ink).padding(.top, 4)
            }
        }

        let mine = live.filter { s in s.writes.contains { w in let id = g.nodeFor(rel: w.rel); return id == n.id || g.chain(id).contains { $0.id == n.id } } }
        if !mine.isEmpty {
            section(L("现在谁在改这里")) {
                ForEach(mine) { s in
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 6) {
                            Circle().fill(s.now ? AP.work(s.card?.workClass) : .clear).overlay(Circle().stroke(AP.work(s.card?.workClass), lineWidth: 1.2)).frame(width: 7, height: 7)
                            Text(s.title).font(.system(size: 12.5, weight: .semibold)).foregroundStyle(AP.ink).lineLimit(2)
                        }
                        Text([s.typeText, s.planText, s.card?.channel.map { L("频道 ") + $0 }, s.card?.currentStep.map { L("第 \($0.index) 步 \($0.name)") }]
                            .compactMap { $0 }.joined(separator: " · "))
                            .font(T.meta).foregroundStyle(AP.ink2).fixedSize(horizontal: false, vertical: true)
                        let ws = s.writes.filter { w in let id = g.nodeFor(rel: w.rel); return id == n.id || g.chain(id).contains { $0.id == n.id } }
                        ForEach(Array(ws.suffix(4).reversed().enumerated()), id: \.offset) { _, w in
                            HStack(spacing: 6) {
                                Text(w.rel).font(.system(size: 10.5, design: .monospaced)).foregroundStyle(AP.ink2).lineLimit(1).truncationMode(.head)
                                Spacer(minLength: 4)
                                ClockText { now in ago(w.time, now) }.font(T.meta).foregroundStyle(AP.ink3)
                            }
                        }
                        if s.card == nil { Text(s.session.isCodex ? L("Codex 会话不登记任务卡，看不出它在做计划里的哪一项") : L("这个会话没有登记任务卡，看不出它在做计划里的哪一项")).font(T.meta).foregroundStyle(AP.ink3) }
                    }
                    .padding(10).background(AP.panel, in: RoundedRectangle(cornerRadius: 10))
                }
            }
        }

        VStack(alignment: .leading, spacing: 18) {
            let langs = n.langs.isEmpty ? "—" : L("\(n.langs.count) 种")
            // The labels below are also the keys of the term list; numbers() puts them in the page's language.
            numbers([("代码文件", n.files.formatted(.number.locale(Lang.shared.locale)), AP.ink), ("代码行", wan(n.loc), AP.ink), ("测试文件", n.tests.formatted(.number.locale(Lang.shared.locale)), AP.ink),  // not UI text: glossary key; numbers() translates it for display
                     n.isFile ? ("最后改动", n.last.map { ago($0, m.tick) } ?? "—", AP.ink) : ("编程语言", langs, AP.ink)], size: 24)  // not UI text: glossary key; numbers() translates it for display
            if !n.langs.isEmpty { section(L("用了哪些语言（按代码行）")) { languages(n) } }
            section(L("近 \(g.days) 天")) {
                numbers([("次改动", "\(n.churn)", AP.ink), ("次修 bug", "\(n.fix)", n.fix > 0 ? AP.defect : AP.ink),  // not UI text: glossary key; numbers() translates it for display
                         ("次安全相关", "\(n.sec)", n.sec > 0 ? AP.risk : AP.ink), ("处 TODO（现在）", "\(n.todo)", AP.ink)], size: 20)  // not UI text: glossary key; numbers() translates it for display
            }
        }

        if !n.why.isEmpty {
            section(L("为什么算\(AP.laneTitle(n.layer))（按文件位置和写法推断）")) {
                mixBar(n)
                ForEach(Array(n.why.prefix(4).enumerated()), id: \.offset) { _, w in
                    HStack { Text(ToolWords.shown(w.0)).font(T.small).foregroundStyle(AP.ink2); Spacer(); Text(L("\(w.1) 个文件")).font(T.meta.monospacedDigit()).foregroundStyle(AP.ink3) }
                }
            }
        }

        links(n)

        if !n.svc.isEmpty {
            let key = "\(repo.id)|svc|\(n.id)", open = store.expanded.contains(key), cap = isLevel ? 8 : 4
            section(L("外部服务（\(n.svc.count)）")) {
                ForEach(open ? n.svc : Array(n.svc.prefix(cap))) { s in
                    VStack(alignment: .leading, spacing: 1) {
                        HStack { Text(s.shownName).font(T.small).foregroundStyle(AP.ink); Spacer(); Text(L("\(num(s.files)) 个文件")).font(T.meta.monospacedDigit()).foregroundStyle(AP.ink3) }
                        Text(s.shownKind + " · " + ToolWords.shown(s.how)).font(T.meta).foregroundStyle(AP.ink3)
                    }
                }
                if n.svc.count > cap {
                    WordButton(open ? L("收起") : L("还有 \(n.svc.count - cap) 个，全部展开")) {
                        if open { store.expanded.remove(key) } else { store.expanded.insert(key) }
                    }.font(T.small).foregroundStyle(AP.ink2)
                }
            }
        }
    }

    private func numbers(_ cells: [(String, String, Color)], size: CGFloat) -> some View {
        HStack(alignment: .top, spacing: 10) {
            ForEach(Array(cells.enumerated()), id: \.offset) { _, c in
                VStack(alignment: .leading, spacing: 1) {
                    Text(c.1).font(AP.big(size)).foregroundStyle(c.2).fixedSize()   // a cut number is a wrong number
                    // Up to three lines, so long labels show whole.
                    Text(L(Words(stringLiteral: c.0))).font(T.meta).foregroundStyle(AP.ink3)
                        .lineLimit(3).fixedSize(horizontal: false, vertical: true).explain(c.0)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    /// One bar and one row per language; from the sixth on they are added up, so the colours stay telling.
    private func languages(_ n: ArchNode) -> some View {
        var rows = n.langs.map { (name: $0.name, files: $0.files, loc: $0.loc) }
        if rows.count > 6 {
            let rest = rows[5...]
            rows = rows[..<5] + [(L("其他 \(rest.count) 种"), rest.reduce(0) { $0 + $1.files }, rest.reduce(0) { $0 + $1.loc })]
        }
        let tints = [AP.blue, AP.live, AP.amber, AP.risk, AP.defect, AP.ink3]
        let total = max(1, rows.reduce(0) { $0 + $1.loc })
        return VStack(alignment: .leading, spacing: 8) {
            GeometryReader { geo in
                let room = geo.size.width - CGFloat(rows.count - 1) * 2, least: CGFloat = 4
                let raw = rows.map { max(least, room * CGFloat($0.loc) / CGFloat(total)) }, sum = max(1, raw.reduce(0, +))
                HStack(spacing: 2) {
                    ForEach(Array(rows.enumerated()), id: \.offset) { i, _ in Rectangle().fill(tints[i]).frame(width: raw[i] * room / sum) }
                }
            }
            .frame(height: 6).clipShape(Capsule()).accessibilityHidden(true)
            Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 5) {
                ForEach(Array(rows.enumerated()), id: \.offset) { i, r in
                    let p = Double(r.loc) / Double(total) * 100
                    GridRow {
                        HStack(spacing: 7) {
                            RoundedRectangle(cornerRadius: 2).fill(tints[i]).frame(width: 8, height: 8)
                            Text(r.name).font(T.small).foregroundStyle(AP.ink)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        Text(L("\(r.files.formatted(.number.locale(Lang.shared.locale))) 个文件")).font(T.meta.monospacedDigit()).foregroundStyle(AP.ink2).gridColumnAlignment(.trailing)
                        Text(L("\(wan(r.loc)) 行")).font(T.meta.monospacedDigit()).foregroundStyle(AP.ink2).gridColumnAlignment(.trailing)
                        Text(p < 0.1 ? "<0.1%" : String(format: "%.1f%%", p)).font(T.meta.monospacedDigit()).foregroundStyle(AP.ink).gridColumnAlignment(.trailing)
                    }
                }
            }
        }
    }

    private func mixBar(_ n: ArchNode) -> some View {
        let order = ["F", "M", "B", "T", "O"]
        let total = max(1, order.reduce(0) { $0 + (n.mix[$1] ?? 0) })
        return VStack(alignment: .leading, spacing: 4) {
            GeometryReader { geo in
                HStack(spacing: 2) {
                    ForEach(order, id: \.self) { k in
                        let v = n.mix[k] ?? 0
                        if v > 0 {
                            Rectangle().fill(Color.white.opacity(k == n.layer ? 0.7 : 0.18))
                                .frame(width: max(2, (geo.size.width - 8) * CGFloat(v) / CGFloat(total)))
                        }
                    }
                }
            }
            .frame(height: 4).clipShape(Capsule())
            Text(order.compactMap { k in (n.mix[k] ?? 0) > 0 ? "\(AP.laneTitle(k)) \(Int((Double(n.mix[k] ?? 0) / Double(total) * 100).rounded()))%" : nil }.joined(separator: " · ") + L("（按行数）"))
                .font(T.meta).foregroundStyle(AP.ink3)
        }
    }

    @ViewBuilder private func links(_ n: ArchNode) -> some View {
        let outs = n.out.sorted { ($0.value, $1.key) > ($1.value, $0.key) }
        let ins = n.inn.sorted { ($0.value, $1.key) > ($1.value, $0.key) }
        if !outs.isEmpty {
            section(L("它在用谁（\(outs.count)）")) {
                ForEach(outs.prefix(6), id: \.key) { k, v in linkRow(target: k, count: v, edge: g.edge(from: n.id, to: k), from: n.id) }
            }
        }
        if !ins.isEmpty {
            section(L("谁在用它（\(ins.count)）")) {
                ForEach(ins.prefix(6), id: \.key) { k, v in linkRow(target: k, count: v, edge: g.edge(into: n.id, from: k), from: nil, inbound: n.id) }
            }
        }
    }

    private func linkRow(target: String, count: Int, edge: ArchEdge?, from: String?, inbound: String? = nil) -> some View {
        let name = g.nodes[target].map { $0.id.isEmpty ? repo.name : $0.name } ?? target
        // Keep only the file pairs that really start (or end) inside the selected block.
        let inside: (String) -> Bool = { p in
            guard let x = from ?? inbound else { return true }
            return x.isEmpty || p == x || p.hasPrefix(x + "/")
        }
        let pairs = (edge?.pairs ?? []).filter { $0.count == 2 && inside(from != nil ? $0[0] : $0[1]) }
        let testOnly = edge.map { $0.t >= $0.n && $0.n > 0 } ?? false
        return VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 6) {
                WordButton(name) { focusOn(target) }.font(.system(size: 12.5, weight: .semibold)).foregroundStyle(AP.ink)
                if testOnly { Text(L("只有测试在用")).font(T.meta).foregroundStyle(AP.ink3) }
                Spacer()
                Text(L("\(num(count)) 处引用")).font(T.meta.monospacedDigit()).foregroundStyle(AP.ink3)
            }
            if let names = edge?.names, !names.isEmpty {
                Text(L("用到：") + names.joined(separator: L("、"))).font(.system(size: 10.5, design: .monospaced)).foregroundStyle(AP.ink2).lineLimit(2)
            }
            ForEach(Array(pairs.prefix(2).enumerated()), id: \.offset) { _, p in
                VStack(alignment: .leading, spacing: 0) {
                    Text(short(p[0])).lineLimit(1).truncationMode(.head)
                    Text("→ " + short(p[1])).lineLimit(1).truncationMode(.head)
                }
                .font(.system(size: 10.5, design: .monospaced)).foregroundStyle(AP.ink3)
                .help(p[0] + " → " + p[1])
            }
        }
        .padding(.vertical, 2)
    }

    private func short(_ p: String) -> String {
        let parts = p.split(separator: "/")
        return parts.count <= 2 ? p : "…/" + parts.suffix(2).joined(separator: "/")
    }

    /// Jump to the level where `id` sits and select it.
    private func focusOn(_ id: String) {
        guard let n = g.nodes[id] else { return }
        store.setFocus(repo, n.parent ?? "")
        store.select(repo, id)
    }

    @ViewBuilder private func groupView(_ id: String) -> some View {
        let lane = String(id.split(separator: ":").last ?? "")
        let card = level.lanes[lane]?.first { $0.id == id }
        VStack(alignment: .leading, spacing: 6) {
            Text(AP.laneTitle(lane)).font(T.meta).foregroundStyle(AP.ink3)
            Text(card?.title ?? "").font(.system(size: 19, weight: .semibold)).foregroundStyle(AP.ink)
            if id.hasPrefix("others:") {
                Button { store.expanded.insert("\(repo.id)|\(level.focus.id)|\(lane)|\(store.byPackage.contains(repo.id) ? "p" : "m")") } label: { Label(L("在图上全部展开"), systemImage: "plus").roomy(6, 3) }
                    .buttonStyle(.plain).font(T.small).foregroundStyle(AP.ink)
            }
        }
        section(L("里面有")) {
            ForEach(card?.members ?? [], id: \.self) { mid in
                if let x = g.nodes[mid] {
                    Button { if x.canOpen { store.setFocus(repo, g.through(x.id)) } else { store.select(repo, x.id) } } label: {
                        HStack {
                            Text(x.name).font(T.small).foregroundStyle(AP.ink).lineLimit(1)
                            Spacer()
                            Text(x.isFile ? L("\(num(x.loc)) 行") : L("\(num(x.files)) 个文件")).font(T.meta.monospacedDigit()).foregroundStyle(AP.ink3)
                            if x.fix > 0 { Text(L("修 \(x.fix)")).font(T.meta.monospacedDigit()).foregroundStyle(AP.defect) }
                        }
                        .roomy()
                    }.buttonStyle(.plain)
                }
            }
        }
    }

    @ViewBuilder private func serviceView(_ id: String) -> some View {
        let sid = String(id.dropFirst(4))
        let svcs = sid == "others" ? Array(level.focus.svc.dropFirst(ArchLevel.svcCap - 1)) : level.focus.svc.filter { $0.id == sid }
        ForEach(svcs) { s in
            VStack(alignment: .leading, spacing: 4) {
                Text(s.shownKind).font(T.meta).foregroundStyle(AP.ink3)
                Text(s.shownName).font(.system(size: 17, weight: .semibold)).foregroundStyle(AP.ink)
                Text(L("\(ToolWords.shown(s.how)) · \(num(s.files)) 个文件")).font(T.small).foregroundStyle(AP.ink2)
                let users = level.kidIds.compactMap { g.nodes[$0] }.filter { k in k.svc.contains { $0.id == s.id } }
                if !users.isEmpty {
                    Text(L("这一层里用它的：") + users.map(\.name).joined(separator: L("、"))).font(T.meta).foregroundStyle(AP.ink3).fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }
}
