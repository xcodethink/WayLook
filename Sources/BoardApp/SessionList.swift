import SwiftUI

// MARK: - Cards or a list in the middle; a wider inspector
//
// HIG (Toolbars, Finder's view switch): a segmented control in the toolbar picks how the same items are shown, the
// choice is remembered, and the View menu carries the same commands with ⌘1 / ⌘2. The list shows the facts a card
// shows that matter for scanning many sessions (where, what, how long, stage, in plan or not, what it does now);
// the rest is one click away in the inspector, exactly as from a card.

enum SessionLayout: String, CaseIterable, Identifiable {
    case cards, list
    static let key = "sessionLayout"
    var id: String { rawValue }
    var title: String { self == .cards ? L("卡片") : L("列表") }
    var symbol: String { self == .cards ? "square.grid.2x2" : "list.bullet" }
}

/// The view switch in the toolbar: icons, named for VoiceOver and the tooltip.
struct LayoutPicker: View {
    @AppStorage(SessionLayout.key) private var layout = SessionLayout.cards.rawValue
    var body: some View {
        Picker(L("显示方式"), selection: $layout) {
            ForEach(SessionLayout.allCases) { l in
                Label(l.title, systemImage: l.symbol).labelStyle(.iconOnly).tag(l.rawValue)
                    .accessibilityLabel(L("按\(l.title)显示"))
            }
        }
        .pickerStyle(.segmented).labelsHidden().fixedSize()
        .help(L("按卡片或列表显示会话（⌘1 / ⌘2）"))
    }
}

/// View menu: the same switch with Finder's shortcuts.
struct LayoutCommands: Commands {
    @AppStorage(SessionLayout.key) private var layout = SessionLayout.cards.rawValue
    var body: some Commands {
        CommandGroup(before: .toolbar) {
            Picker(L("会话显示方式"), selection: $layout) {
                Text(L("按卡片显示")).tag(SessionLayout.cards.rawValue).keyboardShortcut("1", modifiers: .command)
                Text(L("按列表显示")).tag(SessionLayout.list.rawValue).keyboardShortcut("2", modifiers: .command)
            }
            .pickerStyle(.inline)
            Divider()
        }
    }
}

/// Sessions as cards or as list rows, per the switch.
struct SessionCollection: View {
    let sessions: [LiveSession]
    @AppStorage(SessionLayout.key) private var layout = SessionLayout.cards.rawValue

    var body: some View {
        Group {
            if layout == SessionLayout.list.rawValue {
                SessionList(sessions: sessions)
            } else {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 380), spacing: 16, alignment: .top)], spacing: 16) {
                    ForEach(sessions) { s in
                        WorkCard(s: s).transition(.opacity.combined(with: .scale(scale: 0.98)))
                    }
                }
            }
        }
        .animation(Motion.move, value: sessions.map(\.id))
    }
}

/// One grouped panel, one row per session, hairlines between rows (System Settings' grouped list).
struct SessionList: View {
    let sessions: [LiveSession]
    var body: some View {
        VStack(spacing: 0) {
            ForEach(Array(sessions.enumerated()), id: \.element.id) { i, s in
                if i > 0 { Divider().padding(.leading, 40).padding(.trailing, 14) }
                SessionRow(s: s).transition(.opacity)
            }
        }
        .padding(.vertical, 6)
        .glassCard()
    }
}

/// A session as a row: where · what · how long, then stage · plan · type · where it runs, then what it does now.
struct SessionRow: View {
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
        let host = HostProbe.host(for: s)
        let lit = focus.hover == s.id
        let dim = focus.hover != nil && !lit

        HStack(alignment: .top, spacing: 10) {
            PulseDot(busy: s.busy).padding(.top, 1)
            VStack(alignment: .leading, spacing: 5) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text([SessionUse.shown(card?.project ?? s.repo), card?.channel].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " › "))
                        .font(.system(size: 12, weight: .semibold)).foregroundStyle(.secondary)
                        .lineLimit(1).truncationMode(.tail).frame(maxWidth: 220, alignment: .leading).fixedSize(horizontal: true, vertical: false)
                    Text(card?.title ?? s.shownTitle).font(.system(size: 13.5, weight: .semibold)).lineLimit(1).truncationMode(.tail)
                        .layoutPriority(1)
                    Spacer(minLength: 8)
                    if !drift.isEmpty {
                        Label("\(drift.count)", systemImage: "exclamationmark.triangle.fill")
                            .font(.system(size: 11, weight: .semibold)).foregroundStyle(Color.wait)
                            .help(drift.joined(separator: "\n"))
                            .accessibilityLabel(L("\(drift.count) 处偏离：") + drift.joined(separator: L("；")))
                    }
                    let clash = m.clashText(for: s)
                    if !clash.isEmpty {
                        Label("\(clash.count)", systemImage: "arrow.triangle.merge")
                            .font(.system(size: 11, weight: .semibold)).foregroundStyle(Color.wait)
                            .help(clash.joined(separator: "\n"))
                            .accessibilityLabel(L("同时在改：") + clash.joined(separator: L("；")))
                    }
                    ElapsedText(since: s.statusSince)
                        .font(T.num(long ? 15 : 12, long ? .semibold : .medium))
                        .foregroundStyle(long ? Color.wait : .secondary)
                        .fixedSize()
                }
                HStack(spacing: 14) {
                    if let steps = card?.steps, !steps.isEmpty {
                        let cur = card?.currentStep
                        HStack(spacing: 6) {
                            StageMeter(states: steps.map { $0.status ?? "todo" })
                            Text(L("第 \(cur?.index ?? steps.count)/\(steps.count) 步")).font(T.num(11, .medium)).foregroundStyle(.secondary).fixedSize()
                        }
                    } else if let p = s.progress {
                        HStack(spacing: 6) {
                            StageMeter(states: (1...p.total).map { $0 < p.index ? "done" : $0 == p.index ? "doing" : "todo" })
                            Text(L("第 \(p.index)/\(p.total) 项 · AI 自报")).font(T.num(11, .medium)).foregroundStyle(.secondary).fixedSize()
                        }
                    }
                    // What explain() takes is a name in Term.all, not words for the page: those names stay as they are.
                    if let c = card {
                        if let inPlan = c.plan?.inPlan {
                            if inPlan { Tag(text: L("计划内"), symbol: "checkmark.circle").explain("计划内") }  // not UI text: glossary key
                            else { Tag(text: L("计划外"), symbol: "exclamationmark.triangle.fill", tone: .wait).explain("计划外") }  // not UI text: glossary key
                        } else { Tag(text: L("计划未登记"), symbol: "questionmark.circle", tone: .tertiary).explain("计划未登记") }  // not UI text: glossary key
                        if let t = c.type { Tag(text: t, dot: c.workClass?.color).explain(c.workClass?.rawValue ?? "", fact: c.workClass.flatMap { $0.rawValue == t ? nil : L("这件事是「\(t)」") }) }
                    } else {
                        Tag(text: s.isCodex ? L("不登记任务卡") : L("没有任务卡"), symbol: "questionmark.circle", tone: .tertiary).explain("任务卡")  // not UI text: glossary key
                    }
                    Spacer(minLength: 6)
                    Label(host.app, systemImage: host.symbol)
                        .font(.system(size: 11)).foregroundStyle(Color.faint).lineLimit(1).fixedSize()
                        .help(L("在哪：") + host.text)
                }
                Group {
                    if s.busy {
                        HStack(spacing: 7) {
                            Spinner()
                            if let c = s.current {
                                (Text(c.verb).foregroundStyle(Color.faint) + Text(c.object.isEmpty ? "" : "  " + c.object).foregroundStyle(.secondary))
                                    .lineLimit(1).truncationMode(.tail)
                            } else {
                                Text(L("在想下一步")).foregroundStyle(.secondary)
                            }
                        }
                    } else {
                        (Text(L("停下前说：")).foregroundStyle(long ? Color.wait : Color.secondary) + Text(s.lastSaid ?? L("（没读到）")).foregroundStyle(.secondary))
                            .lineLimit(1).truncationMode(.tail)
                    }
                }
                .font(T.small)
            }
        }
        .padding(.vertical, 10).padding(.horizontal, 12)
        .background {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(selected ? Color.accentColor.opacity(0.2) : hover || lit ? Color.primary.opacity(0.05) : .clear)
        }
        .padding(.horizontal, 6)
        .opacity(dim ? 0.45 : 1)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.16), value: dim)
        .contentShape(Rectangle())
        .hovering { hover = $0; focus.point(s.id, $0) }
        .onTapGesture { withAnimation(.smooth) { m.selectedSession = selected ? nil : s.id } }
        .byKeyboard { withAnimation(.smooth) { m.selectedSession = selected ? nil : s.id } }
        .keyboardFocus { focus.point(s.id, $0) }
        .onDisappear { if hover { focus.gone(s.id) } }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
        .accessibilityHint(L("显示任务详情"))
    }
}

// MARK: - Inspector width: drag it wider, and it stays that wide next time

@MainActor enum InspectorWidth {
    nonisolated static let key = "inspectorWidth"
    static let min: CGFloat = 320, ideal: CGFloat = 380, max: CGFloat = 720

    /// The width last dragged to, within the allowed range.
    static var saved: CGFloat {
        let v = CGFloat(UserDefaults.standard.double(forKey: key))
        return v >= min && v <= max ? v : ideal
    }

    private static var pending: DispatchWorkItem?

    /// Called while the inspector's width changes; written once the drag has settled.
    static func note(_ w: CGFloat) {
        guard w >= min - 0.5, w <= max + 0.5 else { return }
        pending?.cancel()
        let item = DispatchWorkItem { UserDefaults.standard.set(Double(w.rounded()), forKey: key) }
        pending = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6, execute: item)
    }
}

// MARK: - Show / hide the details pane

/// The session shown last, so showing the details pane brings it back.
@Observable final class InspectorMemory {
    static let shared = InspectorMemory()
    var lastShown: String?
}

/// HIG (Sidebars / inspectors): a toolbar button at the trailing end shows and hides the inspector, as in Finder and
/// Xcode. Each page puts it last in its own toolbar: declared on the window it lands left of a centred control.
struct InspectorToggle: View {
    @Environment(AppModel.self) private var m

    /// What it opens: the session shown last if it is still on this page, else the one waiting longest, else one at work.
    private func candidate() -> String? {
        let pool: [LiveSession]
        if case .project(let id) = m.page ?? .now {
            pool = m.repos.first { $0.id == id }.map { r in m.sessions(in: r.name) } ?? []
        } else {
            pool = m.waitingSessions + m.busySessions
        }
        if let last = InspectorMemory.shared.lastShown, pool.contains(where: { $0.id == last }) { return last }
        return pool.first?.id
    }

    var body: some View {
        let open = m.sessions.contains { $0.id == m.selectedSession }
        let next = open ? nil : candidate()
        Button {
            withAnimation(.smooth) { m.selectedSession = open ? nil : next }
        } label: {
            Label(open ? L("收起右侧详情") : L("显示右侧详情"), systemImage: "sidebar.right")
        }
        .keyboardShortcut("i", modifiers: [.command, .option])
        .disabled(!open && next == nil)
        .help(open ? L("收起右侧详情（⌥⌘I）") : next == nil ? L("这里没有会话可以显示") : L("显示右侧详情（⌥⌘I）"))
    }
}
