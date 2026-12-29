import SwiftUI

// MARK: - The now card on the Allowance page, and the three small numbers beside the total
//
// Both read what the two usage counts already keep (UsageState.active and .recent, and Codex's the same way); nothing
// else is read for them.

/// The last hour minute by minute, and the conversations working now with what each used in that hour.
struct UsageNow: Equatable {
    static let span = 60, rateSpan = 5

    /// Tokens in each of the last 60 whole minutes, oldest first. The minute under way is left out: its replies are
    /// still coming in.
    var minutes: [Int]
    var rows: [Row] = []
    var total: Int { minutes.reduce(0, +) }
    /// Tokens a minute over the last five whole minutes.
    var rate: Int { minutes.suffix(Self.rateSpan).reduce(0, +) / Self.rateSpan }

    /// A conversation working now: its id, the name and project the board shows for it, and whose account it runs on
    /// (nil when the board does not know).
    struct Busy: Equatable {
        let sid: String
        let title: String
        let project: String
        let account: String?
    }

    struct Row: Equatable, Identifiable {
        var id: String { busy.sid }
        let busy: Busy
        let tok: Int
    }

    /// `codex`: Codex's count, nil where it is not counted. Its sessions' minutes are kept by the session a thread is
    /// counted in, as `busy` names them.
    static func make(_ s: UsageSnapshot?, now: Date, busy: [Busy], codex: CodexUsageSnapshot?) -> UsageNow {
        let end = Int(now.timeIntervalSince1970 / 60)
        let start = end - span
        var out = UsageNow(minutes: Array(repeating: 0, count: span))
        var bySid: [String: Int] = [:]
        for recent in [s?.recent ?? [:], codex?.recent ?? [:]] {
            for (sid, mins) in recent {
                for (m, t) in mins where m >= start && m < end {
                    out.minutes[m - start] += t.total
                    bySid[sid, default: 0] += t.total
                }
            }
        }
        var seen = Set<String>()
        out.rows = busy.filter { seen.insert($0.sid).inserted }.map { Row(busy: $0, tok: bySid[$0.sid] ?? 0) }
            .sorted { $0.tok != $1.tok ? $0.tok > $1.tok : $0.busy.title < $1.busy.title }
        return out
    }

    /// The board's open conversations that are working now, Claude's and Codex's. A Codex thread forked from another
    /// stands under the session it is counted in, as on the rest of the page.
    @MainActor static func busy(_ m: AppModel) -> [Busy] {
        let codex = UsageStore.shared.codexUse
        return m.sessions.filter { $0.busy && !$0.sessionId.isEmpty }.map {
            $0.isCodex
                ? Busy(sid: codex?.counted(in: $0.sessionId) ?? $0.sessionId, title: $0.shownTitle, project: $0.repo, account: FlowGraph.codex)
                : Busy(sid: $0.sessionId, title: $0.shownTitle, project: $0.repo, account: $0.profile.isEmpty ? nil : $0.profile)
        }
    }

    /// Minutes under an hour, else hours to one decimal; a dash for none.
    static func duration(minutes m: Int) -> String {
        if m <= 0 { return "—" }
        if m < 60 { return L("\(m) 分钟") }
        return L("\(String(format: "%.1f", Double(m) / 60)) 小时")
    }
}

/// The card. It reads the clock, which moves one beat in ten seconds and only while a window can be seen, and nothing
/// else on the page does: as the minutes move only this card is worked out again, and the line inside it only when a
/// minute has passed.
struct UsageNowCard: View {
    @Environment(AppModel.self) private var m

    var body: some View {
        let busy = UsageNow.busy(m)
        let now = UsageNow.make(UsageStore.shared.snap, now: m.tick, busy: busy, codex: UsageStore.shared.codexUse)
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(L("此刻")).font(T.section)
                Text(L("最近 60 分钟")).font(T.meta).foregroundStyle(Color.faint).lineLimit(1)
                Spacer(minLength: 8)
                rate(now)
            }
            .frame(height: UsageBoard.head)
            NowSpark(minutes: now.minutes).frame(minHeight: 52, idealHeight: 52, maxHeight: .infinity)
            if now.rows.isEmpty { idle(now) } else { rows(now) }
        }
        .padding(UsageBoard.inset)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .glassCard()
    }

    private func rate(_ n: UsageNow) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 5) {
            Text(L("每分钟")).font(T.meta).foregroundStyle(.secondary)
            Text(tokText(n.rate)).font(.system(size: 20, weight: .light).monospacedDigit())
            Text("token").font(T.meta).foregroundStyle(.secondary)
        }
        .fixedSize()
        .accessibilityElement(children: .combine)
        .floatNote(L("现在每分钟"), [L("最近 5 个整分钟里，平均每分钟用的 token。"),
                                    L("正在进行的这一分钟不算在内。会话记录每分钟读一次，最近那一分钟可能还没读全，所以这个数和曲线最右边会偏低一点，过一两分钟补齐。")])
    }

    /// The most conversations named; with more working, one line fewer and the rest counted together under them.
    static let most = 4

    /// One line each: whose it is by its colour, the conversation, what it used. Its project and account are in the
    /// card that shows on hover.
    private func rows(_ n: UsageNow) -> some View {
        let shown = n.rows.count > Self.most ? Array(n.rows.prefix(Self.most - 1)) : n.rows
        let rest = Array(n.rows.dropFirst(shown.count))
        return VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Text(L("正在干活的会话 · \(n.rows.count) 个")).font(T.label).foregroundStyle(.secondary)
                Spacer(minLength: 8)
                Text(L("这 60 分钟")).font(T.meta).foregroundStyle(Color.faint)
            }
            ForEach(shown) { r in
                let c = Color(nsColor: NSColor(hex: FlowGraph.tint(r.busy.account)))
                line(Circle().fill(c).frame(width: 7, height: 7).shadow(color: c, radius: 4), r.busy.title, r.tok)
                    .floatNote(r.busy.title, [Self.whose(r)])
            }
            if !rest.isEmpty {
                line(Circle().strokeBorder(Color.faint, lineWidth: 1).frame(width: 7, height: 7), L("其他 \(rest.count) 个"), rest.reduce(0) { $0 + $1.tok })
                    .foregroundStyle(.secondary)
                    .floatNote(L("其他 \(rest.count) 个"), rest.map { "\($0.busy.title) · \(tokText($0.tok))" })
            }
        }
    }

    private static func whose(_ r: UsageNow.Row) -> String {
        ([SessionUse.shown(r.busy.project)].filter { !$0.isEmpty } + [FlowGraph.accountTitle(r.busy.account)]).joined(separator: " · ")
    }

    private func line(_ dot: some View, _ title: String, _ tok: Int) -> some View {
        HStack(spacing: 9) {
            dot
            Text(title).font(T.small).lineLimit(1)
            Spacer(minLength: 8)
            Text(tokText(tok)).font(T.num(12, .semibold)).foregroundStyle(tok > 0 ? Color.primary : Color.secondary)
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    private func idle(_ n: UsageNow) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(L("现在没有会话在干活")).font(T.small)
            Text(n.total > 0 ? L("这 60 分钟一共用了 \(tokText(n.total)) token。") : L("这 60 分钟没有用量。"))
                .font(T.meta).foregroundStyle(Color.faint)
        }
        .accessibilityElement(children: .combine)
    }
}

/// The last hour as one lit line over a soft fill: each whole minute's tokens, the busiest minute at the top. It does
/// not move by itself.
struct NowSpark: View, Equatable {
    let minutes: [Int]

    static func == (a: NowSpark, b: NowSpark) -> Bool { a.minutes == b.minutes }

    var body: some View {
        let blue = Color(nsColor: NSColor(hex: EdgeLight.blue))
        let peak = max(1, minutes.max() ?? 0)
        ZStack {
            SparkShape(values: minutes, peak: peak, closed: true)
                .fill(LinearGradient(colors: [blue.opacity(0.34), blue.opacity(0)], startPoint: .top, endPoint: .bottom))
            SparkShape(values: minutes, peak: peak, closed: false)
                .stroke(blue, style: StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round))
                .shadow(color: blue.opacity(0.85), radius: 4)
        }
        .accessibilityElement()
        .accessibilityLabel(L("最近 60 分钟每分钟的用量"))
        .accessibilityValue(L("用得最多的一分钟 \(tokText(minutes.max() ?? 0)) token"))
    }
}

/// The line through each minute's point; closed along the bottom for the fill.
private struct SparkShape: Shape {
    let values: [Int]
    let peak: Int
    let closed: Bool

    func path(in r: CGRect) -> Path {
        var p = Path()
        guard values.count > 1 else { return p }
        let dx = r.width / CGFloat(values.count - 1)
        func at(_ i: Int) -> CGPoint {
            CGPoint(x: r.minX + CGFloat(i) * dx, y: r.maxY - 2 - (r.height - 4) * CGFloat(values[i]) / CGFloat(peak))
        }
        p.move(to: at(0))
        for i in 1..<values.count { p.addLine(to: at(i)) }
        if closed {
            p.addLine(to: CGPoint(x: r.maxX, y: r.maxY))
            p.addLine(to: CGPoint(x: r.minX, y: r.maxY))
            p.closeSubpath()
        }
        return p
    }
}

/// The three small numbers beside the total: conversations that used any in the range, the time some AI was replying,
/// and the part read from the cache. How each is worked out is in the card that shows on hover.
struct UsageStats: View {
    let sl: UsageSlice

    var body: some View {
        HStack(alignment: .top, spacing: 20) {
            stat("\(sl.count)", L("个会话用过"),
                 [L("这个范围里用过 token 的会话个数；子任务算在它所属的会话里。")])
            stat(UsageNow.duration(minutes: sl.activeMinutes), L("有 AI 在回复"),
                 [L("至少有一个会话在回复的分钟数。同一份会话记录里两次回复隔不到 5 分钟，中间这几分钟也算；几个会话同时在回复只算一次。")])
            stat(sl.cacheShare.map { "\(Int(($0 * 100).rounded()))%" } ?? "—", L("走缓存"),
                 [L("读进对话的内容里，从缓存读的占几成：缓存复用 ÷（新读入 + 缓存复用）。AI 写出的不算在内。")])
        }
        .fixedSize()
    }

    private func stat(_ value: String, _ label: String, _ how: [String]) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(value).font(.system(size: 22, weight: .light).monospacedDigit()).lineLimit(1)
            Text(label).font(T.meta).foregroundStyle(.secondary).lineLimit(1)
        }
        .accessibilityElement(children: .combine)
        .floatNote(label, how)
    }
}
