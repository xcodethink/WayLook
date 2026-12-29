import SwiftUI

// MARK: - The Mac and each conversation's processes on the pages (ProcWatch.swift gathers them)

/// One line on the Now page: the Mac's CPU and memory as Activity Monitor counts them, and how much of it the
/// AI conversations' processes take.
struct MacUseStrip: View {
    var body: some View {
        if let mac = ProcWatch.shared.mac {
            HStack(alignment: .firstTextBaseline, spacing: 14) {
                Text(L("这台 Mac")).font(T.label).foregroundStyle(.secondaryInk)
                (Text(L("CPU ")).foregroundStyle(.secondaryInk) + Text(mac.cpu.map { "\(Int(($0 * 100).rounded()))%" } ?? "…").fontWeight(.semibold))
                    .monospacedDigit()
                    .help(L("占整台 Mac 算力的比例，最多 100%，跟「活动监视器」底部的「系统 + 用户」一样算。旁边 AI 的进程是各核加起来，一个核用满就算 100%。"))
                (Text(L("内存 ")).foregroundStyle(.secondaryInk) + Text(bytesText(mac.used)).fontWeight(.semibold)
                 + Text(L(" / \(bytesText(mac.total))")).foregroundStyle(.secondaryInk))
                    .monospacedDigit()
                    .help(L("跟「活动监视器」的「已使用内存」一样算：App 内存 + 联动内存 + 被压缩。"))
                Text(L("AI 对话开的进程 \(num(mac.aiCount)) 个，占 CPU \(coresText(mac.aiCpu))、内存 \(bytesText(mac.aiMemory))"))
                    .foregroundStyle(.secondaryInk).monospacedDigit().lineLimit(1)
                    .help(L("所有对话底下的进程加起来；一个核用满算 100%，跟「活动监视器」的进程列表一样。"))
            }
            .font(T.small)
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .combine)
        }
    }
}

/// At the top of the Now page while a conversation keeps starting processes: which one, and a way to stop it.
struct RunawayBanner: View {
    @Environment(AppModel.self) private var m
    @State private var stopping: LiveSession?

    var body: some View {
        let w = ProcWatch.shared
        let ringing = m.sessions.filter { w.alarms[$0.id] != nil }
        VStack(alignment: .leading, spacing: 8) {
            ForEach(ringing) { s in
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Image(systemName: "square.stack.3d.up.fill").foregroundStyle(Color.wait).accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(SessionUse.shown(m.card(for: s)?.project ?? s.repo) + " · " + (m.card(for: s)?.title ?? s.shownTitle)).fontWeight(.semibold)
                        Text(w.alarmText(for: s) ?? "")
                    }
                    .font(T.body).foregroundStyle(Color.wait).fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 8)
                    Button { m.show(session: s.id) } label: { Text(L("看看它开了什么")).roomy() }.buttonStyle(.link)
                    Button { stopping = s } label: { Text(L("让它停下…")).roomy() }
                }
            }
        }
        .sheet(item: $stopping) { StopSheet(s: $0) }
    }
}

/// The processes field in a conversation's inspector.
struct SessionProcsField: View {
    let s: LiveSession
    @State private var stopping: LiveSession?

    var body: some View {
        let w = ProcWatch.shared
        Field(L("它开的进程"), source: L("每 10 秒看一次")) {
            VStack(alignment: .leading, spacing: 6) {
                if let u = w.use[s.id] {
                    switch u.kind {
                    case .unseen:
                        Text(s.isCodex ? L("分不出：看板拿不到 Codex 对话的进程号，所以分不出它开了哪些进程。")
                                       : L("分不出：看板拿不到这个对话的进程，它可能已经关了。"))
                            .foregroundStyle(.secondaryInk)
                    case .shared(let others):
                        Text(L("分不出：它和另外 \(num(others.count)) 个对话在同一个程序里跑，下面这 \(num(u.count)) 个进程分不出是谁开的。"))
                            .foregroundStyle(Color.wait)
                    case .own:
                        Text(u.count == 0 ? L("现在没有开别的进程。") : L("\(num(u.count)) 个进程，占 CPU \(coresText(u.cpu))，内存 \(bytesText(u.memory))"))
                    }
                    if u.kind != .unseen {
                        ForEach(u.groups.prefix(8)) { g in
                            HStack(alignment: .firstTextBaseline, spacing: 8) {
                                (Text(g.name).font(.system(size: 12, design: .monospaced)) + Text(" ×\(num(g.count))").foregroundStyle(.secondaryInk))
                                    .lineLimit(1)
                                Text(g.purpose).font(T.small).foregroundStyle(.secondaryInk).lineLimit(1)
                                Spacer(minLength: 6)
                                Text(coresText(g.cpu) + " · " + bytesText(g.memory)).font(T.meta).foregroundStyle(.secondaryInk).monospacedDigit()
                            }
                        }
                        if u.groups.count > 8 { Text(L("还有 \(num(u.groups.count - 8)) 种")).font(T.meta).foregroundStyle(Color.faint) }
                    }
                    if let t = w.alarmText(for: s) {
                        Label(t, systemImage: "square.stack.3d.up.fill").font(T.small.weight(.medium)).foregroundStyle(Color.wait)
                        Button { stopping = s } label: { Text(L("让它停下…")).roomy() }
                    }
                } else {
                    Text(L("正在看…")).foregroundStyle(.secondaryInk)
                }
            }
        }
        .sheet(item: $stopping) { StopSheet(s: $0) }
    }
}

/// The confirmation before anything ends. Nothing is stopped until the user presses the button here.
struct StopSheet: View {
    let s: LiveSession
    @Environment(AppModel.self) private var m
    @Environment(\.dismiss) private var dismiss
    @State private var done: (stopped: Int, gone: Int)?

    var body: some View {
        let u = ProcWatch.shared.use[s.id]
        let targets = u.map { ProcOwner.stopTargets($0.owned, pid: $0.pid) } ?? []
        var byName: [String: Int] = [:]
        for t in targets { byName[t.name, default: 0] += 1 }
        let names = byName.sorted { ($0.value, $1.key) > ($1.value, $0.key) }
        return VStack(alignment: .leading, spacing: 14) {
            Text(L("让「\(m.card(for: s)?.title ?? s.shownTitle)」停下")).font(.system(size: 15, weight: .semibold)).fixedSize(horizontal: false, vertical: true)
            if let done {
                Text(L("结束了 \(num(done.stopped)) 个进程") + (done.gone > 0 ? L("；另外 \(num(done.gone)) 个在这之前已经自己退出了。") : L("。")))
                    .fixedSize(horizontal: false, vertical: true)
                Text(L("AI 要是再开，看板会接着提醒。")).font(T.small).foregroundStyle(.secondaryInk)
                HStack { Spacer(); Button(L("好")) { dismiss() }.keyboardShortcut(.defaultAction) }
            } else if targets.isEmpty {
                Text(L("现在没有它跑命令时开的进程可以结束。")).fixedSize(horizontal: false, vertical: true)
                HStack { Spacer(); Button(L("好")) { dismiss() }.keyboardShortcut(.defaultAction) }
            } else {
                Text(L("会结束这个对话跑命令时开的 \(num(targets.count)) 个进程。对话本身和它一直开着的工具不关。"))
                    .fixedSize(horizontal: false, vertical: true)
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(names.prefix(10), id: \.key) { n, c in
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            (Text(n).font(.system(size: 12, design: .monospaced)) + Text(" ×\(num(c))").foregroundStyle(.secondaryInk))
                            Text(ProcPurpose.of(n)).font(T.small).foregroundStyle(.secondaryInk)
                        }
                    }
                    if names.count > 10 { Text(L("还有 \(num(names.count - 10)) 种")).font(T.meta).foregroundStyle(Color.faint) }
                }
                Text(L("这是 10 秒内看到的；按下面的按钮时会再看一次，只结束那一刻还在它底下的。"))
                    .font(T.small).foregroundStyle(.secondaryInk).fixedSize(horizontal: false, vertical: true)
                HStack {
                    Spacer()
                    Button(L("取消")) { dismiss() }.keyboardShortcut(.cancelAction)
                    Button(role: .destructive) { done = ProcWatch.shared.stopCommands(of: s) } label: { Text(L("结束这些进程")) }
                }
            }
        }
        .padding(24).frame(width: 460)
    }
}
