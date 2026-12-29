import SwiftUI

// MARK: - Pointing at one conversation lights what belongs to it
//
// The Now, Structure and Plan pages share which conversation the pointer or the keyboard is on and which one is pinned
// (`SessionFocus`). Each page lights what belongs to that conversation there and lets the rest step back: on Now its card
// and the rows of the census list (TerminalCensus) that hold it; on Structure the blocks it wrote into and the plan item
// on its task card; on Plan the item it works on. Beside it floats a card that says what it is doing, its step, how many
// files it changed and what it waits for (`SessionFacts`). The Allowance page has its own map and focus (UsageFlow.swift).

@MainActor @Observable final class SessionFocus {
    static let shared = SessionFocus()
    /// LiveSession.id under the pointer or the keyboard.
    var hover: String?
    /// LiveSession.id pinned on the Structure page. Now pins by selecting a card, Plan by opening an item.
    var pinned: String?
    var active: String? { hover ?? pinned }

    @ObservationIgnored private var moves = 0
    /// Crossing the gap between two cards does not flash the page back to unlit: the light goes out only when nothing
    /// else has been pointed at 0.12 s later.
    func point(_ id: String, _ on: Bool) {
        moves += 1
        if on { hover = id; return }
        guard hover == id else { return }
        let at = moves
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) { [weak self] in
            guard let self, self.moves == at, self.hover == id else { return }
            self.hover = nil
        }
    }
    /// A view that held the conversation went away (it ended, or the page changed): its light goes at once.
    func gone(_ id: String) {
        if hover == id { hover = nil }
    }
    func pin(_ id: String) { pinned = pinned == id ? nil : id }
}

extension FlowLive {
    /// What the board knows now of an open conversation.
    @MainActor static func make(_ s: LiveSession, card c: TaskCard?) -> FlowLive {
        var l = FlowLive(busy: s.busy)
        if s.busy {
            l.doing = s.current.map { $0.path != nil || $0.object.isEmpty ? $0.text : $0.verb + " " + CommitZh.shared.text($0.object) }
        }
        if let st = c?.steps, !st.isEmpty {
            l.step = c?.currentStep.map { L("第 \($0.index)/\(st.count) 步：\($0.name)") } ?? L("全部完成")
        } else if let p = s.progress {
            l.step = L("第 \(p.index)/\(p.total) 项：\(p.label)")
        }
        let hourAgo = Date().addingTimeInterval(-3600)
        l.files = Set(s.wrote.filter { $0.time > hourAgo }.compactMap(\.path)).count
        l.asking = s.question?.text
        l.said = s.lastSaid.map { $0.count > 160 ? String($0.prefix(160)) + "…" : $0 }
        return l
    }
}

enum SessionFacts {
    /// The card beside a conversation. Each page adds after its lines what a click does there.
    @MainActor static func make(_ s: LiveSession, card c: TaskCard?) -> FlowFacts {
        make(FlowLive.make(s, card: c), title: c?.title ?? s.shownTitle, project: SessionUse.shown(c?.project ?? s.repo),
             account: s.isCodex ? nil : s.profile, plan: c?.plan, sid: s.sessionId)
    }

    static func make(_ l: FlowLive, title: String, project: String, account: String?, plan: TaskCard.Plan?, sid: String) -> FlowFacts {
        typealias Row = FlowFacts.Row
        var f = FlowFacts(title: title)
        f.rows.append(Row(label: L("在干什么"), value: l.busy ? (l.doing ?? L("在想下一步")) : l.asking != nil ? L("在等你回答") : L("停下来了")))
        if let st = l.step { f.rows.append(Row(label: L("做到"), value: st)) }
        f.rows.append(Row(label: L("最近一小时改过的文件"), value: L("\(l.files) 个")))
        f.rows.append(Row(label: L("项目"), value: project))
        if let a = account { f.rows.append(Row(label: L("账号"), value: FlowGraph.accountTitle(a))) }
        if let p = plan {
            if p.inPlan == true, let it = p.item, !it.isEmpty { f.rows.append(Row(label: L("计划"), value: L("条目 \(it)"))) }
            else if p.inPlan == false { f.rows.append(Row(label: L("计划"), value: L("计划外"))) }
        }
        if let q = l.asking { f.note = L("在等你：\(q)") }
        else if !l.busy, let said = l.said { f.note = L("停下前说的：\(said)") }
        f.open = sid
        return f
    }
}

/// What lights on each page for the conversation pointed at (a LiveSession.id).
enum SessionChain {
    /// A row of the census list (TerminalCensus) holds it: its app, environment, window and its own row.
    static func census(_ n: CensusNode, _ id: String) -> Bool { n.sessions.contains(id) }
    /// The blocks of the structure map it wrote into.
    static func blocks(_ cards: [LevelCard], _ id: String) -> Set<String> {
        Set(cards.filter { c in c.live.contains { $0.sid == id } }.map(\.id))
    }
    /// The plan item its task card names, when the card says the work is in the plan.
    static func item(_ c: TaskCard?) -> String? { c?.plan?.inPlan == false ? nil : c?.plan?.item.flatMap { $0.isEmpty ? nil : $0 } }
}

/// A conversation's line in the Structure page's running card. Pointing at it (or the keyboard on it) lights its chain
/// and floats its card; a click pins it, and the pinned card under the status cards opens it.
struct SessionPin: ViewModifier {
    let s: LiveSession
    @Environment(AppModel.self) private var m
    @State private var hover = false
    private let focus = SessionFocus.shared

    func body(content: Content) -> some View {
        let pinned = focus.pinned == s.id
        let f = SessionFacts.make(s, card: m.card(for: s))
        let shape = RoundedRectangle(cornerRadius: 8, style: .continuous)
        Button { focus.pin(s.id) } label: { content.contentShape(Rectangle()) }
            .buttonStyle(.plain)
            .background(shape.fill(Color.white.opacity(pinned ? 0.07 : hover ? 0.045 : 0)).padding(-5))
            .overlay(shape.strokeBorder(AP.blue.opacity(pinned ? 0.7 : 0)).padding(-5))
            .hovering { hover = $0; focus.point(s.id, $0) }
            .keyboardFocus { focus.point(s.id, $0) }
            .floatNote(f.title, pinned ? [] : f.lines + [L("点一下钉住，钉住后可以打开这个对话。")])
            .accessibilityAddTraits(pinned ? [.isButton, .isSelected] : .isButton)
            .onDisappear { if hover { focus.gone(s.id) } }
    }
}

/// Told when the keyboard focus comes onto this view and when it leaves, so the keyboard lights a chain the way the
/// pointer does. On a view that can take the focus (`byKeyboard`).
private struct KeyboardFocus: ViewModifier {
    let act: (Bool) -> Void
    @FocusState private var on: Bool
    func body(content: Content) -> some View { content.focused($on).onChange(of: on) { _, v in act(v) } }
}

extension View {
    func keyboardFocus(_ act: @escaping (Bool) -> Void) -> some View { modifier(KeyboardFocus(act: act)) }
}
