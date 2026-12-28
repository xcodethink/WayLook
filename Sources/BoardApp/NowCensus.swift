import SwiftUI

// MARK: - Now: which apps, environments, windows and terminals the sessions are open in
// Totals for working, waiting and idle, and where each session runs; VS Code is split further, since one VS Code
// runs several environments and terminals.
//
// Counts come from the same three lists the headline numbers use (busy / waiting / stale partition `sessions`); the
// place comes from HostProbe (process tree: app, VS Code environment from --user-data-dir, the window's extension
// host, the tty). Levels: app › environment (only when one app runs in more than one) › window or integrated terminal › session.

/// A row in 「Where they run」 picked as a filter. Equal by row, whatever sessions it holds now.
struct HostKey: Hashable {
    let id: String
    let title: String
    let ids: Set<String>     // the sessions under the row when it was clicked
    func matches(_ s: LiveSession) -> Bool { ids.contains(s.id) }
    static func == (a: HostKey, b: HostKey) -> Bool { a.id == b.id }
    func hash(into h: inout Hasher) { h.combine(id) }
}

struct CensusCounts {
    var busy = 0, waiting = 0, stale = 0
    var total: Int { busy + waiting + stale }
}

enum CensusState { case waiting, busy, stale
    var word: String { self == .waiting ? L("等你") : self == .busy ? L("在干活") : L("闲置") }
    var rank: Int { self == .waiting ? 0 : self == .busy ? 1 : 2 }
}

struct CensusSeg {
    let id: String
    let title: String
    var detail: String? = nil
    var symbol: String? = nil
    var help: String? = nil
}

struct CensusNode: Identifiable {
    let id: String
    let seg: CensusSeg
    let depth: Int
    let trail: [String]            // titles from the top, for 「Showing only: VS Code · Environment work · project A window」
    var counts = CensusCounts()
    var sessions: [String] = []
    var lines: [String] = []
    var children: [CensusNode] = []
    var leafSession: String?       // set on a single session's row
    var leafState: CensusState?
    var isLeaf: Bool { leafSession != nil }
    var key: HostKey { HostKey(id: id, title: trail.joined(separator: " · "), ids: Set(sessions)) }
}

enum HostCensus {
    struct Entry { let s: LiveSession; let state: CensusState; let segs: [CensusSeg]; let line: String }

    static let editors = ["VS Code", "Cursor", "Windsurf", "Zed"]

    static func build(busy: [LiveSession], waiting: [LiveSession], stale: [LiveSession], project: (LiveSession) -> String) -> [CensusNode] {
        let all: [(LiveSession, CensusState)] = waiting.map { ($0, .waiting) } + busy.map { ($0, .busy) } + stale.map { ($0, .stale) }
        let hosts = Dictionary(all.map { ($0.0.id, HostProbe.host(for: $0.0)) }, uniquingKeysWith: { a, _ in a })
        func base(_ h: SessionHost) -> String {
            // The suffix SessionHost puts after the app's name, in the pages' language (its cache is kept per language).
            h.kind == .editorTerminal ? h.app.replacingOccurrences(of: L(" 内置终端"), with: "") : h.app
        }
        // An environment level only where one app really runs in more than one.
        var envsByApp: [String: Set<String>] = [:]
        for h in hosts.values where h.kind == .panel || h.kind == .editorTerminal { envsByApp[base(h), default: []].insert(h.env ?? "") }
        // A window is named after the folder most of its sessions sit in (a worktree counts as its repository).
        var folders: [String: [String: Int]] = [:]
        for h in hosts.values where h.kind == .panel { if let w = h.window, let f = h.folder { folders[w, default: [:]][f, default: 0] += 1 } }
        var windowName: [String: String] = [:]
        var taken: [String: Int] = [:]
        for w in folders.keys.sorted() {
            let f = folders[w]!.max { $0.value != $1.value ? $0.value < $1.value : $0.key > $1.key }!.key
            taken[f, default: 0] += 1
            windowName[w] = f + L(" 窗口") + (taken[f]! > 1 ? L("（第 \(taken[f]!) 个）") : "")
        }

        let entries: [Entry] = all.map { s, state in
            let h = hosts[s.id]!
            let app = base(h)
            var segs = [CensusSeg(id: "app:" + app, title: app, symbol: h.symbol == "terminal" && editors.contains(app) ? "chevron.left.forwardslash.chevron.right" : h.symbol)]
            if (h.kind == .panel || h.kind == .editorTerminal), (envsByApp[app]?.count ?? 0) > 1 {
                segs.append(CensusSeg(id: "env:" + (h.env ?? ""), title: h.env ?? L("默认环境"), symbol: "square.stack",
                                      help: h.envPath.map { L("这个 VS Code 用的数据目录：") + $0 } ?? L("这个 VS Code 用的是默认数据目录")))
            }
            switch h.kind {
            case .panel:
                let w = h.window ?? "folder:" + (h.folder ?? "")
                segs.append(CensusSeg(id: "win:" + w, title: windowName[w] ?? h.place ?? L("没查到窗口"), symbol: "macwindow",
                                      help: L("按 VS Code 给每个窗口单独起的插件进程区分")))
            case .editorTerminal:
                segs.append(CensusSeg(id: "pty", title: L("内置终端"), symbol: "terminal", help: L("VS Code 下方面板里的终端，按终端设备号（tty）区分")))
            default: break
            }
            let raw = s.title.trimmingCharacters(in: .whitespaces)
            let name = raw.isEmpty || raw == SessionFile.unnamed ? L("未命名") : (raw.count > 26 ? String(raw.prefix(25)) + "…" : raw)
            let title: String
            switch h.kind {
            case .panel: title = L("标签「") + name + L("」")
            case .desktop: title = L("对话「") + name + L("」")
            case .editorTerminal, .terminal: title = (h.tty ?? L("没有终端号")) + " · " + name
            case .codex: title = name
            }
            let account = s.isCodex ? nil : (s.profile == "default" ? L("默认账号") : L("账号 ") + s.profile)
            var proj = project(s)
            if let wt = h.worktree, proj == wt || proj.isEmpty, let f = h.folder { proj = f }   // a worktree's repo name, not the worktree again
            let detail = [proj.isEmpty ? nil : proj, h.worktree.map { L("工作副本 ") + $0 }, account].compactMap { $0 }.joined(separator: " · ")
            segs.append(CensusSeg(id: "s:" + s.id, title: title, detail: detail, help: raw))
            return Entry(s: s, state: state, segs: segs, line: state.word + L("　") + [proj, raw].filter { !$0.isEmpty }.joined(separator: " · "))
        }
        return group(entries, depth: 0, prefix: "", trail: [])
    }

    private static func group(_ entries: [Entry], depth: Int, prefix: String, trail: [String]) -> [CensusNode] {
        var order: [String] = []
        var buckets: [String: [Entry]] = [:]
        for e in entries where e.segs.count > depth {
            let k = e.segs[depth].id
            if buckets[k] == nil { order.append(k) }
            buckets[k, default: []].append(e)
        }
        let nodes: [CensusNode] = order.map { k in
            let es = buckets[k]!
            let seg = es[0].segs[depth]
            var n = CensusNode(id: prefix + "/" + k, seg: seg, depth: depth, trail: trail + [seg.title])
            for e in es {
                switch e.state { case .busy: n.counts.busy += 1; case .waiting: n.counts.waiting += 1; case .stale: n.counts.stale += 1 }
                n.sessions.append(e.s.id); n.lines.append(e.line)
            }
            if es.count == 1, es[0].segs.count == depth + 1 { n.leafSession = es[0].s.id; n.leafState = es[0].state }
            n.children = group(es, depth: depth + 1, prefix: n.id, trail: n.trail)
            return n
        }
        return nodes.sorted { a, b in
            if let sa = a.leafState, let sb = b.leafState {
                return sa.rank != sb.rank ? sa.rank < sb.rank : a.seg.title.localizedStandardCompare(b.seg.title) == .orderedAscending
            }
            if a.counts.total != b.counts.total { return a.counts.total > b.counts.total }
            if a.counts.waiting != b.counts.waiting { return a.counts.waiting > b.counts.waiting }
            return a.seg.title.localizedStandardCompare(b.seg.title) == .orderedAscending
        }
    }

    /// A long list of single sessions starts folded (the desktop app's tabs); windows with a few sessions start open.
    static func opensByDefault(_ n: CensusNode) -> Bool {
        !(n.children.count > 4 && n.children.allSatisfy(\.isLeaf))
    }

    static func flatten(_ nodes: [CensusNode], open: (CensusNode) -> Bool) -> [CensusNode] {
        nodes.flatMap { n in [n] + (n.isLeaf || !open(n) ? [] : flatten(n.children, open: open)) }
    }

    static func all(_ nodes: [CensusNode]) -> [CensusNode] { nodes.flatMap { [$0] + all($0.children) } }
}

/// 「Where they run」: one row per app, then environment, window or integrated terminal, then each session. Clicking a group row shows
/// only its sessions (again: all); clicking a session row opens its details on the right; the chevron folds a group.
struct TerminalCensus: View {
    let nodes: [CensusNode]
    let width: CGFloat           // the table's width, from the page's scroll view (NowView), not measured in here
    @AppStorage("now.census.open") private var open = true
    @State private var folded: [String: Bool] = [:]

    var body: some View {
        let every = HostCensus.all(nodes)
        let total = nodes.reduce(0) { $0 + $1.counts.total }
        let level = { (n: CensusNode, kind: String) in !n.isLeaf && (n.id.split(separator: "/").last ?? "").hasPrefix(kind) }
        let envs = every.filter { level($0, "env:") }.count
        let windows = every.filter { level($0, "win:") }.count
        let ttys = every.filter { $0.isLeaf && $0.seg.title.hasPrefix("tty") }.count
        let summary = [L("\(total) 个会话"), L("\(nodes.count) 个应用"), envs > 1 ? L("\(envs) 个 VS Code 环境") : nil,
                       windows > 0 ? L("\(windows) 个窗口") : nil, ttys > 0 ? L("终端里 \(ttys) 个") : nil].compactMap { $0 }.joined(separator: " · ")
        let isOpen = { (n: CensusNode) in folded[n.id].map { !$0 } ?? HostCensus.opensByDefault(n) }
        VStack(alignment: .leading, spacing: 8) {
            Button { withAnimation(.smooth) { open.toggle() } } label: {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Image(systemName: "chevron.right").rotationEffect(.degrees(open ? 90 : 0))
                        .font(.system(size: 10, weight: .semibold)).foregroundStyle(.secondary).flipsForRightToLeftLayoutDirection(true)
                    Text(L("在哪些终端里")).font(T.body.weight(.semibold))
                    Text(summary).font(T.meta).foregroundStyle(.secondary)
                    Spacer(minLength: 0)
                }
                .roomy()
            }
            .buttonStyle(.plain)
            .accessibilityLabel(open ? L("收起终端统计") : L("展开终端统计"))
            if open {
                let cols = CensusCols(width: width)
                VStack(spacing: 0) {
                    CensusHeader(cols: cols)
                    Divider().opacity(0.5)
                    ForEach(HostCensus.flatten(nodes, open: isOpen)) { n in
                        if n.depth == 0 && n.id != nodes.first?.id { Divider().opacity(0.35) }
                        CensusRow(n: n, open: isOpen(n), cols: cols) {
                            withAnimation(.smooth) { folded[n.id] = isOpen(n) }
                        }
                    }
                }
                .transition(.opacity)
            }
        }
        .padding(.horizontal, 18).padding(.vertical, 12)
        .glassCard()
    }
}

/// The counts are spaced evenly, not crowded at the end. The names take about four tenths
/// of the table (never less than 340 pt, so a tab name still fits) and the four counts share the rest, centred.
struct CensusCols {
    static let indent: CGFloat = 20
    static let pad: CGFloat = 8          // each row's own horizontal padding
    let name: CGFloat
    /// One width per count column, in the order of `heads`.
    let nums: [CGFloat]
    init(width: CGFloat) {
        let least = CensusCols.numLeast, all = least.reduce(0, +)
        let inner = max(width - 2 * CensusCols.pad, all + 200)
        let n = min(max(340, (inner * 0.42).rounded()), inner - all)
        name = n
        let extra = max(0, ((inner - n - all) / CGFloat(least.count)).rounded(.down))
        nums = least.map { $0 + extra }
    }

    /// The narrowest each count column gets: 48 pt, or wider when the longest single word of its own heading needs it.
    /// A word cannot wrap, and at 48 English 「Working」 would run into the next column (the Chinese headings are well
    /// under). Each column only as wide as its own heading: one long word (Spanish 「Esperándote」) would otherwise widen
    /// all four and leave the names a third of the table.
    static var numLeast: [CGFloat] {
        let font = NSFont.systemFont(ofSize: 11, weight: .semibold)       // T.label
        return heads.map { h in
            let widest = h.split(separator: " ").map { (String($0) as NSString).size(withAttributes: [.font: font]).width }.max() ?? 0
            return max(48, (widest + 2 * 6).rounded(.up))
        }
    }

    static var heads: [String] { [L("合计"), L("在干活"), L("等你"), L("闲置")] }
}

private struct CensusHeader: View {
    let cols: CensusCols
    var body: some View {
        HStack(spacing: 0) {
            Text(L("应用 / 环境 / 窗口或终端 / 会话")).frame(minWidth: 0, maxWidth: cols.name, alignment: .leading)
            // A heading that wraps (「Waiting / for you」) stays centred over its numbers.
            ForEach(Array(CensusCols.heads.enumerated()), id: \.offset) { i, h in
                Text(h).multilineTextAlignment(.center).frame(minWidth: 0, maxWidth: cols.nums[i])
            }
            Spacer(minLength: 0)
        }
        .font(T.label).foregroundStyle(.secondary)
        .padding(.horizontal, 8).padding(.vertical, 6)
    }
}

private struct CensusRow: View {
    let n: CensusNode
    let open: Bool
    let cols: CensusCols
    let fold: () -> Void
    @Environment(AppModel.self) private var m
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private let filter = NowFilter.shared
    private let focus = SessionFocus.shared
    @State private var hover = false

    var body: some View {
        let key = n.key
        let on = n.isLeaf ? m.selectedSession == n.leafSession : filter.host == key
        // A conversation is pointed at: the rows that hold it (its app, environment, window and its own row) light up,
        // the others step back.
        let chain = focus.hover.map { SessionChain.census(n, $0) }
        let leaf = n.leafSession.flatMap { id in m.sessions.first { $0.id == id } }
        HStack(spacing: 0) {
            Group {
                if n.isLeaf {
                    GlowDot(color: n.leafState == .waiting ? Color.wait : n.leafState == .busy ? Color.green : Color.secondary.opacity(0.5),
                            filled: n.leafState != .stale, size: 6)
                } else {
                    Button(action: fold) {
                        Image(systemName: "chevron.right").rotationEffect(.degrees(open ? 90 : 0))
                            .font(.system(size: 9, weight: .semibold)).foregroundStyle(.secondary).flipsForRightToLeftLayoutDirection(true)
                            .frame(width: 16, height: 18).roomy(3, 4)
                    }
                    .buttonStyle(.plain)
                    .help(open ? L("收起") : L("展开"))
                    .accessibilityLabel((open ? L("收起 ") : L("展开 ")) + n.seg.title)
                }
            }
            .frame(width: 16)
            .padding(.leading, CGFloat(n.depth) * CensusCols.indent)
            Button {
                withAnimation(.smooth) {
                    if let id = n.leafSession { m.selectedSession = on ? nil : id }
                    else { filter.host = on ? nil : key }
                }
            } label: {
                HStack(spacing: 0) {
                    HStack(alignment: .firstTextBaseline, spacing: 7) {
                        if let symbol = n.seg.symbol {
                            Image(systemName: symbol).font(.system(size: 11)).foregroundStyle(.secondary).frame(width: 16)
                        }
                        let title = Text(n.seg.title).font(n.depth == 0 ? T.body.weight(.semibold) : n.isLeaf ? T.small : T.small.weight(.medium))
                            .foregroundStyle(n.isLeaf ? .secondary : .primary).lineLimit(2).truncationMode(.middle)   // two lines before a cut, so a longer name shows whole
                        if let d = n.seg.detail, !d.isEmpty {
                            let detail = Text(d).font(T.meta).foregroundStyle(Color.faint).truncationMode(.tail)
                            // The project and account after the title lose their meaning when cut (「Default ac…」), and the
                            // title starts with the board's own word (「Conversation “…”」), which a cut in the middle eats
                            // first. So one line only when the whole title and these fit; otherwise the title on a line of
                            // its own and these under it, wrapping at a word when even that line is too narrow.
                            ViewThatFits(in: .horizontal) {
                                HStack(alignment: .firstTextBaseline, spacing: 7) { title; detail.lineLimit(1).fixedSize() }
                                VStack(alignment: .leading, spacing: 2) { title; detail.lineLimit(3).fixedSize(horizontal: false, vertical: true) }
                            }
                        } else {
                            title
                        }
                    }
                    .padding(.leading, 6)
                    .frame(minWidth: 0, maxWidth: max(cols.name - 16 - CGFloat(n.depth) * CensusCols.indent, 80), alignment: .leading)
                    if n.isLeaf {
                        Color.clear.frame(minWidth: 0, maxWidth: cols.nums[0]).frame(height: 1)
                    } else {
                        num(n.counts.total, col: 0, bold: n.depth == 0)
                    }
                    num(n.counts.busy, col: 1)
                    num(n.counts.waiting, col: 2, tone: n.counts.waiting > 0 ? Color.wait : nil)
                    num(n.counts.stale, col: 3)
                    Spacer(minLength: 0)
                }
                .roomy(n.depth == 0 ? 6 : 4)
            }
            .buttonStyle(.plain)
            .modifier(CensusTip(s: leaf, tip: tip(on)))
            .accessibilityLabel(spoken())
            .accessibilityAddTraits(on ? .isSelected : [])
        }
        .padding(.horizontal, 8).padding(.vertical, n.depth == 0 ? 6 : 3)
        .background {
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(on ? Color.accentColor.opacity(0.18) : chain == true ? Color.accentColor.opacity(0.1) : .primary.opacity(hover ? 0.05 : 0))
        }
        .opacity(chain == false ? 0.4 : 1)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.16), value: chain)
        .hovering { v in hover = v; if let id = n.leafSession { focus.point(id, v) } }
        .onDisappear { if hover, let id = n.leafSession { focus.gone(id) } }
    }

    /// A session's row: the card beside it says what that conversation is doing, then how to open it and where it
    /// runs; the keyboard on it lights its chain the way the pointer does. A group's row keeps its tooltip.
    private struct CensusTip: ViewModifier {
        let s: LiveSession?
        let tip: String
        @Environment(AppModel.self) private var m
        func body(content: Content) -> some View {
            if let s {
                let f = SessionFacts.make(s, card: m.card(for: s))
                content.floatNote(f.title, f.lines + tip.components(separatedBy: "\n"))
                    .keyboardFocus { SessionFocus.shared.point(s.id, $0) }
            } else {
                content.help(tip)
            }
        }
    }

    private func tip(_ on: Bool) -> String {
        var parts: [String] = []
        if n.isLeaf {
            parts.append(on ? L("再点一次关上详情") : L("点开看这个会话的详情"))
            if let h = n.seg.help { parts.append(h) }
        } else {
            parts.append(on ? L("再点一次看全部") : L("只看这里的 \(n.counts.total) 个会话"))
            if let h = n.seg.help { parts.append(h) }
            parts.append(contentsOf: n.lines)
        }
        return parts.joined(separator: "\n")
    }

    private func spoken() -> String {
        let path = n.trail.joined(separator: L("，"))
        if n.isLeaf { return path + L("，") + (n.leafState?.word ?? "") }
        let c = n.counts
        return path + L("：\(c.total) 个会话，\(c.busy) 个在干活，\(c.waiting) 个等你，\(c.stale) 个闲置")
    }

    private func num(_ v: Int, col: Int, bold: Bool = false, tone: Color? = nil) -> some View {
        Text(v == 0 ? (n.isLeaf ? "" : "–") : "\(v)")
            .font(T.num(13, bold ? .semibold : .regular))
            .foregroundStyle(v == 0 ? AnyShapeStyle(Color.faint) : (tone.map { AnyShapeStyle($0) } ?? AnyShapeStyle(.primary)))
            .frame(minWidth: 0, maxWidth: cols.nums[col])
    }
}
