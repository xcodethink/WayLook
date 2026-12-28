import SwiftUI
import AppKit

// MARK: - Menu bar panel
//
// The panel answers on its own, without the main window:
//   who is waiting for you and what they ask · how far each working AI is and what its hands are on ·
//   what only you can decide · how far each approved version is · what today cost.
// Each row goes to one place: waiting → straight to the conversation; working → its task card, with a small button
// to the conversation; decisions → the project's plan page.
//
// Two traps:
//   1. A ScrollView accepts any height it is offered, and the panel keeps the height it opened with, so rows that
//      arrive later would be squeezed into nothing (a 「Working 3」 with no rows under it). CappedHeight asks for the
//      rows' own height and cannot be squeezed.
//   2. A preferred colour scheme does not reach the window macOS makes for a menu bar item, so the panel would be
//      light while the rest of the app is dark. PanelWindowLook sets that window's appearance itself.

/// Text and data colours on the panel, which is always dark (PanelWindowLook). Each is ≥ 4.5 : 1 on the panel's ground.
enum BP {
    static let ink2 = Color.hex(0xc2c0bc)
    static let ink3 = Color.hex(0xa3a19d)
    static let live = Color.hex(0x3ee0a8)
    static let ground = Color.hex(0x0e1117)
    static let width: CGFloat = 432
}

struct BarPanel: View {
    @Environment(AppModel.self) private var m

    var body: some View {
        let waiting = m.waitingSessions, busy = m.busySessions
        let asks = BarAsk.list(m), running = BarVersion.list(m, besides: asks)
        VStack(alignment: .leading, spacing: 0) {
            BarHeadline(waiting: waiting, busy: busy.count)
                .padding(.horizontal, 18).padding(.top, 16).padding(.bottom, 12)
            CappedHeight(cap: Self.listCap) {
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        if !waiting.isEmpty {
                            VStack(spacing: 8) { ForEach(waiting) { BarWaitingCard(s: $0) } }
                        }
                        if !busy.isEmpty {
                            BarGroup(title: L("在干活"), count: waiting.isEmpty ? nil : busy.count) {
                                ForEach(busy) { BarWorkingRow(s: $0, tight: busy.count + waiting.count > 4) }
                            }
                        }
                        if !asks.isEmpty {
                            BarGroup(title: L("要你拍板"), count: asks.reduce(0) { $0 + $1.count }) { ForEach(asks) { BarAskRow(a: $0) } }
                        }
                        if !running.isEmpty {
                            BarGroup(title: L("进度"), count: nil) { ForEach(running) { BarVersionRow(v: $0) } }
                        }
                    }
                    .padding(.horizontal, 12).padding(.bottom, 14)
                }
                .scrollBounceBehavior(.basedOnSize)
            }
            Divider().opacity(0.6)
            BarToday().padding(.horizontal, 12).padding(.top, 12)
            UpdateLine()
            BarFooter().padding(.horizontal, 12).padding(.vertical, 10)
        }
        .frame(width: BP.width)
        .fixedSize(horizontal: false, vertical: true)
        .background(BP.ground.opacity(0.80).ignoresSafeArea())
        .background(PanelWindowLook())
    }

    /// The rows scroll once the panel would run off the screen, or grow past what one look takes in.
    static var listCap: CGFloat { min(700, max(320, (NSScreen.main?.visibleFrame.height ?? 900) - 240)) }
}

/// Its child at the child's own height, up to `cap`, whatever height is offered.
struct CappedHeight: Layout {
    let cap: CGFloat
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard let v = subviews.first else { return .zero }
        let want = v.sizeThatFits(ProposedViewSize(width: proposal.width, height: nil))
        return CGSize(width: proposal.width ?? want.width, height: min(want.height, cap))
    }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews.first?.place(at: bounds.origin, proposal: ProposedViewSize(bounds.size))
    }
}

/// Gives the panel's window the app's dark look.
struct PanelWindowLook: NSViewRepresentable {
    func makeNSView(context: Context) -> V { V() }
    func updateNSView(_ v: V, context: Context) { v.apply() }
    final class V: NSView {
        func apply() {
            guard let w = window, w.appearance?.name != .darkAqua else { return }
            w.appearance = NSAppearance(named: .darkAqua)
        }
        override func viewDidMoveToWindow() { super.viewDidMoveToWindow(); apply() }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }
}

// MARK: - Headline: the answer in one sentence

struct BarHeadline: View {
    let waiting: [LiveSession]
    let busy: Int
    @Environment(AppModel.self) private var m

    var body: some View {
        let idle = m.staleSessions.count
        VStack(alignment: .leading, spacing: 3) {
            sentence.font(.system(size: 18, weight: .semibold)).lineLimit(1)
            // One line when it fits. Otherwise the sentence wraps and the idle link takes a line of its own (without the
            // leading comma), so neither is cut short.
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 0) {
                    Text(detail)
                    if idle > 0 { staleLink(L("，另有 \(idle) 个闲置超过 2 小时")) }
                }
                .lineLimit(1)
                VStack(alignment: .leading, spacing: 2) {
                    Text(detail).fixedSize(horizontal: false, vertical: true)
                    if idle > 0 { staleLink(L("另有 \(idle) 个闲置超过 2 小时")).lineLimit(1) }
                }
            }
            .font(.system(size: 12)).foregroundStyle(BP.ink2)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func staleLink(_ label: String) -> some View {
        Button(label) { m.show(only: .stale) }.buttonStyle(.plain).help(L("在 WayLook 里打开"))
    }

    private var sentence: Text {
        let b = Text("\(busy)").foregroundStyle(BP.live) + Text(L(" 个在干活"))
        if !waiting.isEmpty {
            let w = Text("\(waiting.count)").foregroundStyle(Color.wait) + Text(L(" 个在等你"))
            return busy > 0 ? w + Text(L("，")) + b : w
        }
        return busy > 0 ? b + Text(L("，没人等你")) : Text(L("现在没有 AI 在干活"))
    }

    private var detail: String {
        if let longest = waiting.map({ Int($0.waitingMinutes(at: m.tick)) }).max() {
            return longest < 1 ? L("刚停下") : waiting.count > 1 ? L("最久的停了 \(longest) 分钟") : L("停了 \(longest) 分钟")
        }
        if busy > 0 { return L("你可以先忙别的，有人停下来图标会变橙") }
        if let r = m.repos.filter({ !$0.commits.isEmpty }).max(by: { $0.commits[0].time < $1.commits[0].time }) {
            return L("最近一次提交：\(r.name)，\(ago(r.commits[0].time, m.tick))")
        }
        return L("也没有人等你")
    }
}

struct BarGroup<Content: View>: View {
    let title: String
    let count: Int?
    @ViewBuilder let content: Content
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 5) {
                Text(title)
                if let count { Text("\(count)").monospacedDigit() }
            }
            .font(.system(size: 12, weight: .semibold)).foregroundStyle(BP.ink3)
            .padding(.leading, 6)
            content
        }
    }
}

// MARK: - Rows

/// The ground of one row; lighter under the pointer.
private struct BarCell: ViewModifier {
    var tint: Color? = nil
    let hover: Bool
    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
        content
            .background(shape.fill(tint.map { $0.opacity(hover ? 0.20 : 0.14) } ?? Color.primary.opacity(hover ? 0.11 : 0.06)))
            .overlay(shape.strokeBorder(tint.map { $0.opacity(0.45) } ?? Color.primary.opacity(0.07), lineWidth: 1).allowsHitTesting(false))
            .contentShape(shape)
    }
}

/// What one row says about a session, read once from the model.
struct BarSession {
    let project: String
    let place: String?
    let title: String
    let steps: [TaskCard.Step]
    let current: (index: Int, name: String)?
    /// The plan item it works on; `offPlan` when its card says the work is outside the plan.
    let plan: String?
    let offPlan: Bool
    var done: Int { steps.filter { $0.status == "done" }.count }

    init(_ s: LiveSession, _ m: AppModel) {
        let c = m.card(for: s)
        let p = c?.project ?? s.repo
        project = p
        let raw = m.block(for: s) ?? c?.channel
        place = raw.map { $0.hasPrefix(p + " · ") ? String($0.dropFirst(p.count + 3)) : $0 }.flatMap { $0.isEmpty ? nil : $0 }
        title = c?.title ?? (s.title.isEmpty ? (s.isCodex ? L("Codex 会话") : L("没有登记任务卡")) : s.shownTitle)
        steps = c?.steps ?? []
        current = c?.currentStep.map { ($0.index, $0.name) }
        plan = c?.plan.flatMap { p in p.inPlan == true ? p.item : nil }
        offPlan = c?.plan?.inPlan == false
    }
}

private struct BarWhere: View {
    let d: BarSession
    let tint: Color
    let s: LiveSession
    var late = false
    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 5) {
            Text(SessionUse.shown(d.project)).font(.system(size: 12, weight: .semibold)).foregroundStyle(tint).lineLimit(1).layoutPriority(1)
            if let p = d.place { Text("›  " + p).font(.system(size: 12)).foregroundStyle(BP.ink3).lineLimit(1) }
            Spacer(minLength: 8)
            ElapsedText(since: s.statusSince).font(.system(size: 12, weight: .medium)).monospacedDigit()
                .foregroundStyle(late ? Color.wait : BP.ink2)
                .help(s.busy ? L("这一轮已经干了多久") : L("停下来多久了"))
        }
    }
}

/// Someone stopped and needs the user: the question itself, and one button that goes to it.
struct BarWaitingCard: View {
    let s: LiveSession
    @Environment(AppModel.self) private var m
    @State private var hover = false

    var body: some View {
        let d = BarSession(s, m)
        let asked = s.question != nil
        VStack(alignment: .leading, spacing: 8) {
            BarWhere(d: d, tint: Color.wait, s: s, late: s.waitingMinutes(at: m.tick) > 15)
            VStack(alignment: .leading, spacing: 5) {
                Text(s.lastSaid ?? L("没读到它停下前说的话，打开对话看看")).font(.system(size: 14, weight: .medium)).lineLimit(3)
                    .lineSpacing(2).fixedSize(horizontal: false, vertical: true)
                Text((asked ? L("在问你 · ") : L("停下前说的 · ")) + d.title).font(.system(size: 12)).foregroundStyle(BP.ink2).lineLimit(1)
            }
            HStack(spacing: 8) {
                BarJump(s: s, title: asked ? L("去回答") : L("打开对话"))
                Button(L("看任务卡")) { m.show(session: s.id) }.modifier(BarButton(prominent: false))
            }
        }
        .padding(.horizontal, 12).padding(.vertical, 11)
        .frame(maxWidth: .infinity, alignment: .leading)
        .modifier(BarCell(tint: Color.wait, hover: hover))
        .hovering { hover = $0 }
    }
}

struct BarWorkingRow: View {
    let s: LiveSession
    let tight: Bool
    @Environment(AppModel.self) private var m
    @State private var hover = false

    var body: some View {
        let d = BarSession(s, m)
        VStack(alignment: .leading, spacing: 7) {
            BarWhere(d: d, tint: BP.live, s: s)
            Text(d.title).font(.system(size: 14, weight: .semibold)).lineLimit(tight ? 1 : 2).fixedSize(horizontal: false, vertical: true)
            if !d.steps.isEmpty {
                StepTrack(total: d.steps.count, done: d.done, current: d.current.map { $0.index - 1 }, tint: BP.live)
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(L("第 \(d.current?.index ?? d.steps.count)/\(d.steps.count) 步")).monospacedDigit().foregroundStyle(.primary)
                    Text(d.current?.name ?? L("步骤都做完了，在收尾")).foregroundStyle(BP.ink2).lineLimit(1)
                    Spacer(minLength: 4)
                    if d.offPlan { Text(L("计划外")).foregroundStyle(BP.ink3).lineLimit(1).layoutPriority(1) }
                    else if let p = d.plan { Text(L("计划 ") + p).foregroundStyle(BP.ink3).lineLimit(1).layoutPriority(1) }
                }
                .font(.system(size: 12))
            } else if let ask = s.lastAsk {
                Text(L("你让它：") + ask).font(.system(size: 12)).foregroundStyle(BP.ink2).lineLimit(1)
            } else {
                Text(s.isCodex ? L("Codex 不登记步骤") : L("没登记任务卡，看不到做到第几步")).font(.system(size: 12)).foregroundStyle(BP.ink2)
            }
            HStack(spacing: 6) {
                Image(systemName: s.current?.icon ?? "ellipsis").font(.system(size: 11)).frame(width: 14)
                Text(doing).font(.system(size: 12)).lineLimit(1).help(s.current?.text ?? "")
                Spacer(minLength: 4)
                BarJump(s: s, title: nil)
            }
            .foregroundStyle(BP.ink3)
        }
        .padding(.horizontal, 12).padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .modifier(BarCell(hover: hover))
        .hovering { hover = $0 }
        .onTapGesture { m.show(session: s.id) }
        .byKeyboard { m.show(session: s.id) }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(L("在干活，") + SessionUse.shown(m.card(for: s)?.project ?? s.repo) + L("，") + (m.card(for: s)?.title ?? s.shownTitle))
        .accessibilityAction { m.show(session: s.id) }
        .accessibilityAction(named: L("看任务卡")) { m.show(session: s.id) }
        .help(L("看这个会话的任务卡"))
    }

    /// What its hands are on. AIs describe their commands in English; those are translated on this Mac, like commit titles.
    private var doing: String {
        guard let a = s.current else { return L("在想下一步") }
        return a.path != nil || a.object.isEmpty ? a.text : a.verb + " " + CommitZh.shared.text(a.object)
    }
}

/// To the conversation itself: its VS Code window and tab, or the app it runs in. Says so when it could not.
struct BarJump: View {
    let s: LiveSession
    let title: String?          // nil: the small icon on a working row
    @State private var going = false
    @State private var problem: String?

    var body: some View {
        if Self.reachable(s) {
            if let problem { Text(problem).font(.system(size: 12)).foregroundStyle(Color.wait).lineLimit(2).fixedSize(horizontal: false, vertical: true) }
            if let title {
                Button(going ? L("正在打开…") : title, action: go).modifier(BarButton(prominent: true)).tint(Color.wait).disabled(going)
            } else {
                Button(action: go) {
                    Image(systemName: going ? "ellipsis" : "arrow.up.forward.app").font(.system(size: 13, weight: .medium))
                        .frame(width: 24, height: 20).contentShape(Rectangle())
                }
                .buttonStyle(.plain).foregroundStyle(BP.ink2).disabled(going)
                .help(L("直接到这个对话")).accessibilityLabel(L("到这个对话"))
            }
        }
    }

    private func go() {
        going = true; problem = nil
        Self.open(s) { going = false; problem = $0; if let p = $0 { Speak.say(p) } }
    }

    static func reachable(_ s: LiveSession) -> Bool { s.pid > 0 && !s.isCodex }

    /// Brings the conversation to the front; calls back on the main thread with what went wrong, nil when it worked.
    static func open(_ s: LiveSession, done: @escaping (String?) -> Void) {
        let (id, pid, cwd, code) = (s.sessionId, s.pid, s.cwd, s.entry == "claude-vscode" && SendRoute.hasCode)
        DispatchQueue.global(qos: .userInitiated).async {
            let e = code ? EditorWindow.show(session: id, pid: pid, cwd: cwd) : bringForward(pid)
            DispatchQueue.main.async { done(e) }
        }
    }

    /// The app a session runs in (Claude desktop, a terminal): the first real app above its process.
    static func bringForward(_ pid: Int32) -> String? {
        var p = pid
        for _ in 0..<16 where p > 1 {
            if let a = NSRunningApplication(processIdentifier: p), a.activationPolicy == .regular { a.activate(); return nil }
            guard let up = HostProbe.ppid(p), up != p else { break }
            p = up
        }
        return L("没找到它所在的窗口。")
    }
}

// MARK: - Steps as a track, with light running to the step being done

struct StepTrack: View {
    let total: Int
    let done: Int
    let current: Int?           // index of the step being done
    let tint: Color
    @Environment(\.accessibilityReduceMotion) private var still

    var body: some View {
        let gap: CGFloat = total > 16 ? 1.5 : 3
        HStack(spacing: gap) {
            ForEach(0..<total, id: \.self) { i in
                Capsule().fill(i == current ? tint.opacity(0.42) : i < (current ?? done) ? tint.opacity(0.88) : Color.primary.opacity(0.14))
            }
        }
        .frame(height: 5)
        .overlay { if !still, let current { StepLight(total: total, at: current, gap: gap) } }
        .accessibilityElement().accessibilityLabel(L("一共 \(total) 步，做完 \(done) 步"))
    }
}

/// On the app's shared beat a packet of light runs along the finished steps and lights up the current one, then it
/// is dark until the next beat: the same sign for 「Working」 as on the structure page, at the same small cost.
struct StepLight: NSViewRepresentable {
    let total: Int, at: Int, gap: CGFloat
    func makeNSView(context: Context) -> V { V() }
    func updateNSView(_ v: V, context: Context) {
        if v.total != total || v.at != at { v.total = total; v.at = at; v.gap = gap; v.built = .zero; v.needsLayout = true }
    }

    final class V: FlowHostView {
        var total = 0, at = 0, gap: CGFloat = 3
        var built = CGSize.zero
        private let lane = CALayer(), packet = CAGradientLayer(), glow = CALayer()

        override func layout() {
            super.layout()
            guard built != bounds.size, total > 0, bounds.width > 0 else { return }
            built = bounds.size
            CATransaction.begin(); CATransaction.setDisableActions(true); defer { CATransaction.commit() }
            let green = NSColor(hex: 0x3ee0a8), h = bounds.height
            let w = (bounds.width - gap * CGFloat(total - 1)) / CGFloat(total)
            func cell(_ i: Int) -> CGRect { CGRect(x: CGFloat(i) * (w + gap), y: 0, width: w, height: h) }
            host.sublayers?.forEach { $0.removeFromSuperlayer() }
            let mask = CAShapeLayer(), p = CGMutablePath()
            for i in 0...min(at, total - 1) { p.addRoundedRect(in: cell(i), cornerWidth: min(h, w) / 2, cornerHeight: min(h, w) / 2) }
            mask.path = p
            lane.frame = bounds; lane.mask = mask
            packet.colors = [green.withAlphaComponent(0).cgColor, NSColor.white.withAlphaComponent(0.9).cgColor, NSColor.white.cgColor, green.withAlphaComponent(0).cgColor]
            packet.locations = [0, 0.7, 0.85, 1]
            packet.startPoint = CGPoint(x: 0, y: 0.5); packet.endPoint = CGPoint(x: 1, y: 0.5)
            packet.frame = CGRect(x: -70, y: 0, width: 70, height: h); packet.opacity = 0
            lane.addSublayer(packet)
            glow.frame = cell(min(at, total - 1)); glow.cornerRadius = min(h, w) / 2
            glow.backgroundColor = green.cgColor; glow.opacity = 0
            glow.shadowColor = green.cgColor; glow.shadowOpacity = 0.9; glow.shadowRadius = 5; glow.shadowOffset = .zero
            host.addSublayer(lane); host.addSublayer(glow)
        }

        override func fire(start: CFTimeInterval) {
            let run = FlowClock.period * FlowClock.travel, all = 2.3     // seconds: the run, and until the glow is gone
            let end = glow.frame.midX
            func group(_ a: [CAAnimation]) -> CAAnimationGroup {
                let g = CAAnimationGroup()
                g.animations = a; g.duration = all; g.beginTime = start
                g.preferredFrameRateRange = FlowClock.frameRate
                return g
            }
            let x = CABasicAnimation(keyPath: "position.x")
            x.fromValue = -35; x.toValue = end; x.duration = run; x.timingFunction = FlowClock.ease
            let seen = CAKeyframeAnimation(keyPath: "opacity")
            seen.values = [0, 1, 1, 0]; seen.keyTimes = [0, 0.1, 0.85, 1]; seen.duration = run
            packet.add(group([x, seen]), forKey: "run")
            let flare = CAKeyframeAnimation(keyPath: "opacity")
            flare.values = [0, 0, 1, 0]; flare.keyTimes = [0, NSNumber(value: run * 0.8 / all), NSNumber(value: (run + 0.15) / all), 1]
            flare.duration = all
            glow.add(group([flare]), forKey: "flare")
        }
    }
}

// MARK: - What only the user can decide, one row per project

struct BarAsk: Identifiable {
    let id: String
    let repo: RepoState?
    let name: String
    var lines: [String]
    var count: Int
    var version: BarVersion?

    /// From the same list Overview shows, grouped so a project takes one row however many things it needs.
    static func list(_ m: AppModel) -> [BarAsk] {
        let ds = m.decisions.filter { !$0.id.hasPrefix("wait-") }
        func of(_ kind: String) -> [AppModel.Decision] { ds.filter { $0.id.hasPrefix(kind) } }
        var out: [BarAsk] = []
        for r in m.repos {
            let done = of("accept-\(r.id)-").count, needs = of("need-\(r.id)-")
            var lines: [String] = []
            if done > 0 { lines.append(L("\(done) 项做完了，等你验收")) }
            for n in needs { lines.append(n.text.hasPrefix(r.name + " ") ? String(n.text.dropFirst(r.name.count + 1)) : n.text) }
            let broken = of("planerr-").contains { $0.id == "planerr-" + r.id }
            if broken { lines.append(L("计划文件读不了，看板没法对照")) }
            let draft = !lines.isEmpty && of("draft-").contains { $0.id == "draft-" + r.id }
            if draft { lines.append(L("\(r.planVersion?.id ?? L("计划")) 还是草稿，等你定版")) }
            if !lines.isEmpty { out.append(BarAsk(id: r.id, repo: r, name: r.name, lines: lines, count: done + needs.count + (broken ? 1 : 0) + (draft ? 1 : 0), version: BarVersion(r))) }
        }
        let shown = Set(out.map(\.id))
        let drafts = of("draft-").compactMap(\.repo).filter { !shown.contains($0.id) }
        if drafts.count == 1, let r = drafts.first {
            out.append(BarAsk(id: "draft", repo: r, name: r.name, lines: [L("\(r.planVersion?.id ?? L("计划")) 还是草稿，等你定版")], count: 1))
        } else if drafts.count > 1 {
            out.append(BarAsk(id: "draft", repo: nil, name: L("\(drafts.count) 个项目的计划等你定版"), lines: [drafts.map(\.name).joined(separator: L("、"))], count: drafts.count))
        }
        // The names come with the row: reading them out of its sentence would lose them in English.
        if let d = of("noplan").first, !d.names.isEmpty {
            let names = d.names.prefix(6).joined(separator: L("、")) + (d.names.count > 6 ? L(" 等") : "")
            out.append(BarAsk(id: "noplan", repo: nil, name: L("\(d.names.count) 个项目在动，但没写计划"), lines: [names], count: 1))
        }
        return out
    }
}

struct BarAskRow: View {
    let a: BarAsk
    @Environment(AppModel.self) private var m
    @State private var hover = false
    var body: some View {
        Button { m.show(repo: a.repo) } label: {
            VStack(alignment: .leading, spacing: 6) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Circle().fill(Color.wait).frame(width: 6, height: 6).alignmentGuide(.firstTextBaseline) { $0[.bottom] - 1 }
                    Text(a.name).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                    Spacer(minLength: 6)
                    if let v = a.version { BarVersionText(v: v) }
                    Image(systemName: "chevron.right").font(.system(size: 10, weight: .semibold)).foregroundStyle(BP.ink3).flipsForRightToLeftLayoutDirection(true)
                }
                if let v = a.version { VersionBar(v: v).padding(.leading, 12) }
                ForEach(Array(a.lines.prefix(3).enumerated()), id: \.offset) { _, t in
                    Text(t).font(.system(size: 12)).foregroundStyle(BP.ink2).lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true).padding(.leading, 12)
                }
                if a.lines.count > 3 { Text(L("还有 \(a.lines.count - 3) 件")).font(.system(size: 12)).foregroundStyle(BP.ink3).padding(.leading, 12) }
            }
            .padding(.horizontal, 12).padding(.vertical, 10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .modifier(BarCell(hover: hover))
        }
        .buttonStyle(.plain)
        .hovering { hover = $0 }
        .help(a.repo == nil ? L("在全盘里打开") : L("打开这个项目的计划"))
    }
}

// MARK: - How far an approved version is

struct BarVersion: Identifiable {
    let repo: RepoState
    let id: String
    let name: String
    let count: PlanCount
    let left: Int?

    init?(_ r: RepoState) {
        guard let a = r.contract?.active, let c = r.itemCount else { return nil }
        repo = r; id = r.id; name = a.id; count = c; left = a.daysLeft
    }

    /// Approved versions that are not already shown with something the user must decide.
    static func list(_ m: AppModel, besides asks: [BarAsk]) -> [BarVersion] {
        let shown = Set(asks.map(\.id))
        return m.repos.filter { !shown.contains($0.id) }.compactMap(BarVersion.init)
    }
}

private struct BarVersionText: View {
    let v: BarVersion
    var body: some View {
        let late = (v.left ?? 0) < 0
        let sc = v.repo.planScope
        (Text(L("\(v.name)  做完 \(v.count.text)")).foregroundStyle(BP.ink2)
         + Text(v.left.map { $0 < 0 ? L("  过期 \(-$0) 天") : $0 == 0 ? L("  今天到期") : L("  剩 \($0) 天") } ?? "").foregroundStyle(late ? Color.wait : BP.ink3)
         + Text(sc.map { $0.late.isEmpty ? "" : L("，没做完 \($0.late.map(\.id).joined(separator: L("、")))") } ?? "").foregroundStyle(Color.wait))
            .font(.system(size: 12)).monospacedDigit().lineLimit(1).layoutPriority(1)
            .help([v.count.help, sc?.addedText, sc?.lateText].compactMap { $0 }.joined(separator: "\n"))
    }
}

private struct VersionBar: View {
    let v: BarVersion
    var body: some View {
        HStack(spacing: 3) {
            ForEach(0..<max(1, v.count.total), id: \.self) { i in
                Capsule().fill(i < v.count.done ? Color.primary.opacity(0.72) : Color.primary.opacity(0.14))
            }
        }
        .frame(height: 4).accessibilityHidden(true)
    }
}

struct BarVersionRow: View {
    let v: BarVersion
    @Environment(AppModel.self) private var m
    @State private var hover = false
    var body: some View {
        Button { m.show(repo: v.repo) } label: {
            VStack(alignment: .leading, spacing: 7) {
                HStack(spacing: 6) {
                    Text(v.repo.name).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                    Spacer(minLength: 6)
                    BarVersionText(v: v)
                    Image(systemName: "chevron.right").font(.system(size: 10, weight: .semibold)).foregroundStyle(BP.ink3).flipsForRightToLeftLayoutDirection(true)
                }
                VersionBar(v: v)
            }
            .padding(.horizontal, 12).padding(.vertical, 10)
            .modifier(BarCell(hover: hover))
        }
        .buttonStyle(.plain).hovering { hover = $0 }.help(L("打开这个项目的计划"))
    }
}

// MARK: - Today

/// Today's commits and Claude Code's tokens (the Allowance page adds Codex's), and the Claude account whose week is fullest.
struct BarToday: View {
    @Environment(AppModel.self) private var m

    var body: some View {
        let per = m.repos.map { r in r.commits.prefix { Calendar.current.isDateInToday($0.time) }.count }.filter { $0 > 0 }
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 8) {
                BarFact(value: "\(per.reduce(0, +))", unit: L("次提交"), note: per.isEmpty ? L("今天还没有") : L("今天，\(per.count) 个项目"), help: L("打开全盘")) { m.show(repo: nil) }
                BarUse()
            }
            // Both cells as tall as the taller one: a note runs to as many lines as it needs.
            .fixedSize(horizontal: false, vertical: true)
            BarClaudeQuota()
        }
    }
}

/// The Claude account whose week is fullest: how much is used and when it resets. One line, and only when some
/// account has numbers; the Allowance page has every account. Reads no clock (whether a week has reset is worked out at
/// each look).
private struct BarClaudeQuota: View {
    @Environment(AppModel.self) private var m
    @State private var hover = false
    var body: some View {
        let store = UsageStore.shared
        if let b = ClaudeQuotaText.bar(store.claude, resets: store.claudeResets) {
            Button { m.page = .usage; BoardWindow.open() } label: {
                let head = HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(L("Claude 本周")).font(.system(size: 12)).foregroundStyle(BP.ink2)
                    Text(b.percent).font(.system(size: 13, weight: .medium, design: .rounded)).monospacedDigit()
                    Text(b.account).font(.system(size: 12)).foregroundStyle(BP.ink3)
                }
                let age = b.age.map { Text("· " + $0).font(.system(size: 12)).foregroundStyle(BP.ink3) }
                let reset = Text(b.reset).font(.system(size: 12)).foregroundStyle(BP.ink3)
                // One line when it fits (Chinese does); otherwise when and whose numbers go on a second line, so
                // nothing is cut off (English is longer).
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        head; age; Spacer(minLength: 6); reset
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        head
                        HStack(alignment: .firstTextBaseline, spacing: 6) { reset; age }
                    }
                }
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 8).padding(.vertical, 5)
                .modifier(BarCell(hover: hover))
            }
            .buttonStyle(.plain).hovering { hover = $0 }
            .help(L("用得最多的那个账号。打开额度页看每个账号"))
        }
    }
}

private struct BarUse: View {
    @Environment(AppModel.self) private var m
    var body: some View {
        let s = UsageStore.shared.snap
        let week = s.map { Self.week($0, until: m.tick) } ?? []
        let before = week.dropLast().filter { $0 > 0 }
        BarFact(value: s == nil ? "…" : tokText(week.last ?? 0), unit: "token",
                note: s == nil ? L("正在统计") : (before.isEmpty ? L("Claude Code 今天") : L("Claude Code 今天，平时 ") + tokText(before.reduce(0, +) / before.count))
                    + ((s?.unrecognized ?? 0) > 0 ? L("；有记录没认出来，会偏少") : ""),
                help: L("打开额度页。只算 Claude Code 的用量，平时 = 前 6 天里用过的日子取平均"), bars: week) {
            m.page = .usage; BoardWindow.open()
        }
    }

    /// Tokens per day for the seven days ending today, oldest first.
    static func week(_ s: UsageSnapshot, until now: Date) -> [Int] {
        let noon = Calendar.current.startOfDay(for: now).addingTimeInterval(12 * 3600)
        return (0..<7).reversed().map { back in
            let key = UsageScanner.dayKey((Calendar.current.date(byAdding: .day, value: -back, to: noon) ?? noon).timeIntervalSince1970)
            return s.sessions.reduce(0) { $0 + ($1.days[key]?.total ?? 0) }
        }
    }
}

private struct BarFact: View {
    let value: String, unit: String, note: String, help: String
    var bars: [Int] = []
    let action: () -> Void
    @State private var hover = false
    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(alignment: .bottom, spacing: 8) {
                    HStack(alignment: .firstTextBaseline, spacing: 4) {
                        Text(value).font(.system(size: 19, weight: .medium, design: .rounded)).monospacedDigit()
                        Text(unit).font(.system(size: 12)).foregroundStyle(BP.ink2)
                    }
                    .lineLimit(1).fixedSize()
                    Spacer(minLength: 0)
                    if let top = bars.max(), top > 0 {
                        HStack(alignment: .bottom, spacing: 3) {
                            ForEach(Array(bars.enumerated()), id: \.offset) { i, v in
                                RoundedRectangle(cornerRadius: 1.5).fill(Color.primary.opacity(i == bars.count - 1 ? 0.85 : 0.26))
                                    .frame(width: 4, height: max(2, 24 * CGFloat(v) / CGFloat(top)))
                            }
                        }
                        .frame(height: 24, alignment: .bottom).accessibilityHidden(true)
                    }
                }
                // The cell's whole width, as many lines as it needs: a note longer than the cell wraps instead of
                // pushing the panel's content past its edges.
                Text(note).font(.system(size: 12)).foregroundStyle(BP.ink3).fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, 12).padding(.vertical, 9)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .modifier(BarCell(hover: hover))
        }
        .buttonStyle(.plain).hovering { hover = $0 }.help(help)
    }
}

// MARK: - Footer

struct BarFooter: View {
    @Environment(AppModel.self) private var m
    @Environment(\.openSettings) private var openSettings
    @State private var login = LoginItem.shared

    var body: some View {
        HStack(spacing: 10) {
            Button { BoardWindow.open() } label: {
                Label(L("打开 WayLook"), systemImage: "macwindow").frame(maxWidth: .infinity)
            }
            .keyboardShortcut(.defaultAction).modifier(BarButton(prominent: true)).controlSize(.large)
            Menu {
                Toggle(L("等你超过 15 分钟时发通知"), isOn: Binding(get: { m.notifyOn }, set: { m.setNotify($0) }))
                if m.notifyOn && m.notifyDenied { Button(L("系统没有允许看板发通知，现在发不出来。去系统设置里打开…")) { Notify.openSystemSettings() } }
                Toggle(L("一个对话一直在开进程时发通知"), isOn: Binding(get: { ProcWatch.shared.notifyOn }, set: { ProcWatch.shared.setNotify($0) }))
                Toggle(L("开机自动启动"), isOn: Binding(get: { login.isOn || login.needsApproval }, set: { login.set($0) }))
                if login.needsApproval { Button(L("还要在系统设置的「登录项」里允许一下…")) { login.openSystemSettings() } }
                if let e = login.lastError { Text(L("没设成：\(e)")) }
                Divider()
                Button(L("设置…")) { NSApp.activate(ignoringOtherApps: true); openSettings() }
                Button(L("退出 WayLook")) { NSApp.terminate(nil) }
            } label: {
                Image(systemName: "gearshape").accessibilityLabel(L("通知、开机启动、退出"))
            }
            .menuIndicator(.hidden).modifier(BarButton(prominent: false)).controlSize(.large).fixedSize()
            .help(L("通知、开机启动、设置、退出"))
        }
        .onAppear { login.refresh() }
    }
}

/// System button styles: Liquid Glass on macOS 26+.
struct BarButton: ViewModifier {
    let prominent: Bool
    func body(content: Content) -> some View {
        if #available(macOS 26.0, *) {
            if prominent { content.buttonStyle(.glassProminent) } else { content.buttonStyle(.glass) }
        } else {
            if prominent { content.buttonStyle(.borderedProminent) } else { content.buttonStyle(.bordered) }
        }
    }
}
