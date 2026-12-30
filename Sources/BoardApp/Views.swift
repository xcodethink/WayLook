import SwiftUI
import Charts
import AppKit

// MARK: - Tokens

enum T {
    static let pad: CGFloat = 28
    static let radius: CGFloat = 14
    /// Liquid Glass panels use larger, softer corners than `radius`.
    static let glassRadius: CGFloat = 22
    /// Headline numbers (28 pt and up) have the one face of every page's headline numbers (BigNumber); small inline
    /// numbers stay rounded.
    static func num(_ size: CGFloat, _ w: Font.Weight = .semibold) -> Font {
        size >= 28 ? BigNumber.font(size) : .system(size: size, weight: w, design: .rounded).monospacedDigit()
    }
    static let section = Font.system(size: 15, weight: .semibold)
    static let cardTitle = Font.system(size: 16, weight: .semibold)
    static let body = Font.system(size: 13)
    static let small = Font.system(size: 12)
    static let meta = Font.system(size: 11)
    static let label = Font.system(size: 11, weight: .semibold)
}

extension Color {
    /// Pages do not paint their own background: the window's glass (WindowBackdrop in Glass.swift) shows through.
    static let canvas = Color.clear
    static let tile = Color(nsColor: NSColor(white: 1, alpha: 0.045))
    static let tileHover = Color(nsColor: NSColor(white: 1, alpha: 0.08))
}

/// A short "how long ago", read against the model's clock so it refreshes with everything else.
func ago(_ d: Date, _ now: Date) -> String {
    let s = max(0, now.timeIntervalSince(d))
    if s < 60 { return L("刚刚") }
    if s < 3600 { return L("\(Int(s / 60)) 分钟前") }
    if s < 86400 { return L("\(Int(s / 3600)) 小时前") }
    return L("\(Int(s / 86400)) 天前")
}

// MARK: - Shell

/// The main window. While the board rests (`AppModel.resting`) it draws only a plain fill, so the page and all it
/// holds are let go; the page comes back, at the page it was on, when the window comes into view.
struct RootView: View {
    @Environment(AppModel.self) private var m

    var body: some View {
        if m.resting {
            // A plain fill, not the glass: nobody sees it, and the glass costs a full draw of its own to put up.
            Color(nsColor: .windowBackgroundColor).ignoresSafeArea()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .preferredColorScheme(.dark)
        } else {
            BoardShell()
        }
    }
}

struct BoardShell: View {
    @Environment(AppModel.self) private var m
    @State private var showOthers = false

    var body: some View {
        @Bindable var m = m
        let weekAgo = m.tick.addingTimeInterval(-7 * 86400)
        let active = m.overviewRepos.filter { r in
            (r.commits.first?.time ?? .distantPast) > weekAgo || !m.sessions(in: r.name).isEmpty || r.error != nil
        }
        let activeIDs = Set(active.map(\.id))
        let others = m.repos.filter { !activeIDs.contains($0.id) }.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        let selected = m.sessions.first { $0.id == m.selectedSession }

        NavigationSplitView {
            List(selection: $m.page) {
                Section(L("看板")) {
                    Label {
                        HStack { Text(L("此刻")); Spacer(); StatusMarks(busy: m.busySessions.count, wait: m.waitingSessions.count) }
                    } icon: { Image(systemName: "waveform.path.ecg") }
                    .tag(Page.now)
                    Label(L("全盘"), systemImage: "square.grid.2x2").tag(Page.overview)
                    Label(L("额度"), systemImage: "gauge.with.dots.needle.33percent").tag(Page.usage)
                }
                Section(L("近 7 天在动的项目")) {
                    ForEach(active) { r in SidebarRepo(r: r).tag(Page.project(r.id)) }
                }
                if !others.isEmpty {
                    Section(isExpanded: $showOthers) {
                        ForEach(others) { r in SidebarRepo(r: r).tag(Page.project(r.id)) }
                    } header: { Text(L("其他 \(others.count) 个")) }
                }
            }
            .navigationSplitViewColumnWidth(min: 200, ideal: 230)
        } detail: {
            Group {
                switch m.page ?? .now {
                case .now: NowView()
                case .overview: OverviewView()
                case .usage: UsageView()
                case .project(let id):
                    if let r = m.repos.first(where: { $0.id == id }) { ProjectView(repo: r) }
                    else { ContentUnavailableView(L("项目不存在"), systemImage: "questionmark.folder") }
                }
            }
            // The middle keeps room for one column of cards however wide the inspector is dragged.
            .frame(minWidth: 400, maxWidth: .infinity, maxHeight: .infinity)
            .background { WindowBackdrop().ignoresSafeArea() }
            .inspector(isPresented: Binding(get: { selected != nil }, set: { if !$0 { m.selectedSession = nil } })) {
                Group {
                    if let s = selected { SessionInspector(s: s).environment(\.onSystemGlass, true) } else { Color.clear }
                }
                .onExitCommand { m.selectedSession = nil }      // Esc closes the details, as it closes a sheet
                .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { InspectorWidth.note($0) }
                .inspectorColumnWidth(min: InspectorWidth.min, ideal: InspectorWidth.saved, max: InspectorWidth.max)
            }
        }
        .onChange(of: m.selectedSession) { _, new in if let new { InspectorMemory.shared.lastShown = new } }
        .onChange(of: m.page) { _, _ in m.selectedSession = nil; m.classFilter = nil; m.fitFilter = nil; NowFilter.shared.kind = nil; NowFilter.shared.host = nil }
        .sheet(item: Binding(get: { SendCenter.shared.draft }, set: { SendCenter.shared.draft = $0 })) { SendSheet(d: $0) }
        .preferredColorScheme(.dark)      // the main window is drawn dark only (see the note on SettingsView in LoginItem.swift)
    }
}

struct SidebarRepo: View {
    let r: RepoState
    @Environment(AppModel.self) private var m
    var body: some View {
        let live = m.sessions(in: r.name)
        Label {
            HStack {
                Text(r.name).lineLimit(1)
                Spacer()
                StatusMarks(busy: live.filter(\.busy).count, wait: live.filter { !$0.busy }.count)
            }
        } icon: {
            Image(systemName: live.isEmpty ? "folder" : "folder.fill")
        }
    }
}

// MARK: - Now

struct NowView: View {
    @Environment(AppModel.self) private var m
    @State private var showStale = false
    /// The scroll view's own width (set by the window and the columns beside it, never by what it holds): the census
    /// table and the card grid size their columns from it, so nothing inside can push the page wider.
    @State private var pageWidth: CGFloat = 1000
    private let filter = NowFilter.shared

    private func toggle(_ k: NowFilter.Kind) { withAnimation(.smooth) { filter.kind = filter.kind == k ? nil : k } }

    var body: some View {
        let only = filter.kind
        let host = filter.host
        let allWaiting = m.waitingSessions
        let allBusy = m.busySessions
        let allStale = m.staleSessions
        let waiting = allWaiting.filter { host?.matches($0) ?? true }
        let busy = allBusy.filter { host?.matches($0) ?? true }
        let stale = allStale.filter { host?.matches($0) ?? true }
        let total = allWaiting.count + allBusy.count + allStale.count
        ScrollView {
            VStack(alignment: .leading, spacing: 30) {
                VStack(alignment: .trailing, spacing: 10) {
                    LastEvent()
                    HStack(alignment: .top, spacing: 14) {
                        StatTile(on: false, enabled: true, help: L("看全部 \(total) 个会话")) {   // never greyed out: its note would be too faint to read
                            withAnimation(.smooth) { filter.kind = nil; filter.host = nil }
                        } content: {
                            HeroStat(value: "\(total)", label: L("个会话（总数）"), note: L("在干活 + 等你 + 闲置"))
                        }
                        StatTile(on: only == .busy, enabled: !allBusy.isEmpty, help: L("只看在干活的 \(allBusy.count) 个，再点一次看全部")) { toggle(.busy) } content: {
                            HeroStat(value: "\(allBusy.count)", label: L("个在干活"))
                        }
                        StatTile(on: only == .waiting, enabled: !allWaiting.isEmpty, help: L("只看等你的 \(allWaiting.count) 个，再点一次看全部")) { toggle(.waiting) } content: {
                            HeroStat(value: "\(allWaiting.count)", label: L("个等你"), tone: allWaiting.isEmpty ? nil : Color.wait,
                                     note: allWaiting.map { $0.waitingMinutes(at: m.tick) }.max().map { L("最久的等了 \(Int($0)) 分钟") })
                        }
                        StatTile(on: only == .stale, enabled: !allStale.isEmpty, help: L("只看闲置的 \(allStale.count) 个，再点一次看全部。停了 2 小时以上的算闲置；还有没回答的提问或权限确认的，多久都算等你。Codex 的线程停了 2 小时以上就不列了。")) { toggle(.stale) } content: {
                            HeroStat(value: "\(allStale.count)", label: L("个闲置超过 2 小时"))
                        }
                    }
                    .fixedSize(horizontal: false, vertical: true)
                    MacUseStrip()
                    if total > 0 {
                        TerminalCensus(nodes: HostCensus.build(busy: allBusy, waiting: allWaiting, stale: allStale) { SessionUse.shown(m.card(for: $0)?.project ?? $0.repo) },
                                       width: pageWidth - 2 * T.pad - 36)
                    }
                }
                if !ProcWatch.shared.alarms.isEmpty { RunawayBanner() }
                if only != nil || host != nil {
                    HStack(spacing: 10) {
                        Text(L("只看：") + [only?.title, host?.title].compactMap { $0 }.joined(separator: " · ")).font(T.body.weight(.semibold))
                        Button { withAnimation(.smooth) { filter.kind = nil; filter.host = nil } } label: { Text(L("显示全部")).roomy() }.buttonStyle(.link)
                    }
                }
                if only == nil && host == nil && busy.isEmpty && waiting.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(L("现在没有 AI 在工作")).font(T.section)
                        Text(L("会话一开始干活，这里马上出现。")).font(T.body).foregroundStyle(.secondary)
                    }
                    .padding(.vertical, 40)
                }
                if let only, (only == .busy && busy.isEmpty) || (only == .waiting && waiting.isEmpty) || (only == .stale && stale.isEmpty) {
                    // Whole sentences: languages put the group and the place in different orders.
                    Text(host.map { L("\($0.title) 里没有\(only.title)的会话了") } ?? L("现在没有\(only.title)的会话了")).font(T.body).foregroundStyle(.secondary)
                }
                if !waiting.isEmpty && (only == nil || only == .waiting) {
                    SessionSection(title: L("等你"), note: L("等得最久的在最前"), sessions: waiting, width: pageWidth - 2 * T.pad)
                }
                if !busy.isEmpty && (only == nil || only == .busy) {
                    SessionSection(title: L("在干活"), note: nil, sessions: busy, width: pageWidth - 2 * T.pad)
                }
                if only == nil && host == nil { ClosedWorkSection() }
                if !stale.isEmpty && (only == nil || only == .stale) {
                    VStack(alignment: .leading, spacing: 10) {
                        Button { withAnimation(.smooth) { showStale.toggle() } } label: {
                            HStack(spacing: 6) {
                                Image(systemName: "chevron.right").rotationEffect(.degrees(showStale ? 90 : 0)).font(.system(size: 10, weight: .semibold)).flipsForRightToLeftLayoutDirection(true)
                                Text(L("闲置 \(stale.count) 个（超过 2 小时没动）"))
                            }
                            .roomy()
                        }
                        .buttonStyle(.plain).font(T.body).foregroundStyle(.secondary)
                        if showStale || only == .stale {
                            VStack(alignment: .leading, spacing: 8) {
                                ForEach(stale) { s in
                                    HStack(spacing: 10) {
                                        Text(SessionUse.shown(m.card(for: s)?.project ?? s.repo)).font(T.body.weight(.medium))
                                        Text(s.shownTitle).font(T.body).foregroundStyle(.secondary).lineLimit(1)
                                        Spacer()
                                        Text(ago(s.statusSince, m.tick)).font(T.meta).foregroundStyle(Color.faint)
                                    }
                                    // Opens the details like a card does; otherwise an idle conversation could only
                                    // be reached through the table of terminals.
                                    .roomy().contentShape(Rectangle())
                                    .onTapGesture { m.selectedSession = m.selectedSession == s.id ? nil : s.id }
                                    .byKeyboard { m.selectedSession = m.selectedSession == s.id ? nil : s.id }
                                    .accessibilityElement(children: .combine).accessibilityAddTraits(.isButton)
                                    .accessibilityAction { m.selectedSession = m.selectedSession == s.id ? nil : s.id }
                                    .help(L("看这个会话停下前在做什么"))
                                }
                            }
                            .padding(.leading, 16)
                        }
                    }
                }
                Text(L("项目、你的原话、动作和自报进度来自 Claude Code 和 Codex 的会话记录；类型、频道、计划、阶段、验收标准和参照来自 AI 开工时登记的任务卡。文件一变就刷新。"))
                    .font(T.meta).foregroundStyle(Color.faint).fixedSize(horizontal: false, vertical: true)
            }
            .padding(T.pad)
            // idealWidth 0: the page takes the width the window gives and never asks for more. Without it a grid of
            // fixed columns reports its cards' unwrapped text as its ideal width and the scroll view grows to fit it.
            .frame(minWidth: 0, idealWidth: 0, maxWidth: .infinity, alignment: .leading)
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { pageWidth = $0 }
        .background(alignment: .top) { EdgeLight() }
        .background(Color.canvas)
        .navigationTitle(L("此刻"))
        .toolbar {
            ToolbarItem { LayoutPicker() }
            ToolbarItem { InspectorToggle() }
        }
    }
}

/// Which group Now shows alone: set by clicking a headline number there or in the menu bar panel.
@Observable final class NowFilter {
    static let shared = NowFilter()
    enum Kind { case busy, waiting, stale
        var title: String { self == .busy ? L("在干活") : self == .waiting ? L("等你") : L("闲置超过 2 小时") }
    }
    var kind: Kind?
    /// One app or one window / terminal, set from the census list (TerminalCensus in NowCensus.swift).
    var host: HostKey?
}

/// A headline number you can click: hover lightens it, the one in use has the accent outline.
struct StatTile<Content: View>: View {
    let on: Bool
    let enabled: Bool
    let help: String
    let action: () -> Void
    @ViewBuilder let content: Content
    @State private var hover = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: T.glassRadius, style: .continuous)
        Button(action: action) {
            content
                .overlay { shape.fill(.primary.opacity(hover && enabled ? 0.05 : 0)).allowsHitTesting(false) }
                .overlay { if on { shape.strokeBorder(Color.accentColor, lineWidth: 2) } }
                .contentShape(shape)
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .hovering { hover = $0 }
        .help(enabled ? help : L("现在是 0"))
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

struct SessionSection: View {
    let title: String
    let note: String?
    let sessions: [LiveSession]
    let width: CGFloat

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(title).font(T.section)
                Text("\(sessions.count)").font(T.num(13, .medium)).foregroundStyle(.secondary)
                if let note { Text(note).font(T.meta).foregroundStyle(Color.faint) }
            }
            NowCollection(sessions: sessions, width: width)
        }
    }
}

/// One AI session, laid out like a work item: where, what, what kind, in plan or not, which stage, what it is doing now.
struct WorkCard: View {
    let s: LiveSession
    @Environment(AppModel.self) private var m
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hover = false
    private let focus = SessionFocus.shared

    var body: some View {
        let card = m.card(for: s)
        let drift = m.drift(for: s)
        let selected = m.selectedSession == s.id
        let long = !s.busy && s.waitingMinutes(at: m.tick) > 15
        // Another conversation is pointed at (here or in the census list, TerminalCensus): this one steps back.
        let lit = focus.hover == s.id
        let dim = focus.hover != nil && !lit

        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .center, spacing: 7) {
                PulseDot(busy: s.busy)
                Text(SessionUse.shown(card?.project ?? s.repo)).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                if let ch = card?.channel, !ch.isEmpty {
                    Image(systemName: "chevron.right").font(.system(size: 9, weight: .bold)).foregroundStyle(Color.faint).flipsForRightToLeftLayoutDirection(true)
                    Text(ch).font(T.body).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer(minLength: 8)
                ElapsedText(since: s.statusSince)
                    .font(T.num(long ? 20 : 14, long ? .semibold : .medium))
                    .foregroundStyle(long ? Color.wait : .secondary)
            }
            Text(card?.title ?? s.shownTitle)
                .font(T.cardTitle).lineLimit(2).fixedSize(horizontal: false, vertical: true)
            HostLine(s: s)
            // The common instructions sit beside the session's progress. When the board's own words there and the menu
            // do not fit on one line, the menu goes under them. A plan item's number counts as theirs; the rest of what
            // the user wrote (a plan reference, the step's name) gives way first and does not count toward that choice.
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .bottom, spacing: 10) {
                    // Ahead of the spacer: the plan item and step name use the room up to the menu before any of it is
                    // left empty. At equal priority the spacer takes half of what is left and cuts them short.
                    WorkTags(s: s, card: card).layoutPriority(1)
                    Spacer(minLength: 0)
                    SessionSendMenu(s: s)
                }
                VStack(alignment: .leading, spacing: 10) {
                    WorkTags(s: s, card: card)
                    SessionSendMenu(s: s)
                }
            }
            if s.busy { ActionTrail(s: s) } else { StoppedNote(s: s, long: long) }
            let touched = m.touched(by: s)
            if touched.isEmpty && s.busy && s.actions.count >= 5 {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(L("实际改动")).font(T.label).foregroundStyle(.secondary)
                    Text(L("最近的动作里还没改文件，在读、查、跑命令")).font(T.meta).foregroundStyle(.secondary)
                }
                .help(L("只数用编辑工具改的文件；用命令改的文件这里看不到"))
            } else if !touched.isEmpty {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(L("实际改动")).font(T.label).foregroundStyle(.secondary)
                    Text(touched.prefix(3).map { ($0.project == (card?.project ?? s.repo) ? "" : SessionUse.shown($0.project) + " ") + L("\($0.area) 改了 \($0.count) 次") }.joined(separator: " · "))
                        // As many lines as the three take, so the last count shows whole.
                        .font(.system(size: 11, design: .monospaced)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    if touched.count > 3 { Text(L("等 \(touched.count) 处")).font(T.meta).foregroundStyle(Color.faint) }
                }
                .help(L("最近 40 个动作里用编辑工具写文件的次数，按改到的地方分；用命令改的文件这里看不到"))
            }
            // Whole, however many lines: these end in the figure that matters (how many minutes, how many files).
            ForEach(drift, id: \.self) { d in
                Label(d, systemImage: "exclamationmark.triangle.fill")
                    .font(.system(size: 12, weight: .medium)).foregroundStyle(Color.wait).fixedSize(horizontal: false, vertical: true)
            }
            ForEach(m.clashText(for: s), id: \.self) { d in
                Label(d, systemImage: "arrow.triangle.merge")
                    .font(.system(size: 12, weight: .medium)).foregroundStyle(Color.wait).fixedSize(horizontal: false, vertical: true)
            }
            if let t = m.cardTroubleText(for: s) {
                Label(t, systemImage: "doc.badge.ellipsis").font(.system(size: 12, weight: .medium)).foregroundStyle(Color.wait).lineLimit(2)
            }
            if let t = ProcWatch.shared.alarmText(for: s) {
                Label(t, systemImage: "square.stack.3d.up.fill").font(.system(size: 12, weight: .medium)).foregroundStyle(Color.wait).lineLimit(2)
            }
        }
        .padding(.vertical, 16).padding(.leading, s.busy ? 16 : 20).padding(.trailing, 16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassCard(hover: hover || selected || lit, selected: selected)
        .overlay(alignment: .leading) {
            if !s.busy {
                Capsule().fill(Color.wait.opacity(long ? 1 : 0.45)).frame(width: 3).padding(.vertical, 14).padding(.leading, 8)
                    .shadow(color: Color.wait.opacity(long ? 0.7 : 0), radius: 4)
            }
        }
        .opacity(dim ? 0.45 : 1)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.16), value: dim)
        .contentShape(RoundedRectangle(cornerRadius: T.glassRadius, style: .continuous))
        .hovering { hover = $0; focus.point(s.id, $0) }
        .onTapGesture { withAnimation(.smooth) { m.selectedSession = selected ? nil : s.id } }
        .byKeyboard { withAnimation(.smooth) { m.selectedSession = selected ? nil : s.id } }
        .keyboardFocus { focus.point(s.id, $0) }
        .onDisappear { if hover { focus.gone(s.id) } }
        // Not `.combine`: the card holds the instruction menu, and combined, a press from a screen reader opens that menu.
        .accessibilityElement(children: .contain)
        .accessibilityLabel((s.busy ? L("在干活，") : L("等你，")) + SessionUse.shown(card?.project ?? s.repo) + L("，") + (card?.title ?? s.shownTitle)
                            + L("，") + (s.busy ? L("这一轮已经 ") : L("已经等了 ")) + spoken(m.tick.timeIntervalSince(s.statusSince)))
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityHint(L("显示任务详情"))
        .accessibilityAction { withAnimation(.smooth) { m.selectedSession = selected ? nil : s.id } }
    }
}

/// Type, plan and stage. Missing facts say they are missing, they are never guessed.
struct WorkTags: View {
    let s: LiveSession
    let card: TaskCard?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            // On one line while the tags' own words fit, the plan item using what is left of it; otherwise one tag a
            // line, so a long type never cuts the plan tag itself.
            LineOrStack(spacing: 16, lineSpacing: 6) { tags }
            if let steps = card?.steps, !steps.isEmpty {
                let cur = card?.currentStep
                HStack(spacing: 8) {
                    StageMeter(states: steps.map { $0.status ?? "todo" })
                    Text(L("第 \(cur?.index ?? steps.count)/\(steps.count) 步")).font(T.num(11, .medium)).foregroundStyle(.secondary).fixedSize()
                    if let name = cur?.name { Text(name).font(T.meta).foregroundStyle(.secondary).lineLimit(1).frame(idealWidth: 0, alignment: .leading) }
                    else { Text(L("全部完成")).font(T.meta).foregroundStyle(.secondary).lineLimit(1) }
                }
            } else if let p = s.progress {
                // Who said it and how long ago stay whole: on the same line while the step's name still has 80 pt
                // beside them, otherwise on a line of their own.
                LineOrStack(spacing: 8, lineSpacing: 4) {
                    HStack(spacing: 8) {
                        StageMeter(states: (1...p.total).map { $0 < p.index ? "done" : $0 == p.index ? "doing" : "todo" })
                        Text(L("第 \(p.index)/\(p.total) 项")).font(T.num(11, .medium)).foregroundStyle(.secondary).fixedSize()
                        Text(p.label).font(T.meta).foregroundStyle(.secondary).lineLimit(1).frame(idealWidth: 80, alignment: .leading)
                    }
                    ClockText { now in L("· AI 自报，\(ago(p.time, now))") }.font(T.meta).foregroundStyle(Color.faint).fixedSize()
                }
            }
        }
    }

    @ViewBuilder private var tags: some View {
        if let c = card {
            if let t = c.type { Tag(text: TaskCard.typeTitle(t), dot: c.workClass?.color).explain(c.workClass?.rawValue ?? "", fact: c.workClass.map { $0.rawValue == t ? nil : L("这件事是「\(TaskCard.typeTitle(t))」") } ?? nil) } else { Tag(text: L("类型未登记"), symbol: "questionmark.circle", tone: .tertiary) }
            if let inPlan = c.plan?.inPlan {
                // The item's number is a few characters and counts toward the line: the card keeps it whole. A reference
                // in its place can run to a sentence and gives way. An empty one is no detail at all, not a bare 「·」.
                if inPlan {
                    let item = c.plan?.item.flatMap { $0.isEmpty ? nil : $0 }, ref = c.plan?.ref.flatMap { $0.isEmpty ? nil : $0 }
                    Tag(text: L("计划内"), detail: item ?? ref, detailCounts: item != nil, symbol: "checkmark.circle").explain("计划内")  // not UI text: glossary key
                }
                else { Tag(text: L("计划外"), symbol: "exclamationmark.triangle.fill", tone: .wait).explain("计划外") }  // not UI text: glossary key
            } else { Tag(text: L("计划未登记"), symbol: "questionmark.circle", tone: .tertiary).explain("计划未登记") }  // not UI text: glossary key
        } else {
            Tag(text: s.isCodex ? L("Codex · 不登记任务卡") : L("没有登记任务卡"), symbol: "questionmark.circle", tone: .tertiary).explain("任务卡")  // not UI text: glossary key
            if let p = s.progress, let off = p.offTrack {
                Tag(text: off ? L("AI 自报有计划外的事") : L("AI 自报没有跑偏"), symbol: off ? "exclamationmark.triangle.fill" : "checkmark.circle", tone: off ? .wait : .secondary)
            }
        }
    }
}

/// Hours and minutes in words for a screen reader, where the page shows h:mm:ss. Languages say one and more
/// differently, so the ones are their own sentences.
func spoken(_ t: TimeInterval) -> String {
    let m = max(0, Int(t)) / 60, h = m / 60, r = m % 60
    if m < 1 { return L("不到 1 分钟") }
    if m < 60 { return m == 1 ? L("1 分钟") : L("\(m) 分钟") }
    return (h == 1 ? L("1 小时") : L("\(h) 小时")) + (r == 0 ? "" : r == 1 ? L(" 1 分") : L(" \(r) 分"))
}

struct Tag: View {
    enum Tone { case secondary, tertiary, wait }
    let text: String
    /// What the user wrote, after the board's own plan word. It is cut before the board's word is, and a row deciding
    /// whether it fits on one line does not count it unless `detailCounts`.
    var detail: String? = nil
    var detailCounts = false
    var dot: Color? = nil
    var symbol: String? = nil
    var tone: Tone = .secondary

    var body: some View {
        HStack(spacing: 5) {
            if let dot { RoundedRectangle(cornerRadius: 2).fill(dot).frame(width: 8, height: 8) }
            // Not read out: the system reads the tick as a selected state, which sounds like a ticked box.
            if let symbol { Image(systemName: symbol).font(.system(size: 10, weight: .semibold)).accessibilityHidden(true) }
            if let detail {
                HStack(spacing: 0) {
                    Text(text).lineLimit(1).layoutPriority(1)
                    Text(" · " + detail).lineLimit(1).frame(idealWidth: detailCounts ? nil : 0, alignment: .leading)
                }
            } else {
                Text(text).lineLimit(1)
            }
        }
        .font(.system(size: 12, weight: .medium))
        .foregroundStyle(tone == .wait ? AnyShapeStyle(Color.wait) : tone == .tertiary ? AnyShapeStyle(Color.faint) : AnyShapeStyle(.secondaryInk))
        .layoutPriority(detail == nil ? 0 : -1)
    }
}

/// The steps of a task card, one short capsule each; the step in progress glows like the Allowance page's bars.
struct StageMeter: View {
    let states: [String]
    var body: some View {
        // Every step is drawn: past 12 steps they narrow so the row stays as wide as 12.
        let w = states.count > 12 ? max(2, (12 * 12 + 11 * 2 - 2 * CGFloat(states.count - 1)) / CGFloat(states.count)) : 12
        HStack(spacing: 2) {
            ForEach(Array(states.enumerated()), id: \.offset) { _, st in
                Capsule()
                    .fill(st == "done" ? AnyShapeStyle(Color.primary.opacity(0.55)) : st == "doing" ? AnyShapeStyle(Color.busy) : AnyShapeStyle(Color.primary.opacity(0.12)))
                    .frame(width: w, height: 4)
                    .shadow(color: st == "doing" ? Color.busy.opacity(0.7) : .clear, radius: 3.5)
            }
        }
        .accessibilityLabel(L("完成 \(states.filter { $0 == "done" }.count) 步，共 \(states.count) 步"))
    }
}

/// The signature: what the AI is doing right now, one line that rolls in from below, with the last two steps fading under it.
/// The rolling is done by `RollingText` (Core Animation), not by a SwiftUI animation: see there for what that saves.
struct ActionTrail: View {
    let s: LiveSession

    var body: some View {
        let trail = Array(s.actions.filter { $0.id != s.current?.id }.suffix(2).reversed())
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 9) {
                Spinner()
                if let c = s.current {
                    RollingText(id: c.id, parts: [.init(text: c.verb, ink: .secondary), .init(text: c.object.isEmpty ? "" : "  " + c.object, ink: .primary)])
                    Spacer(minLength: 6)
                    ElapsedText(since: c.time).font(T.num(11, .medium)).foregroundStyle(Color.faint)
                } else {
                    Text(L("在想下一步")).font(.system(size: 14, weight: .medium)).foregroundStyle(.secondary)
                    Spacer(minLength: 0)
                }
            }
            .clipped()
            // By place, not by action: the row stays and its words roll down into it from the row above.
            ForEach(Array(trail.enumerated()), id: \.offset) { i, a in
                HStack(spacing: 9) {
                    Color.clear.frame(width: 12, height: 1)
                    // Older steps are told apart by a dimmer ink; both inks are ≥ 4.5 : 1 on the card.
                    RollingText(id: a.id, parts: [.init(text: a.verb, ink: .faint), .init(text: "  " + a.object, ink: i == 0 ? .secondary : .faint)],
                                size: 12, weight: .regular, from: .above)
                }
            }
        }
        .padding(.top, 2)
    }
}

struct StoppedNote: View {
    let s: LiveSession
    let long: Bool
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(long ? L("等你超过 15 分钟了，停下前说：") : L("停下来等你，停下前说："))
                .font(T.label).foregroundStyle(long ? Color.wait : .secondary)
                .fixedSize(horizontal: false, vertical: true)
            Text(s.lastSaid ?? L("（没读到）")).font(T.body).foregroundStyle(.secondary).lineLimit(3)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

// MARK: - Inspector: the whole work item

struct SessionInspector: View {
    let s: LiveSession
    @Environment(AppModel.self) private var m

    var body: some View {
        let c = m.card(for: s)
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                VStack(alignment: .leading, spacing: 6) {
                    Text([SessionUse.shown(c?.project ?? s.repo), c?.channel].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " › "))
                        .font(T.small).foregroundStyle(.secondaryInk)
                    Text(c?.title ?? s.shownTitle).font(.system(size: 17, weight: .semibold)).fixedSize(horizontal: false, vertical: true)
                    HStack(spacing: 6) {
                        PulseDot(busy: s.busy)
                        Text(s.busy ? L("在干活") : L("等你")).font(T.label).foregroundStyle(s.busy ? Color.busy : Color.wait)
                        ElapsedText(since: s.statusSince).font(T.num(12, .medium)).foregroundStyle(.secondaryInk)
                    }
                    HostLine(s: s).padding(.top, 2)
                    SessionSendMenu(s: s).padding(.top, 4)
                }
                if c == nil {
                    Text(s.isCodex ? L("这是 Codex 的会话。Codex 不登记任务卡，所以看不出类型、频道、是否在计划内和验收标准。下面只有从会话记录里能确定的东西。")
                                   : L("这个会话没有登记任务卡，所以看不出类型、频道、是否在计划内和验收标准。下面只有从会话记录里能确定的东西。"))
                        .font(T.small).foregroundStyle(Color.wait).fixedSize(horizontal: false, vertical: true)
                }
                ForEach(m.drift(for: s), id: \.self) { d in
                    Label(d, systemImage: "exclamationmark.triangle.fill").font(T.small.weight(.medium)).foregroundStyle(Color.wait)
                }
                ForEach(m.clashText(for: s), id: \.self) { d in
                    Label(d, systemImage: "arrow.triangle.merge").font(T.small.weight(.medium)).foregroundStyle(Color.wait)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if let t = m.cardTroubleText(for: s) {
                    Label(t, systemImage: "doc.badge.ellipsis").font(T.small.weight(.medium)).foregroundStyle(Color.wait)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if let p = c?.problem { Field(L("要解决的问题")) { Text(p) } }
                if let ask = c?.ask ?? s.lastAsk {
                    Field(L("你的原话"), source: c?.ask != nil ? L("任务卡") : L("会话记录里你最近一次发话")) { Text(L("「") + ask + L("」")) }
                }
                Field(L("类型与计划")) {
                    VStack(alignment: .leading, spacing: 4) {
                        if let t = c?.type { Tag(text: TaskCard.typeTitle(t), dot: c?.workClass?.color) } else { Tag(text: L("类型未登记"), symbol: "questionmark.circle", tone: .tertiary) }
                        if let plan = c?.plan, let inPlan = plan.inPlan {
                            Text(inPlan ? L("计划内：") + (plan.ref ?? L("没写出处")) : L("计划外：") + (plan.whyOff ?? L("没写原因")))
                                .foregroundStyle(inPlan ? AnyShapeStyle(.primary) : AnyShapeStyle(Color.wait))
                            if let check = m.planCheck(for: s), check.ok {
                                Label(L("对过计划文件：") + check.text, systemImage: "checkmark.seal").font(T.small).foregroundStyle(.secondaryInk)
                            }
                        } else if let p = s.progress {
                            Text(L("AI 最近一次自报：第 \(p.index)/\(p.total) 项") + (p.label.isEmpty ? "" : L("（\(p.label)）"))
                                 + (p.offTrack == false ? L("，没有跑偏") : p.offTrack == true ? L("，提到计划外的事") : ""))
                            Text(ago(p.time, m.tick)).font(T.meta).foregroundStyle(.faintInk)
                        } else {
                            Text(L("计划未登记")).foregroundStyle(.faintInk)
                        }
                    }
                }
                SessionProcsField(s: s)
                if let steps = c?.steps, !steps.isEmpty {
                    // Steps that came after the plan the task started with: indented, with a tag at the end marking
                    // it added.
                    let added = CardGrowth.added(session: s.sessionId, current: steps.map(\.name))
                    let addedCount = steps.filter { added[$0.name] != nil }.count
                    Field(L("阶段"), source: addedCount == 0 ? nil : L("原计划还留着 \(steps.count - addedCount) 步 · 中途加了 \(addedCount) 步")) {
                        VStack(alignment: .leading, spacing: 6) {
                            ForEach(Array(steps.enumerated()), id: \.offset) { i, st in
                                let when = added[st.name]
                                let state = st.status == "done" ? L("做完了") : st.status == "doing" ? L("正在做") : L("还没做")
                                HStack(alignment: .firstTextBaseline, spacing: 8) {
                                    Image(systemName: st.status == "done" ? "checkmark.circle.fill" : st.status == "doing" ? "circle.dotted.circle" : "circle")
                                        .foregroundStyle(st.status == "doing" ? AnyShapeStyle(Color.busy) : st.status == "done" ? AnyShapeStyle(.secondaryInk) : AnyShapeStyle(Color.faint))
                                    (Text("\(i + 1). \(st.name)")
                                        .foregroundStyle(st.status == "todo" ? AnyShapeStyle(.secondaryInk) : AnyShapeStyle(.primary))
                                        .fontWeight(st.status == "doing" ? .semibold : .regular)
                                     + (when == nil ? Text("") : Text("  ") + Text(Image(systemName: "plus.circle.fill")).font(T.meta).foregroundStyle(Color.wait)
                                        + Text(L(" 新增")).font(T.meta.weight(.semibold)).foregroundStyle(Color.wait)))
                                        .accessibilityLabel(L("第 \(i + 1) 步，\(st.name)，\(state)") + (when == nil ? "" : L("，中途新增，不在原计划里")))
                                    Spacer(minLength: 4)
                                    Button { SendCenter.shared.draft = SessionAsk.step(i + 1, st.name, s, m) } label: { Image(systemName: "paperplane").font(.system(size: 11)).roomy(6, 6) }
                                        .buttonStyle(.borderless).foregroundStyle(.secondaryInk)
                                        .help(L("问这一步的情况：做到哪、依据是什么、还差什么")).accessibilityLabel(L("问第 \(i + 1) 步的情况"))
                                }
                                .padding(.leading, when == nil ? 0 : 18)
                                // Whole sentences: languages put the time in different places.
                                .help(when == nil ? "" : (when!).map { L("开工时的计划里没有这一步，\($0.formatted(.dateTime.month(.defaultDigits).day().hour().minute().locale(Lang.shared.locale))) 加进来的。按任务卡每次保存留下的记录比对。") }
                                      ?? L("开工时的计划里没有这一步，后来加进来的。按任务卡每次保存留下的记录比对。"))
                            }
                        }
                    }
                }
                if let acc = c?.acceptance, !acc.isEmpty {
                    let done = acc.filter { $0.done == true }.count
                    Field(L("验收标准"), source: L("已满足 \(done)/\(acc.count)")) {
                        VStack(alignment: .leading, spacing: 6) {
                            ForEach(Array(acc.enumerated()), id: \.offset) { _, a in
                                HStack(alignment: .firstTextBaseline, spacing: 8) {
                                    Image(systemName: a.done == true ? "checkmark.square.fill" : "square").foregroundStyle(.secondaryInk)
                                    Text(a.text).fixedSize(horizontal: false, vertical: true)
                                }
                            }
                        }
                    }
                }
                SessionFilesField(s: s, scope: c?.scopePaths)
                if let refs = c?.references, !refs.isEmpty {
                    Field(L("参照的成熟做法")) {
                        VStack(alignment: .leading, spacing: 10) {
                            ForEach(Array(refs.enumerated()), id: \.offset) { _, r in
                                VStack(alignment: .leading, spacing: 2) {
                                    if let u = r.url, u.hasPrefix("http"), let url = URL(string: u) {
                                        Link(destination: url) { Text(r.name).roomy() }.font(T.body.weight(.medium))
                                    } else {
                                        Text(r.name).font(T.body.weight(.medium))
                                    }
                                    if let p = r.point { Text(p).font(T.small).foregroundStyle(.secondaryInk).fixedSize(horizontal: false, vertical: true) }
                                }
                            }
                        }
                    }
                }
                if let scope = c?.scopePaths, !scope.isEmpty {
                    Field(L("该改的文件范围")) {
                        VStack(alignment: .leading, spacing: 2) {
                            ForEach(scope, id: \.self) { Text($0).font(.system(size: 11, design: .monospaced)).foregroundStyle(.secondaryInk) }
                        }
                    }
                }
                Field(L("最近的动作")) {
                    VStack(alignment: .leading, spacing: 5) {
                        ForEach(Array(s.actions.suffix(12).reversed())) { a in
                            HStack(alignment: .firstTextBaseline, spacing: 8) {
                                (Text(a.verb).foregroundStyle(.faintInk) + Text("  " + a.object)).lineLimit(2)
                                Spacer(minLength: 6)
                                Text(a.time, style: .time).font(T.num(10, .regular)).foregroundStyle(.faintInk).environment(\.locale, Lang.shared.locale)
                            }
                            .font(T.small)
                        }
                        if s.actions.isEmpty { Text(L("还没读到动作")).foregroundStyle(.faintInk) }
                    }
                }
                HStack {
                    Text(c?.updatedAt.map { L("任务卡更新于 ") + ago($0, m.tick) } ?? (s.isCodex ? L("Codex · 按会话记录判断在不在") : L("\(s.entryText) · 账号 \(s.profile)")))
                        .font(T.meta).foregroundStyle(.faintInk)
                    Spacer()
                    ShowSessionButton(s: s)
                }
            }
            .font(T.body)
            .padding(20)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

struct Field<Content: View>: View {
    let title: String
    let source: String?
    @ViewBuilder let content: Content
    init(_ title: String, source: String? = nil, @ViewBuilder content: () -> Content) {
        self.title = title; self.source = source; self.content = content()
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(title).font(T.label).foregroundStyle(.secondaryInk)
                if let source { Text(source).font(T.meta).foregroundStyle(Color.faint) }
            }
            content.fixedSize(horizontal: false, vertical: true)
        }
    }
}

// MARK: - Overview

struct OverviewView: View {
    @Environment(AppModel.self) private var m

    var body: some View {
        let repos = m.overviewRepos
        var sum: [WorkClass: Int] = [:]
        for r in repos { for (k, v) in r.weeks(at: m.tick)[0].counts { sum[k, default: 0] += v } }
        return ScrollView {
            VStack(alignment: .leading, spacing: 30) {
                if m.gitMissing { GitMissingNote() }
                DecisionList()
                OverviewHero(counts: sum, unread: m.commitsUnread)
                VStack(spacing: 0) {
                    HStack(spacing: 20) {
                        Text(L("项目 · 计划")).frame(width: 180, alignment: .leading)
                        Text(L("此刻")).frame(width: 90, alignment: .leading)
                        Text(L("近 7 天的提交")).frame(minWidth: 160, maxWidth: .infinity, alignment: .leading)
                        Text(L("过程占比 · 4 周")).explain("过程占比").frame(width: 100, alignment: .leading)  // not UI text: glossary key
                        Text(L("最新提交")).frame(minWidth: 160, maxWidth: 320, alignment: .leading)
                    }
                    .font(T.label).foregroundStyle(.secondary)
                    .padding(.horizontal, 10).padding(.bottom, 8)
                    Divider()
                    ForEach(repos) { r in
                        // The row makes itself one element and the click sits outside it, so a screen reader hears
                        // a button but cannot press it. The press is given to the row's own element here.
                        RepoRow(r: r).onTapGesture { m.page = .project(r.id) }.byKeyboard { m.page = .project(r.id) }
                            .accessibilityAction { m.page = .project(r.id) }
                            .accessibilityHint(L("打开这个项目的计划和提交"))
                        Divider().opacity(0.6)
                    }
                }
                .padding(.horizontal, 10).padding(.vertical, 16)
                .glassCard()   // on glass, so the window's light lines stay behind the rows
                .animation(.smooth, value: repos.map(\.id))
                if repos.isEmpty { ProgressView(L("正在读各项目的提交…")).frame(maxWidth: .infinity, minHeight: 200) }
                Text(L("只列项目文件夹（设置里选的）下直接的 git 仓库；不在这些仓库里的会话，在「此刻」页看。近 8 周没有提交的项目 \(m.quietRepoCount) 个，没有列出。一周少于 10 次提交不算比例。"))
                    .font(T.meta).foregroundStyle(Color.faint).fixedSize(horizontal: false, vertical: true)
            }
            .padding(T.pad)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(alignment: .top) { EdgeLight() }
        .background(Color.canvas)
        .navigationTitle(L("全盘"))
        .toolbar { ToolbarItem { MethodButton() } }
    }
}

/// First on the overview while the board finds no git on this Mac: what it cannot read without it, and macOS's own
/// installer for it, put up only when the user asks.
struct GitMissingNote: View {
    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(Color.wait).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(L("这台电脑上没有 git")).fontWeight(.semibold)
                Text(L("看板读提交、画系统结构、查改动都要用它。git 在苹果免费的命令行开发工具里，装好以后，看板一分钟内自己接着读。"))
                    .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            .font(T.body)
            Spacer(minLength: 8)
            Button { DevTools.offer() } label: { Text(L("安装命令行开发工具…")).roomy() }
        }
        .padding(14)
        .glassCard()
    }
}

/// The section of the few things only the user can move, first on the overview.
struct DecisionList: View {
    @Environment(AppModel.self) private var m
    var body: some View {
        let ds = m.decisions
        if !ds.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(L("需要你拍板")).font(.system(size: 20, weight: .semibold))
                    Text("\(ds.count)").font(T.num(15, .medium)).foregroundStyle(.secondary)
                    // The menu bar panel lists the waiting AIs in a group of their own and counts the rest; the same split here,
                    // so it is clear why the two numbers differ.
                    let waits = ds.filter { $0.id.hasPrefix("wait-") }.count
                    Text(L("只有你能推动的事：定版、补材料、验收、写下计划、修好读不了的计划文件") + (waits > 0 ? L("；其中 \(waits) 个是 AI 等你回话超过 15 分钟") : "")).font(T.small).foregroundStyle(.primary)   // runs under the key light: primary ink keeps it ≥ 4.5 : 1
                }
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(ds) { d in
                        DecisionRow(d: d)
                        if d.id != ds.last?.id { Divider().opacity(0.5) }
                    }
                }
                .glassCard()
            }
        }
    }
}

struct DecisionRow: View {
    let d: AppModel.Decision
    @Environment(AppModel.self) private var m
    @State private var hover = false
    var body: some View {
        Button {
            // A waiting AI goes straight to its details, as the Dock menu does: the project page would make one look for its card again.
            if d.id.hasPrefix("wait-") { m.show(session: String(d.id.dropFirst("wait-".count))) }
            else if let r = d.repo { m.page = .project(r.id) }
        } label: {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Image(systemName: d.symbol).font(.system(size: 12))
                    .foregroundStyle(d.urgent || d.symbol.hasPrefix("exclamation") ? AnyShapeStyle(Color.wait) : AnyShapeStyle(.secondary))
                    .frame(width: 16)
                Text(d.text).font(T.body).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 8)
                if d.repo != nil { Image(systemName: "chevron.right").font(.system(size: 9, weight: .semibold)).foregroundStyle(Color.faint).flipsForRightToLeftLayoutDirection(true) }
            }
            .padding(.horizontal, 14).padding(.vertical, 10)
            .background(hover && d.repo != nil ? Color.tileHover : .clear)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .hovering { hover = $0 }
    }
}

struct OverviewHero: View {
    let counts: [WorkClass: Int]
    /// The commits are not known: a dash and why, no share worked out from nothing.
    let unread: Bool

    static func text(_ counts: [WorkClass: Int], unread: Bool) -> (share: String, line: String) {
        if unread { return ("—", L("提交还没读到")) }
        let total = counts.values.reduce(0, +)
        let proc = counts[.process] ?? 0
        let pct = total > 0 ? Int((Double(proc) / Double(total) * 100).rounded()) : 0
        return ("\(pct)%", L("共 \(total.formatted(.number.locale(Lang.shared.locale))) 次：交付 \((total - proc).formatted(.number.locale(Lang.shared.locale))) 次，过程与记录 \(proc.formatted(.number.locale(Lang.shared.locale))) 次"))
    }

    var body: some View {
        let text = Self.text(counts, unread: unread)
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .firstTextBaseline, spacing: 14) {
                Text(text.share).font(T.num(52)).modifier(BigNumberInk()).contentTransition(.numericText()).animation(.smooth, value: text.share)
                VStack(alignment: .leading, spacing: 3) {
                    Text(L("近 7 天的提交是过程与记录")).font(.system(size: 15, weight: .medium))
                    Text(text.line).font(T.body).foregroundStyle(.secondary).monospacedDigit()
                }
                Spacer()
                LastEvent()
            }
            ClassBar(counts: counts, height: 10)
            Legend()
        }
    }
}

struct RepoRow: View {
    let r: RepoState
    @Environment(AppModel.self) private var m
    @State private var hover = false

    var body: some View {
        let weeks = r.weeks(at: m.tick)
        let flash = (r.flashUntil ?? .distantPast) > m.tick
        let w0 = weeks[0]
        HStack(alignment: .center, spacing: 20) {
            VStack(alignment: .leading, spacing: 2) {
                Text(r.name).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                PlanLine(r: r, active: w0.total > 0)
            }
            .frame(width: 180, alignment: .leading)
            LiveCell(sessions: m.sessions(in: r.name)).frame(width: 90, alignment: .leading)
            Group {
                if let err = r.error {
                    Label(err, systemImage: "exclamationmark.triangle.fill").font(T.meta).foregroundStyle(Color.wait).lineLimit(2)
                } else if !r.loaded {
                    ProgressView().controlSize(.small)
                } else if w0.total == 0 {
                    Text(L("这 7 天没有提交")).font(T.meta).foregroundStyle(Color.faint)
                } else {
                    VStack(alignment: .leading, spacing: 5) {
                        ClassBar(counts: w0.counts, height: 8)
                        Text(L("\(w0.total) 次 · 交付 \(w0.total - (w0.counts[.process] ?? 0)) · 过程 \(w0.counts[.process] ?? 0)"))
                            .font(T.meta).foregroundStyle(.secondary).monospacedDigit()
                    }
                }
            }
            .frame(minWidth: 160, maxWidth: .infinity, alignment: .leading)
            ProcessSpark(weeks: weeks).frame(width: 100, alignment: .leading)
            Group {
                if let c = r.commits.first {
                    HStack(spacing: 7) {
                        ClassDot(c: c.cls)
                        CommitTitle(subject: c.subject)
                        Spacer(minLength: 4)
                        Text(ago(c.time, m.tick)).font(T.meta).foregroundStyle(Color.faint)
                    }
                } else { Text("—").foregroundStyle(Color.faint) }
            }
            .frame(minWidth: 160, maxWidth: 320, alignment: .leading)
        }
        .padding(.vertical, 12).padding(.horizontal, 10)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous)
            .fill(flash ? Color.busy.opacity(0.12) : hover ? Color.tile : .clear))
        .contentShape(Rectangle())
        .hovering { hover = $0 }
        .animation(.easeOut(duration: 0.6), value: flash)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
    }
}

/// The plan in one line: which version, draft or approved, days left; or that there is none.
struct PlanLine: View {
    let r: RepoState
    let active: Bool
    @Environment(AppModel.self) private var m
    var body: some View {
        if let v = r.planVersion {
            let left = v.deadline.flatMap(dayDate).map { Calendar.current.dateComponents([.day], from: m.today, to: $0).day ?? 0 }
            // The column is 180 wide: a version title would push the numbers out of sight, so it sits in the tip.
            Text(v.id + (r.planIsDraft ? L(" · 草稿") : r.itemCount.map { L(" · 做完 \($0.shown)") } ?? (r.contractError == nil ? "" : L(" · 进度没算出来")))
                 + (left.map { $0 == 1 ? L(" · 剩 1 天") : $0 >= 0 ? L(" · 剩 \($0) 天") : $0 == -1 ? L(" · 过期 1 天") : L(" · 过期 \(-$0) 天") } ?? ""))
                .font(T.meta).foregroundStyle(.secondary).lineLimit(1)
                .help([v.title ?? "", r.itemCount?.help ?? "", r.contractError ?? ""].filter { !$0.isEmpty }.joined(separator: "\n"))
        } else if r.planError != nil {
            Text(L("计划文件读不了")).font(T.meta).foregroundStyle(Color.wait).lineLimit(1)
        } else if r.plan != nil {
            Text(L("计划里没有在做的版本")).font(T.meta).foregroundStyle(active ? Color.wait : .secondary).lineLimit(1)
        } else {
            Label(active ? L("没有计划 · 去规划 ›") : L("没有计划"), systemImage: active ? "exclamationmark.triangle.fill" : "minus")
                .labelStyle(TightLabel())
                .font(T.meta).foregroundStyle(active ? Color.wait : .secondary).lineLimit(1)
                .help(active ? L("这周有提交，但没有写下计划：看不出做的是不是你要的。点这一行到项目页，再点「让 AI 起草计划」") : L("没有写下计划"))
        }
    }
}

struct TightLabel: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 4) { configuration.icon.font(.system(size: 9)); configuration.title }
    }
}

struct LiveCell: View {
    let sessions: [LiveSession]
    @Environment(AppModel.self) private var m
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            ForEach(sessions) { s in
                HStack(spacing: 6) {
                    PulseDot(busy: s.busy, size: 7)
                    ElapsedText(since: s.statusSince).font(T.num(12, .medium))
                        .foregroundStyle(!s.busy && s.waitingMinutes(at: m.tick) > 15 ? Color.wait : .secondary)
                }
            }
            if sessions.isEmpty { Text("—").font(T.meta).foregroundStyle(Color.faint) }
        }
    }
}

// MARK: - Project: the plan (future), the AI on it now (present), and what was done (past), each traceable to its source

struct ProjectView: View {
    let repo: RepoState
    @Environment(AppModel.self) private var m

    var body: some View {
        @Bindable var m = m
        @Bindable var arch = ArchStore.shared
        let live = m.sessions(in: repo.name)
        Group {
            if arch.tab == .structure {
                ArchScreen(repo: repo).id(repo.id)
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 40) {
                        PlanPanel(repo: repo, fit: $m.fitFilter)
                        if !live.isEmpty {
                            VStack(alignment: .leading, spacing: 14) {
                                SectionHead(title: L("现在在做"), sub: L("这个项目上的 AI，点开看任务卡"))
                                SessionCollection(sessions: live)
                            }
                        }
                        WorkLog(repo: repo, cls: $m.classFilter, fit: $m.fitFilter)
                    }
                    .padding(T.pad)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .id(repo.id)   // a different project starts at the top, not at the last one's scroll position
                .background(alignment: .top) { EdgeLight() }
                .background(Color.canvas)
            }
        }
        .navigationTitle(repo.name)
        .navigationSubtitle(repo.path.replacingOccurrences(of: Paths.home, with: "~"))
        .toolbar {
            ToolbarItem(placement: .principal) {
                Picker(L("看什么"), selection: $arch.tab) {
                    Text(L("计划与提交")).tag(ArchStore.Tab.plan)
                    Text(L("系统结构")).tag(ArchStore.Tab.structure)
                }
                .pickerStyle(.segmented).labelsHidden().fixedSize()
            }
            if arch.tab == .plan && !live.isEmpty { ToolbarItem { LayoutPicker() } }
            ToolbarItem { MethodButton() }
            ToolbarItem { InspectorToggle() }
        }
    }
}

struct SectionHead: View {
    let title: String
    let sub: String?
    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(title).font(.system(size: 20, weight: .semibold))
            if let sub { Text(sub).font(T.small).foregroundStyle(.secondary) }
        }
    }
}

/// A sentence with one number set in its own font. The sentence comes from L() whole, so each language keeps its own
/// word order; the number is found in it and given the font.
func numbered(_ sentence: String, _ number: String, _ font: Font) -> Text {
    guard let r = sentence.range(of: number) else { return Text(sentence) }
    return Text(String(sentence[..<r.lowerBound])) + Text(number).font(font) + Text(String(sentence[r.upperBound...]))
}

extension ContractStatus {
    /// The project's stage in the pages' language, by the calculator's code (versions-lib.mjs); its own word when the code is new.
    var modeTitle: String? {
        switch mode {
        case "building": return L("开发中")
        case "maintenance": return L("维护期")
        case "paused": return L("暂停")
        default: return modeZh
        }
    }
}

/// The future: the goal, the versions in order, and the current version's items, exactly as the plan file says.
struct PlanPanel: View {
    let repo: RepoState
    @Binding var fit: PlanFit?
    @State private var open: Set<String> = []
    @State private var showParking = false

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .firstTextBaseline) {
                SectionHead(title: L("计划"), sub: repo.plan == nil ? nil : L("来自 docs/versions.json，你和 AI 一起定的"))
                Spacer()
                if let mode = repo.contract?.modeTitle { Text(L("项目阶段：") + mode).font(T.small).foregroundStyle(.primary) }   // top-right row sits under the key light: primary ink keeps it ≥ 4.5 : 1
            }
            if let plan = repo.plan, let v = repo.planVersion {
                if let g = plan.productGoal, !g.isEmpty {
                    (Text(L("产品目标  ")).font(T.label).foregroundStyle(.secondary) + Text(g).font(T.body))
                        .fixedSize(horizontal: false, vertical: true)
                }
                Roadmap(versions: plan.versions, current: v.id)
                VersionBlock(repo: repo, v: v, fit: $fit, open: $open)
                if let park = plan.parkingLot?.filter({ $0.takenInto == nil }), !park.isEmpty {
                    VStack(alignment: .leading, spacing: 8) {
                        Button { withAnimation(.smooth) { showParking.toggle() } } label: {
                            HStack(spacing: 6) {
                                Image(systemName: "chevron.right").rotationEffect(.degrees(showParking ? 90 : 0)).font(.system(size: 10, weight: .semibold)).flipsForRightToLeftLayoutDirection(true)
                                Text(L("停车场：\(park.count) 个想法先放着，不在这一版做")).explain("停车场")  // not UI text: glossary key
                            }
                            .roomy()
                        }
                        .buttonStyle(.plain).font(T.body).foregroundStyle(.secondary)
                        if showParking {
                            ForEach(Array(park.enumerated()), id: \.offset) { _, p in
                                HStack(alignment: .firstTextBaseline, spacing: 8) {
                                    Text("•").foregroundStyle(Color.faint)
                                    Text(p.idea ?? "").font(T.small).fixedSize(horizontal: false, vertical: true)
                                    if let on = p.on { Text(on).font(T.meta).foregroundStyle(Color.faint) }
                                }
                                .padding(.leading, 16)
                            }
                        }
                    }
                }
            } else if repo.plan != nil {
                Text(L("计划文件里的版本都已结束，现在没有在做的版本。AI 接下来做的事都对不上计划。"))
                    .font(T.body).foregroundStyle(Color.wait).fixedSize(horizontal: false, vertical: true)
            } else if let err = repo.planError {
                Label(err, systemImage: "exclamationmark.triangle.fill").font(T.body).foregroundStyle(Color.wait)
                    .fixedSize(horizontal: false, vertical: true)
                Text(L("怎么办：把上面这句话原样发给这个项目里的 AI，让它照版本规范把 docs/versions.json 修好。修好后这里会自己变回来。"))
                    .font(T.small).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
            } else {
                NoPlanNote(commits: repo.commits.count, name: repo.name, path: repo.path)
            }
        }
    }
}

struct NoPlanNote: View {
    let commits: Int
    let name: String
    let path: String
    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: "exclamationmark.triangle.fill").font(.system(size: 16)).foregroundStyle(Color.wait).padding(.top, 1)
            VStack(alignment: .leading, spacing: 6) {
                Text(L("这个项目没有写下计划")).font(.system(size: 15, weight: .semibold))
                Text(L("没有目标、没有条目、没有「这一版不做什么」，所以看不出 AI 做的事是不是你要的") + (commits > 0 ? L("：下面近 8 周的 \(commits) 次提交，没有一次能判断计划内还是计划外。") : L("。")))
                    .font(T.body).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                Text(L("补上的办法：让 AI 起草这个项目的版本计划（一句话目标、不超过 7 项、每项怎么验收、到期日，写在 docs/versions.json），你看过、定版之后开始对照。"))
                    .font(T.body).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                PlanStartActions(name: name, path: path).padding(.top, 6)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: T.radius, style: .continuous).fill(Color.wait.opacity(0.07)))
    }
}

/// Versions in order: where the current one sits between what shipped and what comes next.
struct Roadmap: View {
    let versions: [PlanFile.Version]
    let current: String

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(Array(Self.order(versions).enumerated()), id: \.element.id) { i, v in
                    if i > 0 { Image(systemName: "arrow.right").font(.system(size: 10, weight: .semibold)).foregroundStyle(Color.faint).flipsForRightToLeftLayoutDirection(true).accessibilityHidden(true) }
                    let cur = v.id == current, st = Self.state(v, current: current)
                    HStack(spacing: 6) {
                        Image(systemName: st.symbol).accessibilityLabel(st.label)
                            .font(.system(size: 11)).foregroundStyle(cur ? AnyShapeStyle(.primary) : AnyShapeStyle(Color.faint))
                        Text(v.id).font(T.num(12, .semibold))
                        Text(v.title ?? "").font(T.small).lineLimit(1)
                        if let d = v.deadline { Text(shortDay(v.start) + "–" + shortDay(d)).font(T.num(11, .regular)).foregroundStyle(.secondary) }
                    }
                    .padding(.horizontal, 10).padding(.vertical, 6)
                    .background(Capsule().fill(cur ? Color.tileHover : Color.clear))
                    .overlay(Capsule().strokeBorder(Color.primary.opacity(cur ? 0 : 0.1)))
                    .foregroundStyle(cur ? AnyShapeStyle(.primary) : AnyShapeStyle(.secondary))
                }
            }
        }
    }

    /// The versions by number (v1.2 before v1.10); ids that are not version numbers go last, in file order.
    static func order(_ vs: [PlanFile.Version]) -> [PlanFile.Version] {
        func number(_ id: String) -> [Int] {
            let parts = id.drop { !$0.isNumber }.split(separator: ".").map { Int($0) }
            return parts.isEmpty || parts.contains(nil) ? [Int.max] : parts.compactMap { $0 }
        }
        return vs.enumerated().sorted { a, b in
            let x = number(a.element.id), y = number(b.element.id)
            return x != y ? x.lexicographicallyPrecedes(y) : a.offset < b.offset
        }.map(\.element)
    }

    /// The mark and the words for a version on the roadmap. A cancelled version has its own, so it reads neither as
    /// shipped nor as not started.
    static func state(_ v: PlanFile.Version, current: String) -> (symbol: String, label: String) {
        switch v.phase {
        case "cancelled": return ("xmark.circle", L("已取消"))
        case "released": return ("checkmark.circle.fill", L("已完成"))
        default: break
        }
        if v.id == current { return ("largecircle.fill.circle", L("当前版本")) }
        if v.phase == "active" { return ("circle.lefthalf.filled", L("进行中")) }
        return ("circle", L("还没开始"))
    }
}

func shortDay(_ s: String?) -> String {
    guard let s, let d = dayDate(s) else { return "?" }
    if let e = englishDay(d) { return e }
    let c = Calendar.current.dateComponents([.month, .day], from: d)
    return "\(c.month ?? 0)/\(c.day ?? 0)"
}

/// The version being worked on: goal, deadline, items with how much real work points at each, what it leaves out,
/// and how the commits since it started line up with it.
struct VersionBlock: View {
    let repo: RepoState
    let v: PlanFile.Version
    @Binding var fit: PlanFit?
    @Binding var open: Set<String>
    @Environment(AppModel.self) private var m
    @State private var allReasons = false

    var body: some View {
        let items = v.items ?? []
        let pm = repo.planMix()
        let since = pm.since, perItem = pm.perItem, mix = pm.mix, bare = pm.bare, relevant = pm.relevant, offShare = pm.offShare
        let daysLeft = v.deadline.flatMap(dayDate).map { Calendar.current.dateComponents([.day], from: m.today, to: $0).day ?? 0 }

        return VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 6) {
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Text("\(v.id) · \(v.title ?? "")").font(T.cardTitle)
                    Text(repo.planIsDraft ? L("草稿，还没定版") : repo.itemCount?.stage ?? L("已定版，在做")).font(T.label)
                        .foregroundStyle(repo.planIsDraft ? Color.wait : .secondary)
                        .explain(repo.planIsDraft ? "草稿" : "定版")  // not UI text: glossary key
                    Spacer()
                    if let c = repo.itemCount {
                        numbered(L("做完 \(c.text) 项"), c.text, T.num(15)).font(T.body).foregroundStyle(.primary).help(c.help)
                    }
                    if let d = daysLeft {
                        let n = abs(d)
                        (Text(repo.itemCount == nil ? "" : "· ")
                         + numbered(d >= 0 ? (n == 1 ? L("还剩 1 天") : L("还剩 \(n) 天")) : (n == 1 ? L("已过期 1 天") : L("已过期 \(n) 天")), "\(n)", T.num(15)))
                            .font(T.body).foregroundStyle(d < 0 ? Color.wait : .primary)
                        Text(L("· \(shortDay(v.deadline)) 到期")).font(T.small).foregroundStyle(.primary)   // top-right row sits under the key light: primary ink keeps it ≥ 4.5 : 1
                    }
                }
                if let g = v.goal { Text(g).font(T.body).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
                if let sc = repo.planScope {
                    if let t = sc.addedText {
                        Label(t, systemImage: "plus.circle").font(T.small).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                    if let t = sc.lateText {
                        Label(t, systemImage: "clock.badge.exclamationmark").font(T.small.weight(.medium)).foregroundStyle(Color.wait)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                if let e = repo.contractError {
                    Label(e + (repo.contract == nil ? L("。") : L("。上面是之前算的。")), systemImage: "exclamationmark.triangle.fill").font(T.small).foregroundStyle(Color.wait)
                }
                if repo.planIsDraft {
                    Text(L("草稿还没经你定版：下面按草稿的条目对照，定版前条目和范围都可能变。"))
                        .font(T.small).foregroundStyle(.secondary)
                }
            }
            if repo.planIsDraft { ApprovePanel(repo: repo, v: v) } else if ClosePanel.due(v) { ClosePanel(repo: repo, v: v) }

            StageBands(repo: repo, v: v, items: items, perItem: perItem, bare: bare, open: $open)

            if let nd = v.notDoing, !nd.isEmpty {
                VStack(alignment: .leading, spacing: 5) {
                    Text(L("这一版不做")).font(T.label).foregroundStyle(.secondary).explain("这一版不做")  // not UI text: glossary key
                    ForEach(nd, id: \.self) { t in
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Image(systemName: "xmark").font(.system(size: 9, weight: .bold)).foregroundStyle(Color.faint).accessibilityLabel(L("不做"))
                            Text(t).font(T.small).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
            }

            if !since.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    // The hint goes under the sentence, and the chips onto a second line, when a line is too short, so
                    // words stay whole in the longer languages.
                    LineOrStack(spacing: 6, lineSpacing: 2, onBaseline: true) {
                        let n = repo.activeVersions.count
                        Text(n > 1 ? L("\(shortDay(repo.planStartDay)) 以来的提交，对照 \(n) 个进行中版本的计划") : L("\(shortDay(repo.planStartDay)) 开始以来的提交，对照计划"))
                            .font(T.label).foregroundStyle(.secondary)
                        Text(L("点一项，下面只看那些")).font(T.meta).foregroundStyle(Color.faint)
                    }
                    FlowRow(spacing: 8) {
                        ForEach([PlanFit.planned, .unplanned, .incident, .docs], id: \.self) { f in
                            FilterChip(title: f.title, count: mix[f] ?? 0, on: fit == f, warn: f == .unplanned && offShare > 0.25 && relevant >= 5, term: f.rawValue) {
                                withAnimation(.smooth) { fit = fit == f ? nil : f }
                            }
                        }
                    }
                    if relevant >= 5 && offShare > 0.25 {
                        Label(L("改代码的提交里 \(Int((offShare * 100).rounded()))% 没有写对应哪一项（\(pm.off)/\(relevant)）。是计划变了，还是做了计划外的事？"),
                              systemImage: "exclamationmark.triangle.fill")
                            .font(T.small.weight(.medium)).foregroundStyle(Color.wait).fixedSize(horizontal: false, vertical: true)
                    }
                    if !bare.isEmpty {
                        Text(L("其中 \(bare.values.reduce(0, +)) 次提到了条目编号（如 \(bare.keys.sorted().first ?? "")），但没写成 (A1) 这种格式，按规则仍算计划外。"))
                            .font(T.meta).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            if let rs = repo.contract?.active?.reasons, !rs.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(Array(rs.prefix(allReasons ? rs.count : 4).enumerated()), id: \.offset) { _, r in
                        Label(ToolWords.shown(r.text), systemImage: r.level == "ok" ? "checkmark.circle" : "exclamationmark.triangle.fill")
                            .font(T.small).foregroundStyle(r.level == "ok" ? AnyShapeStyle(.secondary) : AnyShapeStyle(Color.wait))
                    }
                    if rs.count > 4 {
                        Button { withAnimation(.smooth) { allReasons.toggle() } } label: { Text(allReasons ? L("收起") : L("还有 \(rs.count - 4) 条")).roomy() }
                            .buttonStyle(.link).font(T.small).padding(.leading, 22)
                    }
                    // The board has no page that lists these changes, so a line says what to do about them.
                    if rs.contains(where: { $0.kind == "review" }) {
                        Text(L("怎么办：在这个项目的对话里跟 AI 说「把定版后的改动逐条念给我」，没问题就说「看过了」，它会记进计划文件。"))
                            .font(T.small).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true).padding(.leading, 22)
                    }
                }
            }
        }
    }
}

/// The four stages of an item on the plan page, top to bottom. A blocked item is still being worked on, so
/// it sits with the ones in progress; an item the user agreed to cut is in no stage.
enum PlanStage: CaseIterable {
    case notStarted, doing, waiting, accepted

    static func of(_ it: PlanFile.Item) -> PlanStage? {
        switch it.status ?? "todo" {
        case "doing", "blocked": return .doing
        case "done": return .waiting
        case "accepted": return .accepted
        case "cut": return nil
        default: return .notStarted
        }
    }
    var title: String {
        switch self {
        case .notStarted: return L("没开始")
        case .doing: return L("在做")
        case .waiting: return L("等你验收")
        case .accepted: return L("你已验收")
        }
    }
    var explain: String {
        switch self {
        case .notStarted: return L("还没有 AI 接手。")
        case .doing: return L("AI 在做，做完附上证据交给你。")
        case .waiting: return L("照验收步骤试一遍，再点通过或打回。")
        case .accepted: return L("你试过、点了通过。")
        }
    }
}

/// The plan's items as four bands from top to bottom: not started, in progress, waiting for the user, signed off.
/// The band waiting for the user is framed in orange, and the item that has waited longest is open there already, so
/// its steps and the Pass / Send back buttons are in front of the user.
struct StageBands: View {
    let repo: RepoState
    let v: PlanFile.Version
    let items: [PlanFile.Item]
    let perItem: [String: [Commit]]
    let bare: [String: Int]
    @Binding var open: Set<String>

    var body: some View {
        let cut = items.filter { $0.status == "cut" }
        VStack(alignment: .leading, spacing: 8) {
            ForEach(PlanStage.allCases, id: \.self) { st in
                StageBand(stage: st, repo: repo, v: v, items: items.filter { PlanStage.of($0) == st }, perItem: perItem, bare: bare, open: $open)
            }
            if !cut.isEmpty {
                Text(L("砍掉的 \(cut.count) 项：\(cut.map { "\($0.id) \($0.title)" }.joined(separator: L("；")))"))
                    .font(T.small).foregroundStyle(Color.faint).fixedSize(horizontal: false, vertical: true)
            }
        }
        // Once the commits are read, so the wait can be told; again for another version.
        .task(id: v.id + (repo.loaded ? "+" : "")) {
            if repo.loaded, !repo.planIsDraft, let w = Self.longest(items, perItem) { open.insert(w) }
        }
    }

    /// The item handed over longest ago, among those waiting with evidence: the one whose newest commit is the oldest
    /// (handing over is the last commit of an item, and work after a Send back makes it new again). An item no commit
    /// names comes first: nothing shows when it was handed over. Ties keep the plan's order.
    static func longest(_ items: [PlanFile.Item], _ perItem: [String: [Commit]]) -> String? {
        items.filter { $0.status == "done" && $0.evidence != nil }
            .min { (perItem[$0.id]?.first?.time ?? .distantPast) < (perItem[$1.id]?.first?.time ?? .distantPast) }?.id
    }
}

/// One band: on the left its name, how many items it holds and what it means; on the right one row per item. A band
/// with nothing in it is one line, its name and 「0」.
struct StageBand: View {
    let stage: PlanStage
    let repo: RepoState
    let v: PlanFile.Version
    let items: [PlanFile.Item]
    let perItem: [String: [Commit]]
    let bare: [String: Int]
    @Binding var open: Set<String>

    var body: some View {
        let mark = stage == .waiting
        if items.isEmpty {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text(stage.title).font(T.label).foregroundStyle(.secondary)
                Text("0").font(T.num(13, .medium)).foregroundStyle(Color.faint)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 14).padding(.vertical, 8)
            .glassCard()
            .accessibilityElement(children: .combine)
        } else {
            // The band's name beside its items while they keep room for a readable line; above them otherwise.
            SideOrTop(side: 218, minMain: 460) {   // 190 of text and its padding on either side
                VStack(alignment: .leading, spacing: 4) {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(stage.title).font(T.section).foregroundStyle(mark ? Color.wait : .primary)
                        Text("\(items.count)").font(T.num(15, .semibold)).foregroundStyle(mark ? Color.wait : .secondary)
                    }
                    Text(stage.explain).font(T.meta).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 14).padding(.vertical, 10)
                .accessibilityElement(children: .combine)
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(items) { it in
                        ItemRow(repo: repo, v: v, it: it, commits: perItem[it.id] ?? [], bare: bare[it.id] ?? 0, open: open.contains(it.id)) {
                            withAnimation(.smooth) { if open.contains(it.id) { open.remove(it.id) } else { open.insert(it.id) } }
                        }
                        if it.id != items.last?.id { Divider().opacity(0.5) }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .glassCard()
            .overlay {
                if mark { RoundedRectangle(cornerRadius: T.glassRadius, style: .continuous).strokeBorder(Color.wait, lineWidth: 1.5).allowsHitTesting(false) }
            }
        }
    }
}

/// The one sentence under an item's title: who is on it and at which step, or what it waits for.
enum ItemLine {
    static func text(_ it: PlanFile.Item, worker: (name: String, card: TaskCard)?, next: Bool) -> String {
        let st = it.status ?? "todo"
        if let w = worker, st == "todo" || st == "doing" {
            guard let n = w.card.steps?.count, n > 0 else { return L("「\(w.name)」在做，任务卡上没写步骤") }
            if let s = w.card.currentStep { return L("「\(w.name)」在做，第 \(s.index)/\(n) 步：\(s.name)") }
            return L("「\(w.name)」在做，任务卡上 \(n) 步都标了做完")
        }
        switch st {
        case "doing": return L("在做，现在没有开着的对话登记这一项")
        case "blocked": return it.note == nil ? L("卡住了，计划里没写原因") : L("卡住了，原因在下面")
        case "done": return it.evidence == nil ? L("AI 说做完了，但没附证据，先让它补上") : L("AI 交来了证据，等你照验收步骤试一遍")
        case "accepted": return L("你验收通过了")
        case "cut": return L("你同意砍掉了")
        default: return next ? L("还没有 AI 接手，排在最前，可以交给 AI 做") : L("还没有 AI 接手")
        }
    }
}

struct ItemRow: View {
    let repo: RepoState
    let v: PlanFile.Version
    let it: PlanFile.Item
    let commits: [Commit]
    let bare: Int
    let open: Bool
    let toggle: () -> Void
    @Environment(AppModel.self) private var m
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var showCommits = false
    @State private var hover = false
    private let focus = SessionFocus.shared

    /// The open conversation whose task card is on this item (the same test as ItemActions' worker).
    private func worker(_ now: Date) -> (name: String, card: TaskCard)? {
        for s in m.sessions where !s.isStale(at: now) {
            if let c = m.card(for: s), c.plan?.item == it.id, c.project == repo.name || s.repo == repo.name { return (s.shownTitle, c) }
        }
        return nil
    }

    /// The same conversation, for lighting the row and the card beside it. Worked out at the time the stale lists are
    /// (`staleClock`, which moves only when a conversation turns stale), so the row is not drawn again at each clock move.
    private var hand: LiveSession? {
        let at = m.staleClock
        return m.sessions.first { s in
            !s.isStale(at: at) && m.card(for: s).map { $0.plan?.item == it.id && ($0.project == repo.name || s.repo == repo.name) } == true
        }
    }

    var body: some View {
        let late = it.status == "done" && it.evidence == nil
        let w = hand
        // A conversation is pointed at on this page: the item it works on stays lit, the others step back.
        let dim = focus.hover != nil && focus.hover != w?.id
        let facts = w.map { SessionFacts.make($0, card: m.card(for: $0)) }
        VStack(alignment: .leading, spacing: 8) {
            // The due button sits before the commit column, so the column lines up on every row. Centred, not on
            // the title's baseline: the button is taller than the title line and would push it down.
            HStack(alignment: .center, spacing: 12) {
                Button(action: toggle) {
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        Image(systemName: it.symbol).font(.system(size: 13))
                            .foregroundStyle(it.status == "blocked" ? AnyShapeStyle(Color.wait) : AnyShapeStyle(.secondary))
                        Text(it.id).font(T.num(12, .semibold)).foregroundStyle(.secondary).frame(width: 26, alignment: .leading)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(it.title).font(T.body).foregroundStyle(it.status == "cut" ? AnyShapeStyle(Color.faint) : AnyShapeStyle(.primary))
                                .strikethrough(it.status == "cut").lineLimit(1).truncationMode(.tail).help(it.title)
                            // Who is on it comes from the open conversations, and an idle one counts only for two
                            // hours: this one line reads the clock, not the page around it.
                            ClockText { now in ItemLine.text(it, worker: worker(now), next: ItemQuick.next(v) == it.id) }
                                .font(T.small).foregroundStyle(late ? AnyShapeStyle(Color.wait) : AnyShapeStyle(.secondary))
                                .fixedSize(horizontal: false, vertical: true)
                                .floatNote(facts?.title ?? "", facts.map { $0.lines + [open ? L("再点一次收起") : L("点一下展开，展开后可以打开这个对话。")] } ?? [])
                            if let n = it.note { Label(n, systemImage: "person.fill.questionmark").font(T.small).foregroundStyle(Color.wait).fixedSize(horizontal: false, vertical: true) }
                        }
                        Spacer(minLength: 0)
                    }
                    .roomy()
                }
                .buttonStyle(.plain)
                .keyboardFocus { v in if let w { focus.point(w.id, v) } }
                ItemQuick(repo: repo, v: v, it: it, open: open, toggle: toggle)
                Button(action: toggle) {
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        ClockText { now in commits.isEmpty ? (bare > 0 ? L("提到 \(bare) 次，未按格式") : repo.commitsUnread ? L("提交还没读到") : L("还没有对应提交")) : L("\(commits.count) 次提交 · 最近 \(ago(commits[0].time, now))") }
                            .font(T.meta).foregroundStyle(Color.faint)
                        Image(systemName: "chevron.right").font(.system(size: 9, weight: .semibold)).foregroundStyle(Color.faint)
                            .rotationEffect(.degrees(open ? 90 : 0)).flipsForRightToLeftLayoutDirection(true)
                    }
                    .roomy()
                }
                .buttonStyle(.plain).accessibilityLabel(open ? L("收起 \(it.id)") : L("展开 \(it.id)"))
            }
            if open {
                VStack(alignment: .leading, spacing: 6) {
                    // Opened, the item holds on to the conversation working on it, with a way straight to it.
                    if let w {
                        HStack(alignment: .center, spacing: 8) {
                            PulseDot(busy: w.busy)
                            Text(L("在做这一项的对话")).font(T.label).foregroundStyle(.secondary)
                            Text(facts?.title ?? w.shownTitle).font(T.small).lineLimit(1).truncationMode(.tail)
                            ShowSessionButton(s: w)
                            Spacer(minLength: 0)
                        }
                    }
                    ItemActions(repo: repo, v: v, it: it)
                    // The commits are one click away: the steps and Pass / Send back come first, so seven items with
                    // one open fit a 1440 × 900 window.
                    if !commits.isEmpty {
                        Button { withAnimation(.smooth) { showCommits.toggle() } } label: {
                            HStack(alignment: .firstTextBaseline, spacing: 6) {
                                Image(systemName: "chevron.right").font(.system(size: 9, weight: .semibold)).rotationEffect(.degrees(showCommits ? 90 : 0)).flipsForRightToLeftLayoutDirection(true)
                                Text(L("对应的提交")).font(T.label)
                                Text("\(commits.count)").font(T.num(11, .medium))
                            }
                            .roomy()
                        }
                        .buttonStyle(.plain).foregroundStyle(.secondary)
                        if showCommits { ForEach(commits.prefix(8)) { CommitLine(c: $0, item: nil) } }
                    }
                }
                .padding(.leading, 48).padding(.bottom, 4)
            }
        }
        .padding(.horizontal, 14).padding(.vertical, 6)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous)
            .fill(Color.accentColor.opacity(w != nil && focus.hover == w?.id ? 0.08 : 0)))
        .opacity(dim ? 0.45 : 1)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.16), value: dim)
        .hovering { v in hover = v; if let w { focus.point(w.id, v) } }
        .onDisappear { if hover, let w { focus.gone(w.id) } }
    }
}

/// The past, drillable: every class and every plan bucket opens into the concrete commits and the parts of the code they touched.
struct WorkLog: View {
    let repo: RepoState
    @Binding var cls: WorkClass?
    @Binding var fit: PlanFit?
    @State private var byArea = true

    var body: some View {
        let all = repo.commits
        let pool = all.filter { fit == nil || repo.fit($0)?.fit == fit }
        let shown = pool.filter { cls == nil || $0.cls == cls }
        var areaCount: [String: Int] = [:]
        let noFile = L("（没读到文件）")
        for c in shown { areaCount[c.areas.first ?? noFile, default: 0] += 1 }
        let areas = areaCount.sorted { $0.value > $1.value || ($0.value == $1.value && $0.key < $1.key) }
        let label = [fit?.title, cls?.title].compactMap { $0 }.joined(separator: " · ")

        return VStack(alignment: .leading, spacing: 18) {
            SectionHead(title: L("做了什么"), sub: repo.commitsUnread ? nil : L("近 8 周 \(all.count) 次提交（不算合并提交；同一个改动摘取到这条分支上的，按两次算）。点一个类别，看具体是哪几次、改在哪里"))
            if !repo.loaded { ProgressView().controlSize(.small) }
            else if all.isEmpty, let error = repo.error {
                Label(error, systemImage: "exclamationmark.triangle.fill").font(T.body).foregroundStyle(Color.wait)
            } else if all.isEmpty { Text(L("近 8 周没有提交")).font(T.body).foregroundStyle(Color.faint) }
            else {
                WeekChartNow(repo: repo, highlight: cls).frame(height: 200)
                // Onto a second line when they do not fit in one, so long names stay whole.
                FlowRow(spacing: 8) {
                    FilterChip(title: L("全部"), count: pool.count, on: cls == nil) { withAnimation(.smooth) { cls = nil } }
                    ForEach(WorkClass.allCases) { c in
                        let k = pool.filter { $0.cls == c }.count
                        if k > 0 {
                            FilterChip(title: c.title, count: k, dot: c.color, on: cls == c, term: c.rawValue) { withAnimation(.smooth) { cls = cls == c ? nil : c } }
                        }
                    }
                }
                if let f = fit {
                    HStack(spacing: 6) {
                        Text(L("只看「\(f.title)」的提交")).font(T.small).foregroundStyle(.secondary)
                        Button { withAnimation(.smooth) { fit = nil } } label: { Text(L("清除")).roomy() }.buttonStyle(.link).font(T.small)
                    }
                }
                VStack(alignment: .leading, spacing: 8) {
                    HStack(alignment: .firstTextBaseline) {
                        numbered(label.isEmpty ? L("全部 \(shown.count) 次，改在：") : L("\(label) \(shown.count) 次，改在："), "\(shown.count)", T.num(14))
                            .font(.system(size: 14, weight: .medium))
                        Spacer()
                        Picker(L("提交怎么排"), selection: $byArea) { Text(L("按改动位置")).tag(true); Text(L("按时间")).tag(false) }
                            .pickerStyle(.segmented).labelsHidden().fixedSize()
                    }
                    FlowRow(spacing: 6) {
                        ForEach(areas.prefix(10), id: \.key) { a in
                            HStack(spacing: 4) { Text(areaTitle(a.key)).font(.system(size: 11, design: .monospaced)); Text("\(a.value)").font(T.num(11, .medium)).foregroundStyle(.secondary) }
                                .padding(.horizontal, 8).padding(.vertical, 3)
                                .background(Capsule().fill(Color.tile))
                        }
                    }
                }
                VStack(alignment: .leading, spacing: 0) {
                    if byArea {
                        ForEach(areas.prefix(12), id: \.key) { a in
                            VStack(alignment: .leading, spacing: 2) {
                                HStack(spacing: 6) {
                                    Text(areaTitle(a.key)).font(.system(size: 12, weight: .semibold, design: .monospaced))
                                    Text(L("\(a.value) 次")).font(T.num(11, .medium)).foregroundStyle(.secondary)
                                }
                                .padding(.top, 12).padding(.bottom, 4)
                                ForEach(shown.filter { ($0.areas.first ?? noFile) == a.key }.prefix(8)) { c in
                                    CommitLine(c: c, item: repo.fit(c)?.item, flashUntil: repo.flashIDs.contains(c.id) ? repo.flashUntil : nil)
                                }
                                if a.value > 8 { Text(L("还有 \(a.value - 8) 次")).font(T.meta).foregroundStyle(Color.faint).padding(.leading, 18) }
                            }
                        }
                    } else {
                        ForEach(shown.prefix(40)) { c in
                            CommitLine(c: c, item: repo.fit(c)?.item, showArea: true, flashUntil: repo.flashIDs.contains(c.id) ? repo.flashUntil : nil)
                        }
                        if shown.count > 40 { Text(L("还有 \(shown.count - 40) 次")).font(T.meta).foregroundStyle(Color.faint).padding(.top, 6) }
                    }
                }
                .animation(.smooth, value: shown.map(\.id))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(20).glassCard()   // on glass, so the window's light lines stay behind the chart and the list
    }
}

/// One commit: class, what it says (type prefix stripped, kept in the tooltip), the plan item it names, where, when.
struct CommitLine: View {
    let c: Commit
    let item: String?
    var showArea = false
    /// Highlighted as new until then. The line reads the clock only while it has a highlight to end.
    var flashUntil: Date? = nil
    @Environment(AppModel.self) private var m
    private var flash: Bool { flashUntil.map { $0 > m.tick } ?? false }

    var body: some View {
        let text = c.subject.replacingOccurrences(of: #"^[A-Za-z]+(\([^)]*\))?!?:\s*"#, with: "", options: .regularExpression)
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            ClassDot(c: c.cls)
            // An English title in Chinese, on a Chinese page with translation on; the original stays in this line's tooltip.
            Text(CommitZh.shared.text(text)).font(T.small).lineLimit(1)
            if let item { Text(item).font(T.num(10, .semibold)).padding(.horizontal, 5).padding(.vertical, 1).background(Capsule().fill(Color.tileHover)) }
            Spacer(minLength: 8)
            if showArea, let a = c.areas.first { Text(areaTitle(a)).font(.system(size: 10, design: .monospaced)).foregroundStyle(.secondary).lineLimit(1) }
            ClockText { now in ago(c.time, now) }.font(T.meta).foregroundStyle(.secondary).frame(minWidth: 58, alignment: .trailing)
        }
        .padding(.vertical, 4).padding(.horizontal, 6)
        .background(RoundedRectangle(cornerRadius: 6).fill(flash ? Color.accentColor.opacity(0.12) : .clear))
        .help(L("\(c.cls.title) · \(c.files) 个文件 · \(c.areas.map(areaTitle).joined(separator: L("、")))\n\(c.subject)\n\(c.id)"))
    }
}

struct FilterChip: View {
    let title: String
    let count: Int
    var dot: Color? = nil
    let on: Bool
    var warn = false
    /// The key of the explanation when `title` is a translated name (the keys stay Chinese).
    var term: String? = nil
    let action: () -> Void
    @State private var hover = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                if let dot { RoundedRectangle(cornerRadius: 2).fill(dot).frame(width: 8, height: 8) }
                if warn { Image(systemName: "exclamationmark.triangle.fill").font(.system(size: 9)).foregroundStyle(Color.wait) }
                Text(title)
                Text("\(count)").font(T.num(12, .medium)).foregroundStyle(.secondary)
            }
            .font(.system(size: 12, weight: .medium))
            .padding(.horizontal, 10).padding(.vertical, 5)
            .background(Capsule().fill(on ? Color.accentColor.opacity(0.16) : hover ? Color.tileHover : Color.tile))
            .overlay(Capsule().strokeBorder(on ? Color.accentColor.opacity(0.7) : .clear, lineWidth: 1))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .hovering { hover = $0 }
        .explain(term ?? title, fact: L("\(count) 次提交"))
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

/// Wraps chips onto as many lines as they need.
struct FlowRow: Layout {
    let spacing: CGFloat
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let w = proposal.width ?? .infinity
        var x: CGFloat = 0, y: CGFloat = 0, line: CGFloat = 0, maxX: CGFloat = 0
        for v in subviews {
            let s = v.sizeThatFits(.unspecified)
            if x > 0 && x + s.width > w { y += line + spacing; x = 0; line = 0 }
            x += s.width + spacing; line = max(line, s.height); maxX = max(maxX, x - spacing)
        }
        return CGSize(width: min(maxX, w), height: y + line)
    }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX, y = bounds.minY, line: CGFloat = 0
        for v in subviews {
            let s = v.sizeThatFits(.unspecified)
            if x > bounds.minX && x + s.width > bounds.maxX { y += line + spacing; x = bounds.minX; line = 0 }
            v.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(s))
            x += s.width + spacing; line = max(line, s.height)
        }
    }
}

/// Two views: the first in a column `side` wide beside the second while the second keeps at least `minMain`;
/// otherwise the first above the second, both the full width.
struct SideOrTop: Layout {
    var side: CGFloat
    var minMain: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        arrange(proposal.width, subviews).size
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (v, f) in zip(subviews, arrange(bounds.width, subviews).frames) {
            v.place(at: CGPoint(x: bounds.minX + f.minX, y: bounds.minY + f.minY), proposal: ProposedViewSize(f.size))
        }
    }

    private func arrange(_ width: CGFloat?, _ subviews: Subviews) -> (frames: [CGRect], size: CGSize) {
        guard subviews.count == 2 else { return (subviews.map { _ in .zero }, .zero) }
        let w = width ?? side + minMain
        if w - side >= minMain {
            let a = subviews[0].sizeThatFits(ProposedViewSize(width: side, height: nil))
            let b = subviews[1].sizeThatFits(ProposedViewSize(width: w - side, height: nil))
            return ([CGRect(x: 0, y: 0, width: side, height: a.height), CGRect(x: side, y: 0, width: w - side, height: b.height)],
                    CGSize(width: w, height: max(a.height, b.height)))
        }
        let a = subviews[0].sizeThatFits(ProposedViewSize(width: w, height: nil))
        let b = subviews[1].sizeThatFits(ProposedViewSize(width: w, height: nil))
        return ([CGRect(x: 0, y: 0, width: w, height: a.height), CGRect(x: 0, y: a.height, width: w, height: b.height)],
                CGSize(width: w, height: a.height + b.height))
    }
}

/// Its views side by side while their ideal widths fit, what the line has left going to them in order, each up to the
/// width it would take: text left out of its view's ideal width (a plan item, a step's name) is cut rather than
/// counted. Otherwise one view a line, each offered the container's width. One pass over the views; a ViewThatFits
/// holding a line and a stack builds them twice. (FlowRow places every view at its ideal width, which never shows
/// such text at all.)
struct LineOrStack: Layout {
    var spacing: CGFloat
    var lineSpacing: CGFloat
    /// On one line, the last view at the line's far end, what is left over going before it.
    var lastAtEnd = false
    /// On one line, the views on their last text baseline rather than centred.
    var onBaseline = false

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        arrange(proposal.width, subviews).size
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (v, f) in zip(subviews, arrange(bounds.width, subviews).frames) {
            v.place(at: CGPoint(x: bounds.minX + f.minX, y: bounds.minY + f.minY), proposal: ProposedViewSize(f.size))
        }
    }

    private func arrange(_ width: CGFloat?, _ subviews: Subviews) -> (frames: [CGRect], size: CGSize) {
        let ideal = subviews.map { $0.sizeThatFits(.unspecified) }
        let line = ideal.reduce(0) { $0 + $1.width } + spacing * CGFloat(max(0, subviews.count - 1))
        guard let width, line > width else {
            var left = (width ?? line) - line
            let sizes = zip(subviews, ideal).map { v, s -> CGSize in
                guard left > 0 else { return s }
                let grown = v.sizeThatFits(ProposedViewSize(width: s.width + left, height: nil))
                let w = max(s.width, min(grown.width, s.width + left))
                left -= w - s.width
                return CGSize(width: w, height: grown.height)
            }
            let tallest = sizes.map(\.height).max() ?? 0
            let base = onBaseline ? zip(subviews, sizes).map { v, s in v.dimensions(in: ProposedViewSize(s))[.lastTextBaseline] } : []
            let top = base.max() ?? 0
            var x: CGFloat = 0
            var frames = sizes.indices.map { i -> CGRect in
                let s = sizes[i]
                defer { x += s.width + spacing }
                return CGRect(x: x, y: onBaseline ? top - base[i] : (tallest - s.height) / 2, width: s.width, height: s.height)
            }
            var w = max(0, x - spacing)
            if lastAtEnd, let width, frames.count > 1 {
                frames[frames.count - 1].origin.x = width - frames[frames.count - 1].width
                w = width
            }
            return (frames, CGSize(width: w, height: frames.map(\.maxY).max() ?? 0))
        }
        var y: CGFloat = 0, w: CGFloat = 0
        let frames = subviews.map { v -> CGRect in
            let s = v.sizeThatFits(ProposedViewSize(width: width, height: nil))
            defer { y += s.height + lineSpacing }
            w = max(w, s.width)
            return CGRect(x: 0, y: y, width: s.width, height: s.height)
        }
        return (frames, CGSize(width: w, height: max(0, y - lineSpacing)))
    }
}

/// The weekly chart worked out against the clock here, so the work log around it is not worked out again at every move.
/// The chart is handed the weeks it already has until a week's date or counts change: weeks worked out anew at a
/// clock move differ in their start time even when they show the same, so otherwise the first move after the page
/// comes up would draw the chart (and the page around it) again although it is Equatable.
struct WeekChartNow: View {
    let repo: RepoState
    let highlight: WorkClass?
    @Environment(AppModel.self) private var m
    @State private var kept: [WeekBucket] = []

    var body: some View {
        let weeks = Array(repo.weeks(at: m.tick).reversed())
        let face = WeekChart.face(weeks)
        WeekChart(weeks: WeekChart.face(kept) == face ? kept : weeks, highlight: highlight).equatable()
            .onChange(of: face, initial: true) { kept = weeks }
    }
}

/// Equal when it would draw the same: each week's label and counts. A week's start moves with the clock; its label
/// (the date) does not, and redrawing a chart redraws the page around it.
struct WeekChart: View, Equatable {
    let weeks: [WeekBucket]   // oldest first
    let highlight: WorkClass?

    /// What the chart shows of the weeks, in the order given: each week's date label and its count for every class.
    static func face(_ weeks: [WeekBucket]) -> [String] {
        weeks.map { w in w.label + "|" + WorkClass.allCases.map { String(w.counts[$0] ?? 0) }.joined(separator: ",") }
    }

    static func == (a: Self, b: Self) -> Bool {
        a.highlight == b.highlight && a.weeks.map(\.counts) == b.weeks.map(\.counts) && a.weeks.map(a.axisLabel) == b.weeks.map(b.axisLabel)
    }

    var body: some View {
        Chart {
            ForEach(weeks) { w in
                ForEach(WorkClass.allCases) { c in
                    if let k = w.counts[c], k > 0 {
                        BarMark(x: .value(L("周"), axisLabel(w)), y: .value(L("次数"), k), width: .ratio(0.5))
                            .foregroundStyle(by: .value(L("类别"), c.title))
                            .opacity(highlight == nil || highlight == c ? 1 : 0.15)
                    }
                }
            }
        }
        .chartForegroundStyleScale(domain: WorkClass.allCases.map(\.title), range: WorkClass.allCases.map(\.color))
        .chartXScale(domain: weeks.map(axisLabel))   // keep empty weeks on the axis
        .chartLegend(.hidden)
        .chartXAxis {
            AxisMarks { v in
                AxisValueLabel(centered: true) {
                    if let s = v.as(String.self) { Text(s).multilineTextAlignment(.center).font(.system(size: 10)).foregroundStyle(Color.faint) }
                }
            }
        }
        .chartYAxis {
            AxisMarks(position: .leading) { _ in
                AxisGridLine().foregroundStyle(.quaternary)
                AxisValueLabel().font(.system(size: 10)).foregroundStyle(Color.faint)
            }
        }
        .animation(.smooth, value: weeks.map(\.total))
    }

    private func axisLabel(_ w: WeekBucket) -> String {
        L("\(w.label)\n\(w.total) 次") + (w.processPct.map { " · \($0)%" } ?? "")
    }
}

/// Every judgement the board makes, with the rule and the industry practice it follows, one click away.
struct MethodButton: View {
    @State private var show = false
    var body: some View {
        Button { show.toggle() } label: { Label(L("判断依据"), systemImage: "info.circle") }
            .help(L("看板的每个判断按什么规则、参照哪种行业做法"))
            .popover(isPresented: $show, arrowEdge: .bottom) { MethodNote() }
    }
}

struct MethodNote: View {
    struct Rule: Identifiable { let id: String; let rule: String; let basis: String }
    /// Built on each read, so a language switch shows at the next opening.
    static var rules: [Rule] { [
        Rule(id: L("类型"), rule: L("提交分成特性、缺陷、风险、债务四类交付，另记过程与记录。读的是提交说明和改了哪些文件。"),
             basis: L("Flow Framework（Mik Kersten）：特性、缺陷、风险、债务四类互斥且穷尽。")),
        Rule(id: L("计划内外"), rule: L("提交说明里写了任何一个进行中版本的条目编号，如 (A2)，算计划内，条目后来砍掉了也算；写文档、记录算记录类；救火算事故处理；其余算计划外。只算最早开始的那个进行中版本开始之后的提交。"),
             basis: L("DORA 2016 报告：高绩效团队花在计划外工作和返工上的时间少 22%。")),
        Rule(id: L("提醒线"), rule: L("版本开始后，改了代码文件的提交至少 5 次、其中超过 25% 没有对应条目，就提醒「是计划变了，还是做了计划外的事」。只改文档、计划、证据的提交不算。"),
             basis: L("Jira、Linear：范围线上升、开工后新增的事项，用来发现范围蔓延。")),
        Rule(id: L("不做"), rule: L("每个版本写明「这一版不做」，新想法先进停车场，定版后范围不动。"),
             basis: L("Shape Up：先定时间预算再定做什么，做不完默认砍掉，不延期。")),
        Rule(id: L("验收"), rule: L("「做完」要附证据；「已验收」要有你的验收记录。做完不等于验收。"),
             basis: L("Scrum 指南的完成定义；GitHub：发起任务的人自己批准不算数。")),
        Rule(id: L("跑偏"), rule: L("AI 会话的跑偏信号：任务卡写了计划外；改了任务卡范围以外的文件；你发话之后任务卡超过 10 分钟没更新。"),
             basis: L("看板自己定的规则。")),
        Rule(id: L("进度"), rule: L("进度按条目数和步骤数算；做完的比例只和时间过了多少放在一起看，不单独当进度。"),
             basis: L("Shape Up：清单会边做边变长，完成百分比会误导。")),
    ] }
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Text(L("看板怎么判断")).font(T.section)
                ForEach(Self.rules) { r in
                    VStack(alignment: .leading, spacing: 4) {
                        Text(r.id).font(T.label).foregroundStyle(.secondary)
                        Text(r.rule).font(T.body).fixedSize(horizontal: false, vertical: true)
                        Text(L("参照：") + r.basis).font(T.small).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            .padding(18)
        }
        .frame(width: 440, height: 520)
    }
}

// MARK: - Small parts

/// Status mark: filled dot = working, ring = waiting for you. Static on purpose: the only thing that moves on a card
/// is the spinner next to the current action, so movement always means "this is happening now".
struct PulseDot: View {
    let busy: Bool
    var size: CGFloat = 8

    var body: some View {
        Group {
            if busy { Circle().fill(AP.live).shadow(color: AP.live.opacity(0.8), radius: 3) } else { Circle().strokeBorder(Color.wait, lineWidth: 1.6) }
        }
        .frame(width: size, height: size)
        .frame(width: size * 1.6, height: size * 1.6)
        .accessibilityLabel(busy ? L("在干活") : L("等你"))
    }
}

/// The working spinner. A Core Animation layer turns the arc, so SwiftUI never re-evaluates or lays out anything
/// while it spins.
struct Spinner: View {
    @Environment(\.accessibilityReduceMotion) private var reduce
    var body: some View {
        SpinnerLayer(spin: !reduce).frame(width: 12, height: 12).accessibilityHidden(true)
    }
}

/// It turns only while its window can be seen. Its window saying it was covered, minimised or brought back starts or
/// stops it at once; the shared beat (`FlowPulse`) looks again every cycle, for a window that came into view without
/// saying.
struct SpinnerLayer: NSViewRepresentable {
    let spin: Bool
    final class V: FlowHostView {
        let arc = CAShapeLayer()
        var spin = true { didSet { if spin != oldValue { animate() } } }
        private var watching: NSObjectProtocol?
        override init(frame: NSRect) {
            super.init(frame: frame)
            arc.fillColor = nil; arc.lineWidth = 1.8; arc.lineCap = .round
            arc.strokeStart = 0.15; arc.strokeEnd = 0.85
            arc.strokeColor = NSColor(hex: Color.busyHex).cgColor      // the same colour as `Color.busy`
            layer?.addSublayer(arc)
        }
        required init?(coder: NSCoder) { fatalError() }
        override func layout() {
            super.layout()
            CATransaction.begin(); CATransaction.setDisableActions(true)
            arc.frame = bounds
            arc.path = CGPath(ellipseIn: bounds.insetBy(dx: 0.9, dy: 0.9), transform: nil)
            CATransaction.commit()
        }
        override func viewWillMove(toWindow w: NSWindow?) {
            super.viewWillMove(toWindow: w)
            if let o = watching { NotificationCenter.default.removeObserver(o); watching = nil }
        }
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let w = window {
                watching = NotificationCenter.default.addObserver(forName: NSWindow.didChangeOcclusionStateNotification, object: w, queue: .main) { [weak self] _ in
                    MainActor.assumeIsolated { self?.animate() }
                }
            }
            animate()
        }
        override func fire(start: CFTimeInterval) { animate() }
        override func rest() { animate() }
        /// Whether it is turning now; animate() uses it to skip starting the turn twice.
        var turning: Bool { arc.animation(forKey: "turn") != nil }
        func animate() {
            let on = spin && window != nil && FlowPulse.canSee(window)
            if on == turning { return }
            arc.removeAnimation(forKey: "turn")
            guard on else { return }
            let a = CABasicAnimation(keyPath: "transform.rotation.z")
            a.fromValue = 0; a.toValue = -2 * Double.pi; a.duration = 0.9; a.repeatCount = .infinity
            a.isRemovedOnCompletion = false
            // 30 frames a second is smooth for a 12 pt mark; uncapped it is composited at the screen's full refresh rate.
            a.preferredFrameRateRange = CAFrameRateRange(minimum: 15, maximum: 30, preferred: 30)
            arc.add(a, forKey: "turn")
        }
    }
    func makeNSView(context: Context) -> V { V(frame: .zero) }
    func updateNSView(_ v: V, context: Context) { v.spin = spin }
}

/// Sidebar marks: ring = waiting for you, filled dot = working. A number only when more than one.
struct StatusMarks: View {
    let busy: Int
    let wait: Int
    var body: some View {
        HStack(spacing: 8) {
            if wait > 0 {
                HStack(spacing: 3) {
                    Circle().strokeBorder(Color.wait, lineWidth: 1.5).frame(width: 7, height: 7)
                    if wait > 1 { Text("\(wait)") }
                }
            }
            if busy > 0 {
                HStack(spacing: 3) {
                    Circle().fill(AP.live).frame(width: 7, height: 7).shadow(color: AP.live.opacity(0.8), radius: 2.5)
                    if busy > 1 { Text("\(busy)") }
                }
            }
        }
        .font(T.num(11)).foregroundStyle(.secondary)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(L("\(busy) 个在干活，\(wait) 个等你"))
        .accessibilityHidden(busy + wait == 0)
    }
}

/// The commits split by kind, drawn as the Allowance page's split bar: each kind its own capsule with a soft glow, a
/// kind too small to see kept as a short stub.
struct ClassBar: View {
    let counts: [WorkClass: Int]
    let height: CGFloat
    struct Seg: Identifiable { let c: WorkClass; let k: Int; var id: String { c.rawValue } }

    var body: some View {
        let segs = WorkClass.allCases.compactMap { c -> Seg? in let k = counts[c] ?? 0; return k > 0 ? Seg(c: c, k: k) : nil }
        let total = max(1, segs.reduce(0) { $0 + $1.k })
        GeometryReader { g in
            let ws = SplitBar.widths(segs.enumerated().map { SplitPart(id: $0.offset, value: Double($0.element.k), tint: 0) }, in: g.size.width)
            HStack(spacing: SplitBar.gap) {
                ForEach(Array(segs.enumerated()), id: \.element.id) { i, s in
                    let pct = Double(s.k) / Double(total)
                    Capsule().fill(s.c.color)
                        .frame(width: ws[i])
                        .shadow(color: s.c.color.opacity(0.55), radius: 4)
                        .explain(s.c.rawValue, fact: L("\(s.k) 次，占 \(Int((pct * 100).rounded()))%"))
                }
            }
        }
        .frame(height: height)
        .animation(.smooth, value: counts)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(segs.map { L("\($0.c.title) \($0.k) 次") }.joined(separator: L("，")))
    }
}

/// Process share over the last 4 weeks, oldest first; the number is this week.
struct ProcessSpark: View {
    let weeks: [WeekBucket]   // index 0 = this week
    var body: some View {
        HStack(alignment: .center, spacing: 10) {
            HStack(alignment: .bottom, spacing: 3) {
                ForEach([3, 2, 1, 0], id: \.self) { i in
                    let p = weeks[i].processPct
                    RoundedRectangle(cornerRadius: 1.5)
                        .fill(p == nil ? AnyShapeStyle(Color.primary.opacity(0.08)) : i == 0 ? AnyShapeStyle(Color.primary.opacity(0.55)) : AnyShapeStyle(WorkClass.process.color))
                        .frame(width: 6, height: p.map { max(2, 20 * CGFloat($0) / 100) } ?? 2)
                        .help(p.map { L("\(weeks[i].label) 起的一周：\(weeks[i].total) 次提交里过程与记录占 \($0)%") } ?? L("\(weeks[i].label) 起的一周：\(weeks[i].total) 次提交，太少不算比例"))
                }
            }
            .frame(height: 20, alignment: .bottom)
            if let p = weeks[0].processPct { Text("\(p)%").font(T.num(13)) }
            else { Text(L("提交太少")).font(T.meta).foregroundStyle(Color.faint) }
        }
    }
}

struct ClassDot: View {
    let c: WorkClass
    var body: some View {
        RoundedRectangle(cornerRadius: 2).fill(c.color).frame(width: 8, height: 8)
            .explain(c.rawValue)
            .accessibilityLabel(c.title)
    }
}

struct Legend: View {
    var body: some View {
        HStack(spacing: 14) {
            Text(L("彩色是交付，灰色是过程与记录：")).foregroundStyle(Color.faint)
            ForEach(WorkClass.allCases) { c in
                HStack(spacing: 5) {
                    RoundedRectangle(cornerRadius: 2).fill(c.color).frame(width: 8, height: 8)
                    Text(c.title).foregroundStyle(.secondary)
                }
                .padding(.vertical, 3)
                .explain(c.rawValue)
                .accessibilityElement(children: .combine)
            }
        }
        .font(T.meta)
    }
}

struct LastEvent: View {
    @Environment(AppModel.self) private var m
    var body: some View {
        HStack(spacing: 6) {
            Circle().fill(Color.busy).frame(width: 6, height: 6)
            Text(m.lastEventAt.map { L("最近一次变化 ") + ago($0, m.tick) } ?? L("实时监听中"))
        }
        .font(T.meta).foregroundStyle(.primary)   // top-right row sits under the key light: primary ink keeps it ≥ 4.5 : 1
    }
}
