import SwiftUI
import AppKit

// MARK: - The structure screen
//
// Glass cards on the window's own glass, thin big numerals, green only for what an AI is changing right now, red for
// changes outside the task card or the plan. Layers run top to bottom as
// rows. Everything shown is read from the code, the plan file, git and the live task cards; what the board cannot
// know (what each link carries, which plan item each block belongs to when nobody is working on it) is left out
// rather than made up.

extension AP {
    static let live = hx(0x3ee0a8)
    static let amber = hx(0xf0b35a)
    static let bad = hx(0xff6a5c)
    static let blue = hx(0x86a9ff)
    static let glassFill = Color.white.opacity(0.028)
    static let glassLine = Color.white.opacity(0.075)
    static let labelBg = hx(0x0b1020, 0.92)
}

extension View {
    /// Panels on the structure screen: a standard material, like every other content panel (HIG keeps Liquid Glass
    /// for controls and navigation), with the same corners. Before macOS 26: 2.8 % white fill, 7.5 % white hairline, a
    /// faint highlight along the top edge.
    @ViewBuilder func archGlass() -> some View {
        let shape = RoundedRectangle(cornerRadius: T.glassRadius, style: .continuous)
        if #available(macOS 26.0, *) {
            self.modifier(ContentPanel())
        } else {
            self
            .background(AP.glassFill, in: shape)
            .overlay(shape.stroke(AP.glassLine, lineWidth: 1))
            .overlay(shape.stroke(LinearGradient(colors: [Color.white.opacity(0.06), .clear], startPoint: .top, endPoint: .center), lineWidth: 1))
        }
    }
}

/// A small rounded label (live = green, bad = red).
struct ArchChip: View {
    enum Tone { case plain, live, bad, amber }
    let text: String
    var tone: Tone = .plain
    var dot = false
    var body: some View {
        let c: Color = tone == .live ? AP.live : tone == .bad ? AP.bad : tone == .amber ? AP.amber : AP.ink2
        HStack(spacing: 6) {
            if dot { Circle().fill(c).frame(width: 6, height: 6).shadow(color: c.opacity(0.8), radius: 3) }
            Text(text).font(.system(size: 11, weight: .semibold)).lineLimit(1)
        }
        .foregroundStyle(tone == .plain ? AP.ink2 : c)
        .padding(.horizontal, 10).padding(.vertical, 4)
        .background((tone == .plain ? Color.white : c).opacity(tone == .plain ? 0.05 : 0.09), in: Capsule())
        .overlay(Capsule().stroke(tone == .plain ? AP.glassLine : c.opacity(0.38), lineWidth: 1))
    }
}

// MARK: - What an AI is doing in a block, for the map

struct BlockLive {
    let sub: String          // the plan item and the current step, or the work type when no plan item is named
    let fraction: Double?    // steps done / steps, when the task card lists steps
    let badge: String        // the session and how many files it changed in the block
    let bad: Bool            // off plan, or writing outside the task card's scope
    let now: Bool
}

func archBlockLive(level: ArchLevel, g: ArchGraph, live: [ArchLiveSession], m: AppModel) -> [String: BlockLive] {
    var out: [String: BlockLive] = [:]
    for c in level.lanes.values.joined() where !c.live.isEmpty {
        guard let s = live.first(where: { $0.id == c.live[0].sid }) else { continue }
        let inside = s.writes.filter { w in
            let id = g.nodeFor(rel: w.rel)
            return c.members.contains { mid in id == mid || g.chain(id).contains { $0.id == mid } }
        }
        let files = Set(inside.map(\.rel)).count
        let card = s.card
        let steps = card?.steps ?? []
        var sub: String
        if let it = card?.plan?.item, !it.isEmpty { sub = it }
        else if card?.plan?.inPlan == false { sub = L("计划外") }
        else if card == nil { sub = s.session.isCodex ? L("Codex · 不登记任务卡") : L("没有任务卡") }
        else { sub = card?.type ?? L("类型没登记") }
        if let cur = card?.currentStep, !steps.isEmpty { sub += L(" · 第 \(cur.index)/\(steps.count) 步") }
        let done = steps.filter { $0.status == "done" }.count
        let bad = card?.plan?.inPlan == false || !m.drift(for: s.session).isEmpty
        let who = oneLine(s.title, 12)
        out[c.id] = BlockLive(sub: sub, fraction: steps.isEmpty ? nil : Double(done) / Double(steps.count),
                              badge: L("\(who) · 改 \(num(files)) 个文件"), bad: bad, now: c.live[0].now)
    }
    return out
}

// MARK: - Three status cards: this version, how long, who is running

struct ArchStatusCards: View {
    let repo: RepoState
    let g: ArchGraph
    let live: [ArchLiveSession]
    @Environment(AppModel.self) private var m
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private let focus = SessionFocus.shared

    var body: some View {
        let pinned = focus.pinned.flatMap { id in m.sessions.first { $0.id == id && $0.repo == repo.name } }
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top, spacing: 14) {
                versionCard.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                timeCard.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                runningCard.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
            .fixedSize(horizontal: false, vertical: true)
            // A conversation clicked in the running card stays here with a way to open it, until unpinned or it ends.
            if let s = pinned {
                FlowPinnedCard(f: SessionFacts.make(s, card: m.card(for: s)), session: s, unpin: { focus.pinned = nil })
                    .transition(.opacity)
            }
        }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.16), value: pinned?.id)
        .onChange(of: repo.name) { focus.pinned = nil }
        .onChange(of: pinned == nil) { _, gone in if gone { focus.pinned = nil } }
        .onDisappear { focus.pinned = nil }
    }

    /// The plan item of the conversation pointed at or pinned: the others step back. nil when none is; .some(nil) when
    /// it works on no item of this version.
    private var litItem: String?? {
        guard let id = focus.active, let s = m.sessions.first(where: { $0.id == id && $0.repo == repo.name }) else { return nil }
        return .some(SessionChain.item(m.card(for: s)))
    }

    private func head(_ l: String, _ r: String, rTone: Color = AP.ink3) -> some View {
        // Side by side when both fit on one line; otherwise stacked and allowed to wrap, so neither is cut short.
        ViewThatFits(in: .horizontal) {
            HStack {
                Text(l).font(.system(size: 11.5, weight: .semibold)).foregroundStyle(AP.ink2).lineLimit(1)
                Spacer(minLength: 8)
                Text(r).font(.system(size: 11)).foregroundStyle(rTone).lineLimit(1)
            }
            VStack(alignment: .leading, spacing: 3) {
                Text(l).font(.system(size: 11.5, weight: .semibold)).foregroundStyle(AP.ink2).fixedSize(horizontal: false, vertical: true)
                if !r.isEmpty { Text(r).font(.system(size: 11)).foregroundStyle(rTone).fixedSize(horizontal: false, vertical: true) }
            }
        }
    }

    private func itemColor(_ st: String?) -> Color {
        switch st ?? "todo" {
        case "done", "accepted": return AP.ink
        case "doing": return AP.live
        case "blocked": return AP.amber
        default: return Color.white.opacity(0.16)
        }
    }

    // This version
    @ViewBuilder private var versionCard: some View {
        let a = repo.contract?.active
        let items = (repo.planVersion?.items ?? []).filter { ($0.status ?? "") != "cut" }
        VStack(alignment: .leading, spacing: 0) {
            if let a, let count = repo.itemCount {
                head(L("这一版 · \(a.id) \(a.title ?? "")"),
                     // One day has its own sentence: languages say one and more differently.
                     a.daysLeft.map { $0 == 1 ? L("到期还有 1 天") : $0 >= 0 ? L("到期还有 \($0) 天") : $0 == -1 ? L("已过期 1 天") : L("已过期 \(-$0) 天") } ?? L("没定到期日"),
                     rTone: (a.daysLeft ?? 1) < 0 ? AP.bad : AP.ink3)
                let done = HStack(alignment: .lastTextBaseline, spacing: 12) {
                    HStack(alignment: .lastTextBaseline, spacing: 1) {
                        Text("\(count.done)").font(AP.big(66)).modifier(BigNumberInk())
                        Text("/\(count.total)").font(AP.big(30)).foregroundStyle(AP.ink2)
                    }
                    .help(count.help)
                    Text(L("项做完")).font(.system(size: 12)).foregroundStyle(AP.ink2)
                }
                let states = HStack(alignment: .lastTextBaseline, spacing: 12) {
                    mini("\(a.doing.count)", L("在做"))
                    mini("\(a.todo.count)", L("排队"))
                    mini("\(a.awaiting.count)", L("等验收"))
                }
                // One row when the count and the three states fit side by side; otherwise the states go under the count.
                // Decided where it is placed, at the width the card gets, so no state's name is cut.
                LineOrStack(spacing: 32, lineSpacing: 8, lastAtEnd: true, onBaseline: true) { done; states }
                    .padding(.top, 12)
                if !items.isEmpty {
                    let lit = litItem
                    let back = { (id: String) in lit.map { $0 != id } ?? false }
                    HStack(spacing: 4) {
                        ForEach(items) { it in
                            let c = itemColor(it.status)
                            // The lit ones glow like the bars on the Allowance page: in progress, stuck.
                            Capsule().fill(c).frame(height: 4)
                                .shadow(color: ["doing", "blocked"].contains(it.status ?? "") ? c.opacity(0.6) : .clear, radius: 3.5)
                                .opacity(back(it.id) ? 0.3 : 1)
                        }
                    }
                    .padding(.top, 14)
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 130), spacing: 10, alignment: .leading)], alignment: .leading, spacing: 5) {
                        ForEach(items.prefix(6)) { it in
                            HStack(spacing: 5) {
                                Circle().fill(itemColor(it.status)).frame(width: 5, height: 5)
                                Text(it.id).font(.system(size: 11, weight: .semibold)).foregroundStyle((lit ?? nil) == it.id ? AP.live : AP.ink)
                                Text(it.title).font(.system(size: 11)).foregroundStyle(AP.ink2).lineLimit(1)
                            }
                            .opacity(back(it.id) ? 0.35 : 1)
                            .help(L("\(it.id) \(it.title)：\(it.stateText)"))
                        }
                    }
                    .padding(.top, 10)
                    .animation(reduceMotion ? nil : .easeOut(duration: 0.16), value: lit.map { $0 ?? "" })
                }
                if let t = repo.planScope?.addedText {
                    Text(t).font(.system(size: 11)).foregroundStyle(AP.ink2).lineLimit(2).padding(.top, 8)
                }
                Rectangle().fill(AP.glassLine).frame(height: 1).padding(.vertical, 12)
                Group {
                    if let t = repo.planScope?.lateText {
                        Text(t).foregroundStyle(AP.bad)
                    } else if let d = a.doing.first {
                        Text(L("正在做：")).foregroundStyle(AP.ink2) + Text("\(d.id) \(d.title)").foregroundStyle(AP.ink).fontWeight(.semibold)
                            + Text(a.todo.first.map { L("，下一项 \($0.id) \($0.title)") } ?? "").foregroundStyle(AP.ink2)
                    } else if let n = a.todo.first {
                        Text(L("下一项：")).foregroundStyle(AP.ink2) + Text("\(n.id) \(n.title)").foregroundStyle(AP.ink).fontWeight(.semibold)
                    } else {
                        Text(a.awaiting.isEmpty ? L("这一版的条目都做完了") : L("做完的条目等你验收：\(a.awaiting.map(\.id).joined(separator: L("、")))")).foregroundStyle(AP.ink2)
                    }
                }
                .font(.system(size: 12)).lineLimit(2)
            } else if let d = repo.contract?.draft {
                head(L("这一版 · \(d.id) \(d.title ?? "")"), L("草稿，还没定版"), rTone: AP.amber)
                Text("\(d.items)").font(AP.big(66)).modifier(BigNumberInk()).padding(.top, 12)
                Text(L("项写在草稿里。定版后才开始算进度和到期。")).font(.system(size: 12)).foregroundStyle(AP.ink2).padding(.top, 6)
            } else {
                head(L("这一版"), "")
                Text(L("这个项目还没有版本计划")).font(.system(size: 17, weight: .semibold)).foregroundStyle(AP.ink).padding(.top, 14)
                Text(L("没有 docs/versions.json，所以看不出这一版做到哪、下一项是什么。可以在「计划与提交」里看它的提交。"))
                    .font(.system(size: 12)).foregroundStyle(AP.ink2).padding(.top, 6).fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.horizontal, 20).padding(.vertical, 18)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .archGlass()
    }

    private func mini(_ v: String, _ l: String) -> some View {
        VStack(alignment: .trailing, spacing: 0) {
            Text(v).font(AP.big(26)).modifier(BigNumberInk())
            Text(l).font(.system(size: 10.5)).foregroundStyle(AP.ink3)
        }
        .frame(minWidth: 44, alignment: .trailing)
    }

    // How much longer
    @ViewBuilder private var timeCard: some View {
        let a = repo.contract?.active
        let v = repo.planVersion
        let doneHistory = (repo.plan?.versions ?? []).flatMap { $0.items ?? [] }.filter { ["done", "accepted"].contains($0.status ?? "") }.count
        VStack(alignment: .leading, spacing: 0) {
            head(L("还要多久"), L("按到期日 · 历史做完 \(doneHistory) 项"))
            if let a, let count = repo.itemCount, let dl = a.deadline, let date = Self.day(dl) {
                Text(Self.md(date)).font(AP.big(60)).modifier(BigNumberInk()).padding(.top, 10)
                Text(L("这一版写的到期日。还剩 \(count.left) 项没做完") + (a.daysLeft.map { $0 >= 0 ? L("，离到期 \($0) 天。") : L("，已经过期 \(-$0) 天。") } ?? L("。")))
                    .font(.system(size: 12)).foregroundStyle(AP.ink2).padding(.top, 6).fixedSize(horizontal: false, vertical: true)
                if let st = v?.start.flatMap(Self.day) {
                    let total = max(1, date.timeIntervalSince(st)), gone = min(max(0, m.tick.timeIntervalSince(st)), total)
                    let tf = gone / total, df = count.share
                    // One grid, so both labels take the width of the longer one, whatever the language.
                    Grid(alignment: .leading, horizontalSpacing: 10, verticalSpacing: 7) {
                        bar(L("时间过了"), tf, AP.ink2)
                        bar(L("做完了"), df, df + 0.001 < tf ? AP.amber : AP.live)
                    }
                    .padding(.top, 14)
                }
                Text(doneHistory >= 12
                     ? L("这张卡只看到期日。「有 85% 的把握哪天做完」由计划检查 plan-check.mjs 按每天做完几项算出来。")
                     : L("做完的条目不到 12 项，先不报把握，只看到期日。"))
                    .font(.system(size: 11)).foregroundStyle(AP.ink3).padding(.top, 12).fixedSize(horizontal: false, vertical: true)
            } else {
                Text("—").font(AP.big(60)).foregroundStyle(AP.ink3).padding(.top, 10)
                Text(a == nil ? L("没有生效的版本，算不出还要多久。") : L("这一版没写到期日。"))
                    .font(.system(size: 12)).foregroundStyle(AP.ink2).padding(.top, 6)
            }
        }
        .padding(.horizontal, 20).padding(.vertical, 18)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .archGlass()
    }

    private func bar(_ l: String, _ f: Double, _ c: Color) -> GridRow<some View> {
        GridRow {
            Text(l).font(.system(size: 10.5)).foregroundStyle(AP.ink3).fixedSize()
            QuotaBar(used: f * 100, tint: c)
            Text("\(Int((f * 100).rounded()))%").font(.system(size: 10.5).monospacedDigit()).foregroundStyle(AP.ink2).frame(width: 34, alignment: .trailing)
        }
    }

    static func day(_ s: String) -> Date? {
        let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd"; f.locale = Locale(identifier: "en_US_POSIX")
        return f.date(from: String(s.prefix(10)))
    }
    static func md(_ d: Date) -> String {
        if let e = englishDay(d) { return e }
        let c = Calendar.current.dateComponents([.month, .day], from: d)
        return L("\(c.month ?? 0)月\(c.day ?? 0)日")
    }

    // Running
    @ViewBuilder private var runningCard: some View {
        let ss = m.sessions.filter { $0.repo == repo.name && !$0.isStale(at: m.tick) }.sorted { ($0.busy ? 0 : 1, $1.statusSince) < ($1.busy ? 0 : 1, $0.statusSince) }
        let busy = ss.filter(\.busy).count
        VStack(alignment: .leading, spacing: 0) {
            let title = Text(L("正在跑")).font(.system(size: 11.5, weight: .semibold)).foregroundStyle(AP.ink2)
            let working = busy > 0 ? ArchChip(text: L("\(busy) 个在干活"), tone: .live, dot: true) : nil
            let waiting = ss.count > busy ? ArchChip(text: L("\(ss.count - busy) 个等你"), tone: .amber) : nil
            // The title and both chips on one line when they fit; then the chips on a line of their own; then one chip per line.
            ViewThatFits(in: .horizontal) {
                HStack { title; Spacer(); working; waiting }
                VStack(alignment: .leading, spacing: 6) { title; HStack(spacing: 8) { working; waiting } }
                VStack(alignment: .leading, spacing: 6) { title; working; waiting }
            }
            if ss.isEmpty {
                Text(L("现在没有 AI 在这个项目上")).font(.system(size: 15, weight: .semibold)).foregroundStyle(AP.ink).padding(.top, 16)
                Text(L("近 2 小时内这个项目没有活动的会话。")).font(.system(size: 12)).foregroundStyle(AP.ink2).padding(.top, 6)
            }
            // One session is shown in full; the others get one line each, so the three cards stay short. Pointing at
            // one lights what it touched on the map and in this version; a click pins it under the cards.
            if let first = ss.first { sessionBlock(first).modifier(SessionPin(s: first)).padding(.top, 14) }
            if ss.count > 1 {
                Rectangle().fill(AP.glassLine).frame(height: 1).padding(.vertical, 10)
                ForEach(ss.dropFirst().prefix(2)) { s in
                    let c = m.cards[s.sessionId]
                    HStack(spacing: 8) {
                        GlowDot(color: s.busy ? AP.live : AP.amber, filled: s.busy, size: 6)
                        Text(c?.title ?? s.shownTitle).font(.system(size: 12)).foregroundStyle(AP.ink2).lineLimit(1)
                        Spacer(minLength: 6)
                        if let cur = c?.currentStep, let n = c?.steps?.count, n > 0 {
                            Text(L("第 \(cur.index)/\(n) 步")).font(.system(size: 11).monospacedDigit()).foregroundStyle(AP.ink3)
                        }
                    }
                    .padding(.vertical, 5)   // a row that takes a click is at least 24 high
                    .modifier(SessionPin(s: s))
                }
                if ss.count > 3 {
                    Text(L("还有 \(ss.count - 3) 个，在「此刻」里看全部")).font(.system(size: 11)).foregroundStyle(AP.ink3).padding(.top, 4)
                }
            }
        }
        .padding(.horizontal, 20).padding(.vertical, 18)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .archGlass()
    }

    @ViewBuilder private func sessionBlock(_ s: LiveSession) -> some View {
        let c = m.cards[s.sessionId]
        let steps = c?.steps ?? []
        let done = steps.filter { $0.status == "done" }.count
        let tone = s.busy ? AP.live : AP.amber
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Circle().fill(s.busy ? tone : .clear).overlay(Circle().stroke(tone, lineWidth: 1.2)).frame(width: 7, height: 7)
                    .shadow(color: s.busy ? tone.opacity(0.8) : .clear, radius: 3)
                Text(c?.title ?? s.shownTitle).font(.system(size: 13, weight: .semibold)).foregroundStyle(AP.ink).lineLimit(1)
                Spacer(minLength: 6)
                if let cur = c?.currentStep, !steps.isEmpty {
                    Text(L("第 \(cur.index)/\(steps.count) 步")).font(.system(size: 11).monospacedDigit()).foregroundStyle(AP.ink2)
                }
            }
            if !steps.isEmpty {
                QuotaBar(used: Double(done) / Double(steps.count) * 100, tint: tone)
            }
            let place = touchedBlock(s)
            let stepName = c?.currentStep?.name
            if stepName != nil || place != nil {
                Text([stepName.map { L("「\(oneLine($0, 40))」") }, place.map { L("改到：\($0.0) \($0.1) 个文件") }].compactMap { $0 }.joined(separator: " · "))
                    .font(.system(size: 11.5)).foregroundStyle(AP.ink2).lineLimit(1)
            }
            planLine(s, c)
        }
    }

    /// The top-level block this session wrote into most, with the number of distinct files.
    private func touchedBlock(_ s: LiveSession) -> (String, Int)? {
        guard let ls = live.first(where: { $0.id == s.id }), !ls.writes.isEmpty else { return nil }
        var files: [String: Set<String>] = [:]
        for w in ls.writes {
            let nid = g.nodeFor(rel: w.rel)
            // Not a code file: keyed by its folder, so the card names the folder and says it is not code, instead
            // of naming the project.
            let top = nid.isEmpty ? "\u{1}" + ArchLevel.topDir(w.rel) : (g.kid(of: "", containing: nid) ?? nid)
            files[top, default: []].insert(w.rel)
        }
        guard let best = files.max(by: { ($0.value.count, $1.key) < ($1.value.count, $0.key) }) else { return nil }
        if best.key.hasPrefix("\u{1}") { return (String(best.key.dropFirst()) + L("（不是代码）"), best.value.count) }
        return (g.nodes[best.key]?.name ?? best.key, best.value.count)
    }

    @ViewBuilder private func planLine(_ s: LiveSession, _ c: TaskCard?) -> some View {
        let drift = m.drifts(for: s)
        if let c {
            if c.plan?.inPlan == true {
                (Text(L("在计划内")).fontWeight(.semibold).foregroundStyle(AP.live)
                 + Text(" · " + ((c.plan?.item).map { L("条目 \($0)") } ?? (c.plan?.ref ?? ""))).foregroundStyle(AP.ink2))
                    .font(.system(size: 11.5)).lineLimit(1)
            } else if c.plan?.inPlan == false {
                (Text(L("计划外")).fontWeight(.semibold).foregroundStyle(AP.bad) + Text(L("：") + (c.plan?.whyOff ?? L("没写原因"))).foregroundStyle(AP.ink2))
                    .font(.system(size: 11.5)).lineLimit(2).fixedSize(horizontal: false, vertical: true)
            } else {
                Text(L("计划未登记")).font(.system(size: 11.5)).foregroundStyle(AP.ink3)
            }
            if let d = drift.first(where: { $0.kind != .offPlan }) {
                // Whole, however many lines, as on the now page (NowView): it ends in the file name.
                Text(d.text).font(.system(size: 11)).foregroundStyle(AP.amber).fixedSize(horizontal: false, vertical: true)
            }
        } else {
            Text(s.isCodex ? L("Codex · 不登记任务卡，看不出在做计划里的哪一项") : L("没有登记任务卡，看不出在做计划里的哪一项"))
                .font(.system(size: 11.5)).foregroundStyle(AP.ink3).lineLimit(2)
        }
    }
}

// MARK: - The number strip under the map

struct ArchNumberStrip: View {
    let repo: RepoState
    let g: ArchGraph
    let level: ArchLevel
    let live: [ArchLiveSession]
    @Environment(AppModel.self) private var m

    var body: some View {
        let f = level.focus
        let changed = Set(live.flatMap { $0.writes.map(\.rel) }).count
        let off = m.sessions.filter { $0.repo == repo.name && !$0.isStale(at: m.tick) && !m.drift(for: $0).isEmpty }.count
        let count = repo.itemCount
        let cells: [(String, String, Color)] = [
            (count?.text ?? "—", count?.stale == true ? L("这一版做完（之前算的）") : L("这一版做完"), AP.ink),
            ("\(level.liveCards)", L("正在改的块"), level.liveCards > 0 ? AP.live : AP.ink),
            ("\(changed)", L("AI 这次改动的文件"), AP.ink),
            ("\(off)", L("跑偏的会话"), off > 0 ? AP.bad : AP.ink),
            ("\(f.files)", L("代码文件"), AP.ink),
            ("\(level.refs)", L("块之间的引用"), AP.ink),
            ("\(f.fix)", L("近 \(g.days) 天修 bug"), f.fix > 0 ? AP.defect : AP.ink),
        ]
        HStack(spacing: 0) {
            ForEach(Array(cells.enumerated()), id: \.offset) { i, c in
                VStack(spacing: 5) {
                    Text(c.0).font(AP.big(32)).foregroundStyle(c.2).lineLimit(1).minimumScaleFactor(0.6)
                    // Two lines when one is too narrow for the label, centred like the number above it.
                    Text(c.1).font(.system(size: 11)).foregroundStyle(AP.ink3).lineLimit(2).multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 16)
                .overlay(alignment: .leading) { if i > 0 { Rectangle().fill(AP.glassLine).frame(width: 1, height: 40) } }
            }
        }
        .archGlass()
    }
}

// MARK: - The map, as rows: Frontend / Middle tier / Backend / External systems, top to bottom, links as curves between rows

struct ArchRowLayout {
    static let rows = ["F", "M", "B", "S"]
    static let labelW: CGFloat = 120
    static let minBlockW: CGFloat = 118
    static let maxBlockW: CGFloat = 216
    static let blockH: CGFloat = 60
    static let blockTallH: CGFloat = 74      // one more line of 10.5-point text
    static let svcH: CGFloat = 50
    static let rowGap: CGFloat = 92
    static let topPad: CGFloat = 34          // room for the badge above a block in the first row
    static let emptyBoxW: CGFloat = 300

    var frames: [String: CGRect] = [:]
    var rowOf: [String: Int] = [:]
    var rowY: [CGFloat] = []
    var rowH: [CGFloat] = []
    /// The dashed "nothing in this row" boxes, so line labels keep off them.
    var emptyBoxes: [CGRect] = []
    var width: CGFloat = 0
    var height: CGFloat = 0

    /// `need`: how wide a block must be for its words to show whole (RowBlockView.need).
    init(level: ArchLevel, width given: CGFloat, need: (LevelCard) -> CGFloat) {
        let maxN = Self.rows.map { (level.lanes[$0] ?? []).count }.max() ?? 1
        // Fit the card; only rows with very many blocks make the map wider than the card (it then scrolls).
        width = max(given, Self.labelW + CGFloat(max(1, maxN)) * (Self.minBlockW + 16) + 8)
        let avail = width - Self.labelW
        // Order each row under the blocks it links to, so lines run short and cross less.
        var nb: [String: [String]] = [:]
        for e in level.edges { nb[e.from, default: []].append(e.to); nb[e.to, default: []].append(e.from) }
        var xOf: [String: CGFloat] = [:]
        var y = Self.topPad
        for (ri, lane) in Self.rows.enumerated() {
            var cards = level.lanes[lane] ?? []
            if ri > 0 {
                let key: (LevelCard) -> CGFloat = { c in
                    let xs = (nb[c.id] ?? []).compactMap { xOf[$0] }
                    return xs.isEmpty ? .greatestFiniteMagnitude : xs.reduce(0, +) / CGFloat(xs.count)
                }
                cards = cards.enumerated().sorted { a, b in
                    let ka = key(a.element), kb = key(b.element)
                    return ka != kb ? ka < kb : a.offset < b.offset
                }.map(\.element)
            }
            let slot = avail / CGFloat(max(1, cards.count))
            // Blocks take the room their row has, so names are not cut short when a row has few blocks. Past the usual
            // width only as far as the row's longest numbers line needs, and never past the block's share of the row.
            let room = slot - (lane == "S" ? 16 : 28)
            let usual = min(Self.maxBlockW, max(Self.minBlockW, room))
            let widest = cards.map(need).max() ?? 0
            let bw = max(usual, min(room, widest))
            // Narrower than that still, the numbers line takes two lines and the row grows to hold them: a number cut
            // off is a wrong number.
            let h = lane == "S" ? Self.svcH : widest > bw ? Self.blockTallH : Self.blockH
            rowY.append(y); rowH.append(h)
            if cards.isEmpty { emptyBoxes.append(CGRect(x: Self.labelW, y: y, width: Self.emptyBoxW, height: h)) }
            for (i, c) in cards.enumerated() {
                let cx = Self.labelW + slot * (CGFloat(i) + 0.5)
                frames[c.id] = CGRect(x: cx - bw / 2, y: y, width: bw, height: h)
                rowOf[c.id] = ri
                xOf[c.id] = cx
            }
            y += h + Self.rowGap
        }
        height = y - Self.rowGap + 10
    }
}

/// Links: straight down out of a block, a horizontal run in the channel between
/// two rows, straight down into the other block, with rounded corners. Runs that share a channel are spread apart.
struct RowEdgeGeometry {
    static let corner: CGFloat = 9

    struct Curve {
        let e: LevelEdge
        let pts: [CGPoint]
        let seg: [CGFloat]
        let length: CGFloat

        init(e: LevelEdge, pts: [CGPoint]) {
            self.e = e
            self.pts = pts
            var s: [CGFloat] = []
            for i in 0..<(pts.count - 1) { s.append(hypot(pts[i + 1].x - pts[i].x, pts[i + 1].y - pts[i].y)) }
            seg = s
            length = max(0.001, s.reduce(0, +))
        }

        var path: Path {
            var p = Path()
            p.move(to: pts[0])
            if pts.count > 2 {
                for i in 1..<(pts.count - 1) {
                    let r = min(RowEdgeGeometry.corner, seg[i - 1] / 2, seg[i] / 2)
                    p.addArc(tangent1End: pts[i], tangent2End: pts[i + 1], radius: max(0.1, r))
                }
            }
            p.addLine(to: pts[pts.count - 1])
            return p
        }

        func point(_ t: CGFloat) -> CGPoint {
            var d = max(0, min(1, t)) * length
            for i in 0..<seg.count {
                if d <= seg[i] || i == seg.count - 1 {
                    let f = seg[i] > 0 ? min(1, d / seg[i]) : 0
                    return CGPoint(x: pts[i].x + (pts[i + 1].x - pts[i].x) * f, y: pts[i].y + (pts[i + 1].y - pts[i].y) * f)
                }
                d -= seg[i]
            }
            return pts[pts.count - 1]
        }

        /// Where a label goes: the horizontal run, else the middle of the line.
        var labelLeg: (CGPoint, CGPoint) {
            var best: (CGPoint, CGPoint)? = nil, bestLen: CGFloat = 0
            for i in 0..<seg.count where abs(pts[i].y - pts[i + 1].y) < 0.5 && seg[i] > bestLen { best = (pts[i], pts[i + 1]); bestLen = seg[i] }
            if let best, bestLen > 40 { return best }
            let m = point(0.5)
            return (CGPoint(x: m.x, y: m.y - 14), CGPoint(x: m.x, y: m.y + 14))
        }
    }

    let curves: [Curve]

    init(edges: [LevelEdge], L: ArchRowLayout) {
        enum Side { case top, bottom, left, right }
        // Which side of each block every link leaves or enters, then spread the ports along that side.
        var ends: [String: (Side, Side)] = [:]
        var bySide: [String: [(id: String, other: CGFloat)]] = [:]
        func key(_ b: String, _ s: Side) -> String { "\(b)|\(s)" }
        let rowBlocks: [Int: [(String, CGRect)]] = Dictionary(grouping: L.frames.map { ($0.key, $0.value) }, by: { L.rowOf[$0.0] ?? 0 })
        for e in edges {
            guard let a = L.frames[e.from], let b = L.frames[e.to], let ra = L.rowOf[e.from], let rb = L.rowOf[e.to] else { continue }
            var s: (Side, Side)
            if ra < rb { s = (.bottom, .top) }
            else if ra > rb { s = (.top, .bottom) }
            else {
                let between = (rowBlocks[ra] ?? []).contains { $0.0 != e.from && $0.0 != e.to && $0.1.midX > min(a.midX, b.midX) && $0.1.midX < max(a.midX, b.midX) }
                s = between ? (.bottom, .bottom) : (a.midX < b.midX ? (.right, .left) : (.left, .right))
            }
            ends[e.id] = s
            if e.toService {
                // All of a block's service calls leave from one port, the rightmost on its bottom edge.
                let pid = "svc|" + e.from
                if !(bySide[key(e.from, .bottom)] ?? []).contains(where: { $0.id == pid }) {
                    bySide[key(e.from, .bottom), default: []].append((pid, .greatestFiniteMagnitude))
                }
            } else {
                bySide[key(e.from, s.0), default: []].append((e.id, b.midX))
                bySide[key(e.to, s.1), default: []].append((e.id, a.midX))
            }
        }
        func port(_ block: String, _ side: Side, _ id: String) -> CGPoint {
            let r = L.frames[block]!
            switch side {
            case .left: return CGPoint(x: r.minX, y: r.midY)
            case .right: return CGPoint(x: r.maxX, y: r.midY)
            case .top, .bottom:
                let list = (bySide[key(block, side)] ?? []).sorted { $0.other < $1.other }
                let i = list.firstIndex { $0.id == id } ?? 0
                let x = r.minX + 16 + (r.width - 32) * CGFloat(i + 1) / CGFloat(list.count + 1)
                return CGPoint(x: x, y: side == .top ? r.minY : r.maxY)
            }
        }
        // The channel (gap under row g) each route runs its horizontal leg in.
        func gap(_ g: Int) -> (CGFloat, CGFloat) {
            let top = L.rowY[g] + L.rowH[g]
            return (top, g + 1 < L.rowY.count ? L.rowY[g + 1] : top + ArchRowLayout.rowGap)
        }
        var legs: [(id: String, g: Int, key: CGFloat, svc: Bool)] = []
        for e in edges {
            guard let s = ends[e.id], let ra = L.rowOf[e.from], let rb = L.rowOf[e.to], let a = L.frames[e.from], let b = L.frames[e.to] else { continue }
            let g: Int?
            switch s {
            case (.bottom, .top): g = e.toService ? rb - 1 : ra     // service links gather just above the services
            case (.top, .bottom): g = ra - 1
            case (.bottom, .bottom): g = ra
            default: g = nil
            }
            if let g, g >= 0 { legs.append((e.id, g, (a.midX + b.midX) / 2, e.toService)) }
        }
        // Service calls share one bus line low in their channel; code links spread over the channel above it.
        var legY: [String: CGFloat] = [:]
        for (g, list) in Dictionary(grouping: legs, by: { $0.g }) {
            let (top, bot) = gap(g)
            let mixed = list.contains { $0.svc } && list.contains { !$0.svc }
            for l in list where l.svc { legY[l.id] = bot - 20 }
            let ls = list.filter { !$0.svc }.sorted { $0.key < $1.key }
            let lo = top + 16, hi = mixed ? bot - 36 : bot - 16
            for (k, l) in ls.enumerated() {
                legY[l.id] = ls.count == 1 ? (lo + hi) / 2 : lo + (hi - lo) * CGFloat(k) / CGFloat(ls.count - 1)
            }
        }
        var cs: [Curve] = []
        for e in edges {
            guard let s = ends[e.id] else { continue }
            let p0 = port(e.from, s.0, e.toService ? "svc|" + e.from : e.id)
            var p3 = e.toService ? L.frames[e.to].map { CGPoint(x: $0.midX, y: $0.minY) } ?? .zero : port(e.to, s.1, e.id)
            switch s {
            case (.left, .right), (.right, .left):
                p3.x += p3.x > p0.x ? -3 : 3
                cs.append(Curve(e: e, pts: [p0, p3]))
            default:
                p3.y += s.1 == .top ? -3 : 3
                if abs(p0.x - p3.x) < 1.5 {
                    cs.append(Curve(e: e, pts: [p0, CGPoint(x: p0.x, y: p3.y)]))
                } else {
                    let y = legY[e.id] ?? (p0.y + p3.y) / 2
                    cs.append(Curve(e: e, pts: [p0, CGPoint(x: p0.x, y: y), CGPoint(x: p3.x, y: y), p3]))
                }
            }
        }
        curves = cs
    }

    func touches(_ a: String, _ b: String) -> Bool {
        curves.contains { ($0.e.from == a && $0.e.to == b) || ($0.e.from == b && $0.e.to == a) }
    }

    /// Lines, arrowheads and labels on the lines. The board labels what it knows: how many
    /// references the link stands for (or how many files call a service), never what the link "carries".
    /// A label is only drawn where it covers no block, no empty-row box and no other label.
    /// `lit`: light runs along the live links (FlowLight.swift), so their rails stay dimmer and the light stands out.
    /// `part`: with light running, the lines are drawn under it and the labels over it (the light passes behind them).
    enum Part { case all, lines, labels }
    func draw(_ ctx: GraphicsContext, focus: String?, liveIds: Set<String>, badIds: Set<String>, labelled: Set<String>, obstacles: [CGRect],
              lit: Bool, part: Part) {
        struct Want { let c: Curve; let lv: Bool; let bad: Bool; let on: Bool }
        var wants: [Want] = []
        for c in curves {
            let lv = liveIds.contains(c.e.from) || liveIds.contains(c.e.to)
            let bad = badIds.contains(c.e.from) || badIds.contains(c.e.to)
            let on = focus.map { c.e.from == $0 || c.e.to == $0 } ?? false
            let testOnly = c.e.t >= c.e.n && c.e.n > 0
            var col = Color.white
            var alpha: Double = c.e.toService ? 0.11 : (testOnly ? 0.22 : 0.4)
            var w: CGFloat = c.e.toService ? 0.8 : min(2.2, 1 + log2(CGFloat(max(1, c.e.n))) * 0.2)
            if lv { col = bad ? AP.bad : AP.live; alpha = lit ? 0.38 : 0.6; w = max(w, lit ? 1.4 : 1.6) }
            if focus != nil { alpha = on ? max(alpha, 0.85) : alpha * 0.25 }
            let dash: [CGFloat] = c.e.toService ? [] : (testOnly ? [4, 4] : [])
            if labelled.contains(c.e.id) || on || lv { wants.append(Want(c: c, lv: lv, bad: bad, on: on)) }
            if part == .labels { continue }
            ctx.stroke(c.path, with: .color(col.opacity(alpha)), style: StrokeStyle(lineWidth: w, lineCap: .round, lineJoin: .round, dash: dash))
            // Arrowhead at the used side, and a dot where the line leaves.
            let n = c.pts.count
            let end = c.pts[n - 1], prev = c.pts[n - 2]
            let len = max(0.001, hypot(end.x - prev.x, end.y - prev.y))
            let ux = (end.x - prev.x) / len, uy = (end.y - prev.y) / len
            var a = Path()
            a.move(to: end)
            a.addLine(to: CGPoint(x: end.x - ux * 6.5 - uy * 3.4, y: end.y - uy * 6.5 + ux * 3.4))
            a.addLine(to: CGPoint(x: end.x - ux * 6.5 + uy * 3.4, y: end.y - uy * 6.5 - ux * 3.4))
            a.closeSubpath()
            ctx.fill(a, with: .color(col.opacity(min(1, alpha + 0.15))))
            ctx.fill(Path(ellipseIn: CGRect(x: c.pts[0].x - 2, y: c.pts[0].y - 2, width: 4, height: 4)), with: .color(col.opacity(min(1, alpha + 0.1))))
        }
        if part == .lines { return }
        // Most important labels first: the focused block's, the live ones, then the busiest links.
        var taken = obstacles.map { $0.insetBy(dx: -3, dy: -3) }
        for wnt in wants.sorted(by: { ($0.on || $0.lv ? 0 : 1, -$0.c.e.n) < ($1.on || $1.lv ? 0 : 1, -$1.c.e.n) }) {
            let c = wnt.c
            let testOnly = c.e.t >= c.e.n && c.e.n > 0
            let txt = c.e.toService ? L("\(num(c.e.n)) 个文件调用") : (testOnly ? L("\(num(c.e.n)) 处 · 只有测试用") : L("\(num(c.e.n)) 处引用"))
            let r = ctx.resolve(Text(txt).font(.system(size: 10.5, weight: .medium))
                .foregroundStyle(wnt.lv ? (wnt.bad ? AP.bad : AP.live) : Color.white.opacity(wnt.on ? 0.92 : 0.66)))
            let sz = r.measure(in: CGSize(width: 240, height: 40))
            let (p, q) = c.labelLeg
            func box(_ f: CGFloat) -> CGRect {
                let m = CGPoint(x: p.x + (q.x - p.x) * f, y: p.y + (q.y - p.y) * f)
                return CGRect(x: m.x - sz.width / 2 - 6, y: m.y - sz.height / 2 - 2, width: sz.width + 12, height: sz.height + 4)
            }
            var placed: CGRect? = [0.5, 0.35, 0.65, 0.2, 0.8, 0.1, 0.9].map { box(CGFloat($0)) }.first { b in !taken.contains { $0.intersects(b) } }
            // The focused and live links' labels may crowd other labels, but never sit on a block's text
            // (a short link between two neighbouring blocks has no room; select the block to see its count in the details).
            if placed == nil && (wnt.on || wnt.lv), !obstacles.contains(where: { $0.intersects(box(0.5)) }) { placed = box(0.5) }
            guard let b = placed else { continue }
            taken.append(b)
            ctx.fill(RoundedRectangle(cornerRadius: 5).path(in: b), with: .color(AP.labelBg))
            ctx.stroke(RoundedRectangle(cornerRadius: 5).path(in: b), with: .color(Color.white.opacity(0.08)), lineWidth: 1)
            ctx.draw(r, at: CGPoint(x: b.midX, y: b.midY))
        }
    }
}

struct ArchRowMap: View {
    let level: ArchLevel
    let width: CGFloat
    let selected: String?
    @Binding var hover: String?
    let animate: Bool
    let liveInfo: [String: BlockLive]
    /// While the last-change button is on: the blocks the last code commit changed, lit as a conversation's chain is.
    let last: Set<String>?
    let onSelect: (String) -> Void
    let onOpen: (String) -> Void

    var body: some View {
        let L = ArchRowLayout(level: level, width: width, need: { RowBlockView.need($0, liveInfo[$0.id]) })
        let geo = RowEdgeGeometry(edges: level.edges, L: L)
        let cards = ArchRowLayout.rows.flatMap { level.lanes[$0] ?? [] }
        let chain = last ?? SessionFocus.shared.active.map { SessionChain.blocks(cards, $0) }
        let focusId = Self.focus(hover: hover, selected: selected, chain: chain)
        let liveIds = Set(liveInfo.filter { $0.value.now }.map(\.key))
        let badIds = Set(liveInfo.filter { $0.value.bad }.map(\.key))
        // Label the busiest links; the rest show their label on hover.
        let labelled = Set(geo.curves.map(\.e).filter { !$0.toService }.sorted { $0.n > $1.n }.prefix(6).map(\.id))

        return ZStack(alignment: .topLeading) {
            // Row labels and the faint rules between rows.
            ForEach(Array(ArchRowLayout.rows.enumerated()), id: \.element) { ri, lane in
                if ri > 0 {
                    Rectangle().fill(Color.white.opacity(0.05)).frame(width: L.width, height: 1)
                        .offset(x: 0, y: L.rowY[ri] - ArchRowLayout.rowGap / 2)
                }
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(Self.laneTitle(lane)).font(.system(size: 13, weight: .semibold)).foregroundStyle(AP.ink).explain(AP.laneName[lane] ?? "")
                        Text("\((level.lanes[lane] ?? []).reduce(0) { $0 + max(1, $1.members.count) })").font(.system(size: 11).monospacedDigit()).foregroundStyle(AP.ink3)
                    }
                    Text(Self.laneSub(lane)).font(.system(size: 11)).foregroundStyle(AP.ink3)
                }
                .frame(width: ArchRowLayout.labelW - 12, alignment: .leading)
                .offset(x: 0, y: L.rowY[ri] + L.rowH[ri] / 2 - 18)
            }

            // Labels keep off blocks, the empty-row boxes and the badges above live blocks.
            let obstacles = Array(L.frames.values) + L.emptyBoxes
                + liveInfo.compactMap { k, _ in L.frames[k].map { f in
                    let w = max(f.width, 220)
                    return CGRect(x: Self.chipFlush(f, L) ? f.maxX - w : f.minX, y: f.minY - 30, width: w, height: 24) } }
            Canvas { ctx, _ in geo.draw(ctx, focus: focusId, liveIds: liveIds, badIds: badIds, labelled: labelled, obstacles: obstacles,
                                        lit: animate, part: animate ? .lines : .all) }
                .frame(width: L.width, height: L.height)
                .allowsHitTesting(false)
            if animate {
                // Light runs along the links of the blocks AI is changing now (FlowLight.swift): into the block first,
                // then out along its own links.
                let calls = Dictionary(grouping: geo.curves.filter { $0.e.toService && liveIds.contains($0.e.from) }, by: \.e.from).mapValues(\.count)
                FlowLightLayer(links: geo.curves.compactMap { c in
                    let toLive = liveIds.contains(c.e.to)
                    guard toLive || liveIds.contains(c.e.from) else { return nil }
                    let bad = badIds.contains(c.e.from) || badIds.contains(c.e.to)
                    // A block's service calls share one trunk out of the block.
                    let shared = c.e.toService ? Double(calls[c.e.from] ?? 1) : 1
                    return FlowLink(id: c.e.id, path: c.path, length: c.length, color: NSColor(bad ? AP.bad : AP.live),
                                    delay: toLive ? 0 : FlowClock.relay, weight: 1 / shared.squareRoot())
                })
                .frame(width: L.width, height: L.height)
                .allowsHitTesting(false)
                Canvas { ctx, _ in geo.draw(ctx, focus: focusId, liveIds: liveIds, badIds: badIds, labelled: labelled, obstacles: obstacles,
                                            lit: true, part: .labels) }
                    .frame(width: L.width, height: L.height)
                    .allowsHitTesting(false)
            }

            ForEach(Array(ArchRowLayout.rows.enumerated()), id: \.element) { ri, lane in
                if (level.lanes[lane] ?? []).isEmpty {
                    Text(Self.emptyLane(lane))
                        .font(.system(size: 11)).foregroundStyle(AP.ink3)
                        .padding(.horizontal, 12).frame(height: L.rowH[ri])
                        .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.white.opacity(0.08), style: StrokeStyle(lineWidth: 1, dash: [3, 3])))
                        .offset(x: ArchRowLayout.labelW, y: L.rowY[ri])
                }
            }

            ForEach(cards) { c in
                if let r = L.frames[c.id] {
                    let info = liveInfo[c.id]
                    RowBlockView(card: c, info: info, selected: selected == c.id,
                                 dimmed: Self.dims(c.id, focus: focusId, chain: chain, touches: geo.touches), animate: animate)
                        .frame(width: r.width, height: r.height)
                        .contentShape(Rectangle())
                        .onTapGesture(count: 2) { onOpen(c.id) }
                        .onTapGesture { onSelect(c.id) }
                        .byKeyboard { onSelect(c.id) }
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel(c.spoken(live: info != nil)).accessibilityAddTraits(selected == c.id ? [.isButton, .isSelected] : .isButton)
                        .accessibilityAction { onSelect(c.id) }
                        .hovering { inside in if inside { hover = c.id } else if hover == c.id { hover = nil } }
                        .overlay(alignment: .topTrailing) {
                            if c.canOpen || c.kind == .others {
                                Button { onOpen(c.id) } label: {
                                    Image(systemName: c.kind == .others ? "plus" : "chevron.right")
                                        .font(.system(size: 9.5, weight: .bold)).foregroundStyle(AP.ink2).flipsForRightToLeftLayoutDirection(true)
                                        .frame(width: 20, height: 20).roomy(3, 3)
                                }
                                .accessibilityLabel(Self.openLabel(c))
                                .buttonStyle(.plain).help(Self.openHelp(c)).padding(3)
                            }
                        }
                        .help(Self.cardHelp(c, info))
                        .offset(x: r.minX, y: r.minY)
                    if let info {
                        // Near the right edge the tag ends where the block ends, so it is never cut off by the panel.
                        let flush = Self.chipFlush(r, L)
                        ArchChip(text: info.badge, tone: info.bad ? .bad : .live, dot: info.now)
                            .fixedSize()
                            .frame(width: flush ? r.maxX : nil, alignment: .trailing)
                            .offset(x: flush ? 0 : r.minX, y: r.minY - 28)
                            .allowsHitTesting(false)
                    }
                }
            }
        }
        .frame(width: L.width, height: L.height, alignment: .topLeading)
    }

    /// A block's tag is right-aligned to it when the tag (up to about 260 pt) would run past the map's right edge.
    static func chipFlush(_ r: CGRect, _ L: ArchRowLayout) -> Bool { r.minX + 260 > L.width }

    /// The block the map centres on: the one under the pointer, else the selected one, unless a conversation is
    /// pointed at or pinned in the running card, or the last-change button is on (`chain`, the blocks written into),
    /// which the selected block gives way to.
    static func focus(hover: String?, selected: String?, chain: Set<String>?) -> String? { hover ?? (chain == nil ? selected : nil) }

    /// Whether a block steps back: around the focused block, those it has no link with; with a conversation instead,
    /// those it did not write into.
    static func dims(_ id: String, focus: String?, chain: Set<String>?, touches: (String, String) -> Bool) -> Bool {
        if let f = focus { return f != id && !touches(f, id) }
        return chain.map { !$0.contains(id) } ?? false
    }
}

/// The map's words. Worked out here because `body` calls its layout `L`, which hides the L() that translates.
extension ArchRowMap {
    static func laneTitle(_ lane: String) -> String { lane == "S" ? L("外部系统") : AP.laneTitle(lane) }
    static func laneSub(_ lane: String) -> String { lane == "S" ? L("代码直接调用的") : AP.laneSubTitle(lane) }
    static func emptyLane(_ lane: String) -> String {
        lane == "B" ? L("这一层没有按「数据与存储」归类的文件") : lane == "S" ? L("这一层的代码没有直接调用外部服务") : L("这一层没有这一类文件")
    }
    static func openLabel(_ c: LevelCard) -> String { c.kind == .others ? L("把这一行全部展开") : L("拆开 \(c.title) 看里面") }
    static func openHelp(_ c: LevelCard) -> String { c.kind == .others ? L("把这一行全部展开") : L("拆开看里面的小块") }
    static func cardHelp(_ c: LevelCard, _ info: BlockLive?) -> String {
        c.title + (c.pkg.map { L("（属于 ") + $0 + L("）") } ?? "") + (info.map { "\n" + $0.badge + "\n" + $0.sub } ?? "")
    }
}

struct RowBlockView: View {
    let card: LevelCard
    let info: BlockLive?
    let selected: Bool
    let dimmed: Bool
    let animate: Bool

    var body: some View {
        let svc = card.kind == .service
        let tone: Color? = info.map { $0.bad ? AP.bad : AP.live }
        let shape = RoundedRectangle(cornerRadius: svc ? 14 : 8, style: .continuous)
        let sub = Self.sub(card, info)
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 5) {
                if svc { Image(systemName: "network").font(.system(size: 9.5)).foregroundStyle(AP.ink3) }
                Text(card.title).font(.system(size: 12.5, weight: .semibold)).foregroundStyle(AP.ink)
                    .lineLimit(1).truncationMode(.middle).layoutPriority(1)
                if let pkg = card.pkg {
                    Text(pkg).font(.system(size: 10.5)).foregroundStyle(AP.ink3).lineLimit(1).truncationMode(.tail)
                }
                Spacer(minLength: (card.canOpen || card.kind == .others) ? 18 : 0)
            }
            HStack(spacing: 6) {
                // Two lines only where the row is too narrow for one; ArchRowLayout then makes the row taller.
                Text(sub).font(.system(size: 10.5).monospacedDigit()).foregroundStyle(tone ?? AP.ink2).lineLimit(2)
                Spacer(minLength: 0)
                if info == nil, !svc, card.fix > 0 {
                    Text(L("修 \(card.fix)")).font(.system(size: 10, weight: .semibold).monospacedDigit()).foregroundStyle(AP.defect).fixedSize().explain("修复次数")  // not UI text: glossary key
                }
            }
            if !svc {
                Spacer(minLength: 0)
                Group {
                    if let f = info?.fraction { QuotaBar(used: f * 100, tint: tone ?? AP.live) } else { Capsule().fill(Color.white.opacity(0.07)) }
                }
                .frame(height: 2.5)
            }
        }
        .padding(.horizontal, 11).padding(.vertical, 8)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(tone.map { $0.opacity(0.09) } ?? Color.white.opacity(selected ? 0.06 : (svc ? 0.02 : 0.035)), in: shape)
        .overlay(shape.stroke(selected ? AP.blue : (tone.map { $0.opacity(0.5) } ?? Color.white.opacity(svc ? 0.14 : 0.11)),
                              style: StrokeStyle(lineWidth: selected ? 1.8 : 1, dash: svc && !selected ? [1.5, 3] : [])))
        .overlay {
            if let tone, info?.now == true, !animate { shape.stroke(tone, lineWidth: 1.6) }
        }
        .shadow(color: (tone ?? .clear).opacity(0.45), radius: 14)
        // The edge lights up as the light arrives (FlowLight.swift). Outside the shadow, so the shadow is not
        // re-rendered while it animates.
        .overlay {
            if let tone, info?.now == true, animate { FlowBlockEdge(cornerRadius: svc ? 14 : 8, color: NSColor(tone)).allowsHitTesting(false) }
        }
        .opacity(dimmed ? 0.4 : 1)
    }

    /// The block's second line: what the AI is doing in it, else its size and how often it changed.
    static func sub(_ card: LevelCard, _ info: BlockLive?) -> String {
        if let info { return info.sub }
        if card.kind == .node { return (card.files <= 1 && card.loc > 0 ? L("\(num(card.loc)) 行") : L("\(num(card.files)) 个文件")) + L(" · 改 \(num(card.churn))") }
        return card.sub
    }

    /// How wide the block must be for its second line and the fix count beside it to show whole, in the fonts above.
    /// The name is left out: it is cut in the middle by design and its whole text is in the tooltip.
    static func need(_ card: LevelCard, _ info: BlockLive?) -> CGFloat {
        func w(_ s: String, _ f: NSFont) -> CGFloat { ceil((s as NSString).size(withAttributes: [.font: f]).width) }
        var line = w(sub(card, info), .monospacedDigitSystemFont(ofSize: 10.5, weight: .regular))
        if info == nil, card.kind != .service, card.fix > 0 {
            // The row's spacing comes twice: on either side of the spacer between the two.
            line += 12 + w(L("修 \(card.fix)"), .monospacedDigitSystemFont(ofSize: 10, weight: .semibold))
        }
        return line + 22   // the padding on either side
    }
}

/// The map's legend, in the board's own terms.
struct ArchLegend: View {
    let days: Int
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            FlowRow(spacing: 18) {
                key(box(Color.white.opacity(0.11), Color.white.opacity(0.035)), L("没有 AI 在改"))
                key(box(AP.live.opacity(0.5), AP.live.opacity(0.09)), L("AI 正在改"))
                key(box(AP.bad.opacity(0.6), AP.bad.opacity(0.1)), L("改到计划外或任务卡范围外"))
                key(box(Color.white.opacity(0.14), Color.white.opacity(0.02), dash: true), L("外部服务"))
                key(line(Color.white.opacity(0.4)), L("代码引用，箭头指向被用的一方"))
                key(line(AP.live.opacity(0.7), dot: true), L("正在改的块的连线，有光脉冲"))
                key(line(Color.white.opacity(0.3), dash: [4, 4]), L("只有测试在用"))
                key(line(Color.white.opacity(0.22)), L("细线：调用外部服务，汇成一条总线"))
            }
            Text(L("块里「改」是近 \(days) 天改过它的提交数，「修」是其中修 bug 的。层是按文件位置和写法推断的，点块在下面看依据。单击只看它和谁相连，双击或点 › 拆开到下一层。")
                 + L("线上的标签只写看板能核实的：几处引用、几个文件调用；这条线传的是什么，要等项目写了结构说明才标得出来。"))
                .font(.system(size: 11)).foregroundStyle(AP.ink3).fixedSize(horizontal: false, vertical: true)
        }
        .font(.system(size: 11.5)).foregroundStyle(AP.ink2)
    }

    private func key<V: View>(_ v: V, _ t: String) -> some View { HStack(spacing: 7) { v; Text(t).lineLimit(1).fixedSize() } }
    private func box(_ s: Color, _ f: Color, dash: Bool = false) -> some View {
        RoundedRectangle(cornerRadius: 4).fill(f).frame(width: 22, height: 12)
            .overlay(RoundedRectangle(cornerRadius: 4).stroke(s, style: StrokeStyle(lineWidth: 1, dash: dash ? [1.5, 2.5] : [])))
    }
    private func line(_ c: Color, dash: [CGFloat] = [], dot: Bool = false) -> some View {
        ZStack {
            Path { p in p.move(to: CGPoint(x: 0, y: 6)); p.addLine(to: CGPoint(x: 26, y: 6)) }
                .stroke(c, style: StrokeStyle(lineWidth: 1.4, dash: dash))
            if dot { Circle().fill(AP.hx(0xdffff3)).frame(width: 4, height: 4).shadow(color: AP.live, radius: 3).offset(x: 4) }
        }
        .frame(width: 26, height: 12)
    }
}
