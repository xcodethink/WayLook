import SwiftUI
import AppKit

// MARK: - Send an instruction in one click
//
// The board never acts on its own: every instruction goes through the sheet below (what, scope, where to,
// what it usually costs, whether files change), and leaves only when the user presses 「Send」.
//
// What 「Send」 can really do:
//   · a conversation that is already open: nothing outside can put text into it. Copy, bring its window to the front,
//     the user pastes. Simulated typing is out: one window switch and the text lands somewhere else.
//   · VS Code, new tab: `code --open-url vscode://anthropic.claude-code/open?prompt=…` opens a tab and sends nothing,
//     also with a full-length instruction. Without a window number the link goes to the window in
//     front, which may be another project's; so it carries windowId of the project's window (CodeWindows.swift). Nothing is cut; the extension adds its own notice in English
//     (「Prompt from an external link… review it before you send it」), which stays: it is there to protect the user.
//     A VS Code may run on its own data folder (--user-data-dir), so the same folder has to be named here too.
//   · Claude desktop, new session: claude://code/new?folder=… picks the folder. With &q= the text is filled in too, but
//     the app then shows its warning about prompts that come from links, so the text is pasted.
//   · Terminal: a .command file opens a window in the project folder and starts claude with the instruction at once.

struct SendDraft: Identifiable {
    let id = UUID()
    var title: String
    var what: String
    var scope: String
    var size: String
    var writes: String
    var gives: String? = nil        // what comes back, for the instructions that end in a report
    var text: String
    var repoName: String
    var repoPath: String?           // nil: not a project folder the board knows; only existing sessions and copying
    var session: String? = nil      // LiveSession.id to preselect
    var key: String? = nil          // the finding this instruction is about, remembered as 「Sent to: …」
}

/// An instruction built in the page's language, its text built again in the language instructions are written in
/// (Lang.instructionCode) when the two differ. What the window says about the instruction stays in the page's
/// language; what is sent is whole in one language.
func instruction(_ make: () -> SendDraft) -> SendDraft {
    var d = make()
    if Lang.shared.instructionsDiffer { d.text = Lang.shared.writingInstructions(make).text }
    return d
}

/// The same for several at once: built twice from the same data, they come in the same order.
func instructions<T>(_ text: WritableKeyPath<T, String>, _ make: () -> [T]) -> [T] {
    var a = make()
    guard Lang.shared.instructionsDiffer else { return a }
    let b = Lang.shared.writingInstructions(make)
    for i in a.indices where i < b.count { a[i][keyPath: text] = b[i][keyPath: text] }
    return a
}

struct SentRecord: Codable { var at: Date; var to: String }

/// Reads the user's own history: what a session in this project usually takes.
struct UsualCost {
    let sessions: Int
    let middle: Int
    let today: Int
    let usualDay: Int

    static let need = 5

    /// The last 10 sessions of the project with at least 10 replies; nil under 5, so one odd session never passes for a habit.
    static func of(_ repo: String, _ snap: UsageSnapshot?, now: Date) -> UsualCost? {
        guard let snap else { return nil }
        let past = snap.sessions.filter { $0.project == repo && $0.replies >= 10 }
            .sorted { ($0.last ?? .distantPast) > ($1.last ?? .distantPast) }.prefix(10)
            .map { $0.days.values.reduce(0) { $0 + $1.total } }.sorted()
        guard past.count >= need else { return nil }
        func day(_ back: Int) -> Int {
            let k = UsageScanner.dayKey((Calendar.current.date(byAdding: .day, value: -back, to: now) ?? now).timeIntervalSince1970)
            return snap.sessions.reduce(0) { $0 + ($1.days[k]?.total ?? 0) }
        }
        return UsualCost(sessions: past.count, middle: past[past.count / 2], today: day(0), usualDay: (1...7).reduce(0) { $0 + day($1) } / 7)
    }
}

@Observable final class SendCenter {
    static let shared = SendCenter()
    var draft: SendDraft?
    private(set) var sent: [String: SentRecord] = [:]

    private static var file: String { Diag.cacheDir + "/sent.json" }

    private init() {
        if let d = FileManager.default.contents(atPath: Self.file), let x = try? JSONDecoder().decode([String: SentRecord].self, from: d) { sent = x }
    }

    func note(_ d: SendDraft, to: String) {
        guard let k = d.key else { return }
        sent[k] = SentRecord(at: Date(), to: to)
        try? FileManager.default.createDirectory(atPath: Diag.cacheDir, withIntermediateDirectories: true)
        if let x = try? JSONEncoder().encode(sent) { try? x.write(to: URL(fileURLWithPath: Self.file), options: .atomic) }
    }
}

// MARK: - Where an instruction can go

enum SendTarget: Hashable, Identifiable {
    case session(String)
    case vscode(env: String?, dir: String?)     // label and --user-data-dir of one running VS Code
    case desktop
    case terminal
    var id: Self { self }
}

enum SendRoute {
    static let code = "/Applications/Visual Studio Code.app/Contents/Resources/app/bin/code"
    static let desktopApp = "/Applications/Claude.app"
    static var hasCode: Bool { FileManager.default.isExecutableFile(atPath: code) }
    static var hasDesktop: Bool { FileManager.default.fileExists(atPath: desktopApp) }

    static func copy(_ s: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(s, forType: .string)
    }

    static func enc(_ s: String) -> String {
        s.addingPercentEncoding(withAllowedCharacters: CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")) ?? ""
    }

    /// The folder the session's VS Code window is open on: a Claude worktree sits in its repository's window.
    static func windowFolder(_ cwd: String) -> String {
        cwd.range(of: "/.claude/worktrees/").map { String(cwd[..<$0.lowerBound]) } ?? cwd
    }

    static func codeArgs(_ dir: String?, _ rest: [String]) -> [String] { (dir.map { ["--user-data-dir", $0] } ?? []) + rest }

    /// The app process a session runs inside (VS Code of that account, iTerm, the desktop app …).
    static func appPid(_ pid: Int32) -> Int32? {
        var p = HostProbe.ppid(pid) ?? 0
        for _ in 0..<16 where p > 1 {
            if let path = HostProbe.exePath(p), path.split(separator: "/").filter({ $0.hasSuffix(".app") }).count == 1 { return p }
            p = HostProbe.ppid(p) ?? 0
        }
        return nil
    }

    static func activate(_ pid: Int32?) -> Bool {
        guard let pid, let app = NSRunningApplication(processIdentifier: pid) else { return false }
        NSApp.yieldActivation(to: app)
        return app.activate(from: .current, options: [])
    }

    /// Runs the instruction's route. Always copies first, so a window that opens empty still has the text one ⌘V away.
    static func send(_ d: SendDraft, to t: SendTarget, session: LiveSession?, done: @escaping (String?) -> Void) {
        copy(d.text)
        let finish = { (e: String?) in DispatchQueue.main.async { done(e) } }
        switch t {
        case .session:
            guard let s = session else { return finish(L("这个会话已经关掉了。指令在剪贴板里，可以换一个地方发。")) }
            let h = HostProbe.host(for: s)
            if h.kind == .panel, h.app == "VS Code", hasCode {
                let (id, pid, cwd) = (s.sessionId, s.pid, s.cwd)
                DispatchQueue.global(qos: .userInitiated).async {
                    finish(EditorWindow.show(session: id, pid: pid, cwd: cwd).map { $0 + L("指令已经在剪贴板里，自己切过去粘贴就行。") })
                }
            } else {
                finish(activate(appPid(s.pid)) ? nil : L("没能跳到\(h.app)，指令已经在剪贴板里，自己切过去粘贴就行。"))
            }
        case .vscode(_, let dir):
            guard let path = d.repoPath else { return finish(L("不知道项目文件夹在哪，指令已经在剪贴板里。")) }
            // The link names the project's window and waits until that window is loaded (CodeWindows): a window opening
            // for the first time is not there yet, and the window in front may be another project's.
            DispatchQueue.global(qos: .userInitiated).async { finish(CodeWindows.newTab(prompt: d.text, path: path, dir: dir)) }
        case .desktop:
            guard let path = d.repoPath, let u = URL(string: "claude://code/new?folder=" + enc(path)) else { return finish(L("不知道项目文件夹在哪，指令已经在剪贴板里。")) }
            finish(NSWorkspace.shared.open(u) ? nil : L("Claude 桌面版没有打开，指令已经在剪贴板里。"))
        case .terminal:
            guard let path = d.repoPath else { return finish(L("不知道项目文件夹在哪，指令已经在剪贴板里。")) }
            do {
                let f = try terminalFile(path: path, text: d.text)
                finish(Shell.run("/usr/bin/open", ["-a", "Terminal", f]) == nil ? L("终端没有打开，指令已经在剪贴板里。") : nil)
            } catch { finish(L("启动文件写不出来，指令已经在剪贴板里。")) }
        }
    }

    /// Where the two files go.
    static let launchDir = Diag.cacheDir + "/send"
    /// The instruction travels in its own file, never inside the script, so nothing in it can be read as a command.
    /// Both files remove themselves when the window starts.
    static func terminalFile(path: String, text: String) throws -> String {
        let dir = launchDir
        let fm = FileManager.default
        try fm.createDirectory(atPath: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let id = UUID().uuidString.prefix(8)
        // The launch file's name is the Terminal window's first title, so it follows the app's language. It is
        // deleted once the window has opened.
        let txt = dir + "/\(id).txt", cmd = dir + "/" + L("看板指令-\(id).command")
        // Shown in the Terminal window when claude is missing; quoted for the shell, so no translation can break the script.
        let missing = L("这台电脑的终端里找不到 claude 命令")
        try text.write(toFile: txt, atomically: true, encoding: .utf8)
        try """
        #!/bin/zsh -l
        P="$(<\(quote(txt)))"
        /bin/rm -f \(quote(txt)) \(quote(cmd))
        cd \(quote(path)) || exit 1
        command -v claude >/dev/null || { echo \(quote(missing)); exit 1; }
        exec claude "$P"
        """.write(toFile: cmd, atomically: true, encoding: .utf8)
        try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: txt)
        try fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: cmd)
        return cmd
    }

    static func quote(_ s: String) -> String { "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'" }
}

// MARK: - The sheet

struct SendSheet: View {
    let d: SendDraft
    @Environment(AppModel.self) private var m
    @Environment(\.dismiss) private var dismiss
    @State private var target: SendTarget?
    @State private var showText = false
    @State private var busy = false
    @State private var copied = false
    @State private var problem: String?
    @State private var rooms: [SendRooms.Room]?         // the running VS Codes, this project's first; nil while they are read
    @State private var why = SendRooms.Why.unknown      // why the first one is first
    @State private var more = false                     // 「Somewhere else」 is open

    private var sessions: [LiveSession] {
        let here = m.sessions.filter { s in
            !s.isStale(at: m.tick) && (s.id == d.session || s.repo == d.repoName || m.card(for: s)?.project == d.repoName)
        }
        // The one to continue with first (SendPick): asked from it, same plan item, inside the plan, spoken to last.
        return SendPick.toContinue(here.map(talk), named: d.session, item: SendPick.item(ofKey: d.key)).prefix(4).compactMap { id in here.first { $0.id == id } }
    }

    private func talk(_ s: LiveSession) -> SendPick.Talk {
        let plan = m.card(for: s)?.plan
        return SendPick.Talk(id: s.id, repo: s.repo, item: plan?.item, inPlan: plan?.inPlan == true, busy: s.busy, asked: s.lastAskAt, since: s.statusSince, codex: s.isCodex)
    }

    /// Finds the VS Code this project belongs to (SendRooms). What the sessions show is gathered here: which VS Codes
    /// this project's conversations run in, and where the user spoke last (SendPick.rooms, which only breaks ties).
    /// The folders and the process list are read off the main thread. Once, when the sheet opens: the list does not
    /// move under the user's pointer.
    private func look() {
        guard let path = d.repoPath, SendRoute.hasCode else { rooms = []; return }
        var talks = Set<String>(), rank: [String: Int] = [:]
        for (i, s) in SendPick.rooms(m.sessions.map(talk), repo: d.repoName).compactMap({ id in m.sessions.first { $0.id == id } }).enumerated() {
            let h = HostProbe.host(for: s)
            guard h.app.hasPrefix("VS Code") else { continue }
            let k = CodeWindows.dataFolder(h.envPath)
            if rank[k] == nil { rank[k] = i }
            if !s.isStale(at: m.tick), s.repo == d.repoName || m.card(for: s)?.project == d.repoName { talks.insert(k) }
        }
        let last = SendRooms.chosen(path: path)
        DispatchQueue.global(qos: .userInitiated).async {
            let found = SendRooms.pick(SendRooms.read(path: path, running: SendRooms.running(), talks: talks, rank: rank, chosen: last))
            DispatchQueue.main.async { rooms = found.order; why = found.why }
        }
    }

    private func place(_ r: SendRooms.Room) -> SendTarget { .vscode(env: r.env, dir: r.dir) }
    private func isCode(_ t: SendTarget) -> Bool { if case .vscode = t { true } else { false } }

    /// What is listed straight away, and what waits under 「Somewhere else」: one VS Code,
    /// the one this project belongs to; all of them only when nothing says which.
    private var places: (main: [SendTarget], rest: [SendTarget]) {
        let talks: [SendTarget] = sessions.map { .session($0.id) }
        guard d.repoPath != nil else { return (talks, []) }
        let other: [SendTarget] = (SendRoute.hasDesktop ? [.desktop] : []) + [.terminal]
        guard SendRoute.hasCode else { return (talks + other, []) }
        guard let rooms else { return (talks, other) }
        if rooms.isEmpty { return (talks + [.vscode(env: nil, dir: nil)], other) }          // none is running: the plain one starts
        if why == .unknown { return (talks + rooms.map(place), other) }
        return (talks + [place(rooms[0])], rooms.dropFirst().map(place) + other)
    }

    private var chosen: SendTarget? {
        let p = places
        if let target, p.main.contains(target) || p.rest.contains(target) { return target }
        if let s = d.session, p.main.contains(.session(s)) { return .session(s) }
        // A conversation of this project that is open: continue there. A new one only when there is none.
        if let s = SendPick.defaultTalk(sessions.map(talk), named: d.session, item: SendPick.item(ofKey: d.key)) { return .session(s) }
        guard d.repoPath != nil, SendRoute.hasCode else { return p.main.first }
        guard let rooms else { return nil }                                 // still reading: nothing is chosen yet
        // Nothing says which VS Code this project belongs to: the user picks, the board does not guess.
        return rooms.isEmpty || why != .unknown ? p.main.first(where: isCode) : nil
    }

    private func foldTitle(_ rest: [SendTarget]) -> String {
        let n = rest.filter(isCode).count
        let parts = (n > 0 ? [L("另外 \(n) 个 VS Code")] : []) + (rest.contains(.desktop) ? [L("Claude 桌面版")] : []) + (rest.contains(.terminal) ? [L("终端")] : [])
        return L("换个地方（") + parts.joined(separator: L("、")) + L("）")
    }

    var body: some View {
        let t = chosen
        VStack(alignment: .leading, spacing: 0) {
            Text(d.title).font(.system(size: 17, weight: .semibold)).fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 24).padding(.top, 22).padding(.bottom, 14)
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    line(L("做什么")) { Text(d.what) }
                    if let g = d.gives { line(L("你会拿到")) { Text(g) } }
                    line(L("范围")) { Text(d.scope) }
                    line(L("发到哪")) {
                        let p = places
                        VStack(alignment: .leading, spacing: 6) {
                            if rooms == nil {
                                Text(L("正在看 \(d.repoName) 开在哪个 VS Code 里…")).font(T.small).foregroundStyle(.secondary)
                            } else if why == .unknown, p.main.filter(isCode).count > 1 {
                                Text(L("\(d.repoName) 还没在哪个 VS Code 里开过，看板不替你猜。选一个，下次就记得。")).font(T.small).foregroundStyle(Color.wait)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            ForEach(p.main) { x in option(x, on: x == t) }
                            if !p.rest.isEmpty {
                                DisclosureGroup(foldTitle(p.rest), isExpanded: Binding(get: { more || (t.map(p.rest.contains) ?? false) }, set: { more = $0 })) {
                                    VStack(spacing: 6) { ForEach(p.rest) { x in option(x, on: x == t) } }.font(T.body).padding(.top, 6)
                                }
                                .font(T.small)
                            }
                        }
                    }
                    line(L("大概花多少")) { cost }
                    line(L("会不会改文件")) { Text(d.writes) }
                    DisclosureGroup(L("指令全文（发出去的就是这段）"), isExpanded: $showText) {
                        Text(d.text).font(.system(size: 11.5, design: .monospaced)).textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading).padding(12)
                            .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 10)).padding(.top, 6)
                            .environment(\.layoutDirection, .leftToRight)   // the instruction is Chinese or English, whatever the page
                    }
                    .font(T.small)
                    if Lang.shared.instructionsDiffer {
                        Text(L("指令用英文发出：指令只有中文和英文两份，AI 读英文没有问题。上面那几行是按你的语言写的说明。"))
                            .font(T.small).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                }
                .font(T.body).padding(.horizontal, 24).padding(.bottom, 14)
            }
            .scrollBounceBehavior(.basedOnSize)
            Divider()
            HStack(spacing: 10) {
                Text(problem ?? L("点「\(label(t))」之前什么都不会发生")).font(T.small)
                    .foregroundStyle(problem == nil ? AnyShapeStyle(.secondary) : AnyShapeStyle(Color.wait)).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 12)
                Button(L("取消")) { dismiss() }.keyboardShortcut(.cancelAction)
                Button(copied ? L("已复制") : L("只复制")) { SendRoute.copy(d.text); copied = true }
                Button(busy ? L("正在打开…") : label(t)) { if let t { go(t) } }
                    .keyboardShortcut(.defaultAction).disabled(t == nil || busy)
            }
            .padding(.horizontal, 24).padding(.vertical, 14)
        }
        .frame(width: 620)
        .frame(minHeight: 420, maxHeight: 760)
        .onAppear { UsageStore.shared.start(); look() }
    }

    private func line<C: View>(_ k: String, @ViewBuilder _ v: () -> C) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 14) {
            Text(k).font(T.small).foregroundStyle(.secondary).frame(width: 84, alignment: .leading)
            v().fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func label(_ t: SendTarget?) -> String {
        switch t {
        case .session: return L("复制并跳过去")
        case .terminal: return L("发送并开始跑")
        case .desktop: return L("复制并打开")
        default: return L("发送")
        }
    }

    /// `on`: this one is chosen. How a new VS Code conversation arrives is written once, under the chosen one; the
    /// others say only what is known about this project there.
    private func describe(_ t: SendTarget, on: Bool = true) -> (String, String) {
        switch t {
        case .session(let id):
            guard let s = m.sessions.first(where: { $0.id == id }) else { return (L("会话已关掉"), "") }
            return (L("\(s.id == d.session ? L("这个会话") : L("正开着的会话"))：\(m.card(for: s)?.title ?? s.shownTitle)"),
                    L("\(HostProbe.host(for: s).text) · \(s.busy ? L("在干活，会排在它手上的事后面") : L("停着等你"))。把窗口调到前面，你点进对话框，按 ⌘V、回车。"))
        case .vscode(let env, let dir):
            let room = rooms?.first { $0.env == env && $0.dir == dir }
            let known = room.map { SendRooms.says($0, first: $0 == rooms?.first, why: why, project: d.repoName, now: m.tick) } ?? ""
            let how = L("在 \(d.repoName) 的窗口里新开一个 Claude 标签，指令已经填好，你看一眼按回车。VS Code 可能先问允不允许打开，再用英文提醒你「发送前先检查」，这是它自己的安全提示。")
            // Several are running: the one without a name of its own is told apart too.
            return (L("开新会话 · VS Code") + (env.map { L("（\($0)）") } ?? ((rooms?.count ?? 0) > 1 ? L("（默认环境）") : "")), known + (on ? how : ""))
        case .desktop: return (L("开新会话 · Claude 桌面版"), L("文件夹会选好 \(d.repoName)，你按 ⌘V、回车。"))
        case .terminal: return (L("开新会话 · 终端"), L("开一个终端窗口，马上开始跑，不再停下来等你按回车。用终端默认登录的账号。"))
        }
    }

    private func option(_ t: SendTarget, on: Bool) -> some View {
        let x = describe(t, on: on)
        return Button { target = t } label: {
            HStack(alignment: .firstTextBaseline, spacing: 9) {
                Image(systemName: on ? "largecircle.fill.circle" : "circle").foregroundStyle(on ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(.secondary))
                VStack(alignment: .leading, spacing: 2) {
                    Text(x.0).fontWeight(.medium).lineLimit(2)
                    if !x.1.isEmpty { Text(x.1).font(T.small).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 10).padding(.vertical, 8)
            .background(on ? Color.accentColor.opacity(0.12) : Color.primary.opacity(0.03), in: RoundedRectangle(cornerRadius: 9))
            .overlay(RoundedRectangle(cornerRadius: 9).stroke(on ? Color.accentColor.opacity(0.7) : Color.primary.opacity(0.1)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    @ViewBuilder private var cost: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(d.size)
            if let u = UsualCost.of(d.repoName, UsageStore.shared.snap, now: m.tick) {
                Text(L("\(d.repoName) 最近 \(u.sessions) 个会话，中间那个一共用了 \(tokText(u.middle)) token；这条做多久、花多少要看它查出什么。")).font(T.small).foregroundStyle(.secondary)
                Text(L("今天所有项目已用 \(tokText(u.today))，前 7 天平均每天 \(tokText(u.usualDay))。")).font(T.small).foregroundStyle(.secondary)
            } else {
                Text(UsageStore.shared.snap == nil ? L("用量记录还在读，读完这里会显示这个项目平时一个会话用多少。") : L("\(d.repoName) 的会话记录不到 \(UsualCost.need) 个，还说不出平时花多少。"))
                    .font(T.small).foregroundStyle(.secondary)
            }
        }
    }

    private func go(_ t: SendTarget) {
        busy = true; problem = nil
        let s: LiveSession? = if case .session(let id) = t { m.sessions.first { $0.id == id } } else { nil }
        SendRoute.send(d, to: t, session: s) { e in
            busy = false
            if let e { problem = e; Speak.say(e); return }
            // The VS Code the user sent this project's instruction to is the one offered next time (SendRooms).
            if case .vscode(_, let dir) = t, let path = d.repoPath { SendRooms.remember(path: path, dir: dir) }
            SendCenter.shared.note(d, to: s.map { m.card(for: $0)?.title ?? $0.title } ?? describe(t).0)
            dismiss()
        }
    }
}

// MARK: - Instructions for a conversation that is already running, next to its progress

enum SessionAsk {
    struct Suggestion: Identifiable { let id: String; let name: String; let why: String; var text: String }

    /// Worked out each time, not once: an instruction made after the language changed has to be in the new one.
    private static var tail: String { LA("\n\n（这段话由 WayLook 生成，我看过以后发给你的。）") }

    /// Offered because of what this session's state shows right now, most pressing first. The name and the reason are in
    /// the page's language, the text in the language instructions are written in.
    static func suggestions(_ s: LiveSession, _ m: AppModel) -> [Suggestion] { instructions(\.text) {
        let c = m.card(for: s)
        var out: [Suggestion] = []
        let wait = Int(s.waitingMinutes(at: m.tick))
        if !s.busy, wait > 15 {
            out.append(.init(id: "stopped", name: L("问它停在哪、要我定什么"), why: L("停了 \(wait) 分钟"),
                             text: LA("你停了 \(wait) 分钟。用三句话告诉我：做到哪了、为什么停、需要我决定什么（每个决定带上你的建议）。不需要我决定的事，直接接着做。") + tail))
        }
        if s.busy, let last = s.actions.last?.time, m.tick.timeIntervalSince(last) > 20 * 60 {
            let n = Int(m.tick.timeIntervalSince(last) / 60)
            out.append(.init(id: "quiet", name: L("问它卡在哪、还差什么"), why: L("\(n) 分钟没动静"),
                             text: LA("看板上你已经 \(n) 分钟没有新动作。先说清现在在等什么、卡在哪一步；同一个办法已经试过两次还不行，就停下来重新分析原因，不要再试第三次。") + tail))
        }
        for d in m.drifts(for: s) {
            switch d.kind {
            case .outOfScope:
                let f = d.file
                out.append(.init(id: "scope", name: L("让它说明为什么改 \(f)"), why: L("改到范围外"),
                                 text: LA("你改了任务卡范围外的文件 \(f)。先停下别的改动，说明：为什么要改它、影响谁、不改行不行。确实要改，就把任务卡的范围更新好再继续；不需要改，说明怎么撤回，等我确认。") + tail))
            case .offPlan:
                out.append(.init(id: "off", name: L("让它对照计划说清楚"), why: L("计划外"),
                                 text: LA("你现在做的事登记的是计划外。对照这个项目的计划告诉我：它跟计划里的哪一项最接近、现在不做会怎样、会不会挤掉计划里的事。说完等我决定继续、放进计划，还是先停下。") + tail))
            case .planItem, .cardBehind:
                out.append(.init(id: "card", name: L("让它更新任务卡"), why: L("任务卡对不上"),
                                 text: LA("看板提示：\(d.text)。请用 \(Diag.cardTool) 把任务卡更新成现在真实的情况（计划条目、步骤、验收标准、范围），再继续。") + tail))
            }
        }
        if c == nil, !s.isCodex {
            out.append(.init(id: "nocard", name: L("让它补登记任务卡"), why: L("没有登记"),
                             text: LA("你还没登记任务卡，我在看板上看不出你在做什么、是不是在计划内。请用 \(Diag.cardTool) 登记（格式看 board-card template），写清步骤、验收标准和改动范围，再继续。") + tail))
        }
        if let acc = c?.acceptance, let steps = c?.steps, !steps.isEmpty, acc.contains(where: { $0.done != true }),
           (c?.currentStep?.index ?? steps.count) == steps.count {
            let open = acc.filter { $0.done != true }.map { "- " + $0.text }.joined(separator: "\n")
            out.append(.init(id: "accept", name: L("按验收标准逐条自查"), why: L("到最后一步了"),
                             text: LA("做到最后一步了。下面这几条验收标准还没勾上，逐条自查：\n\(open)\n\n每条给出实际证据（命令输出、截图或文件位置），满足了再用 board-card check 勾上；不满足的如实说差什么，不要勾。") + tail))
        }
        return out
    } }

    static func step(_ i: Int, _ name: String, _ s: LiveSession, _ m: AppModel) -> SendDraft { instruction {
        let acc = (m.card(for: s)?.acceptance ?? []).map { "- " + $0.text }.joined(separator: "\n")
        let none = LA("（任务卡还没写验收标准，先补上。）")
        return draft(s, m, name: L("问第 \(i) 步的情况"), text: LA("""
        关于任务卡的第 \(i) 步「\(name)」：
        1. 现在做到什么程度，依据是什么（文件、命令输出或截图）；
        2. 还差什么，有没有卡住；
        3. 这一步做完，能满足下面哪几条验收标准。
        \(acc.isEmpty ? none : acc)
        """) + tail)
    } }

    static func draft(_ s: LiveSession, _ m: AppModel, name: String, text: String) -> SendDraft {
        let repo = repo(s, m)
        return SendDraft(title: name, what: L("给这个会话发一句话，让它先回答"), scope: m.card(for: s)?.title ?? s.shownTitle, size: L("小：一问一答，会话越长，每问一句带上的上文越多"),
                         writes: L("这句话本身不要求改文件"), text: text, repoName: repo?.name ?? m.card(for: s)?.project ?? s.repo, repoPath: repo?.path, session: s.id)
    }

    static func repo(_ s: LiveSession, _ m: AppModel) -> RepoState? {
        m.repos.first { $0.name == m.card(for: s)?.project } ?? m.repos.first { $0.name == s.repo }
    }
}

/// 「Send instruction」 beside a session's progress: what fits its state first, then the common ones.
struct SessionSendMenu: View {
    let s: LiveSession
    @Environment(AppModel.self) private var m

    var body: some View {
        let fit = SessionAsk.suggestions(s, m)
        Menu {
            if !fit.isEmpty {
                Section(L("按它现在的情况")) {
                    ForEach(fit) { x in Button(L("\(x.name)（\(x.why)）")) { SendCenter.shared.draft = SessionAsk.draft(s, m, name: x.name, text: x.text) } }
                }
            }
            if let r = SessionAsk.repo(s, m) {
                Section(L("常用 · 针对 \(r.name)")) { ArchCommandButtons(repo: r, node: nil, session: s.id) }
            }
        } label: {
            Label(L("发指令"), systemImage: "paperplane")
        }
        .menuStyle(.button).fixedSize()
        .help(L("给这个会话发一条写好的指令。先让你看全文和去处，点发送才走。"))
    }
}

/// The common instructions as menu items, each with the question it answers: the five first, the smaller ones folded.
/// `node` nil: the whole project.
struct ArchCommandButtons: View {
    let repo: RepoState
    let node: ArchNode?
    var session: String? = nil

    var body: some View {
        ForEach(ArchCommand.main) { item($0) }
        Menu(L("更多")) { ForEach(ArchCommand.more) { item($0) } }
    }

    private func item(_ c: ArchCommand) -> some View {
        Button { SendCenter.shared.draft = c.draft(repo: repo, node: node, session: session) } label: {
            Image(systemName: c.symbol)
            Text(c.title)
            Text(c.menuLine)
        }
    }
}

extension ArchCommand {
    func draft(repo: RepoState, node: ArchNode?, session: String? = nil) -> SendDraft { instruction {
        let g = ArchStore.shared.graphs[repo.id]
        let n = node ?? g?.rootNode
        let whole = n?.id.isEmpty ?? true
        let target = if let g, let n { CommandTarget(node: n, graph: g, repo: repo.name, plan: repo.planVersion) }
                     else { CommandTarget(project: repo.name, path: repo.path, plan: repo.planVersion) }
        return SendDraft(title: L("\(title)：\(whole ? repo.name : n!.name)"), what: what,
                         scope: whole ? L("整个 \(repo.name)") : L("「\(n!.name)」（\(n!.isFile ? n!.id : n!.id + "/**")）"),
                         size: n.map { Self.cost($0.files) } ?? L("还没分析过这个项目的代码，说不出要读多少文件"), writes: writes, gives: gives,
                         text: text(target), repoName: repo.name, repoPath: repo.path, session: session)
    } }
}
