import SwiftUI
import Darwin

// MARK: - Jump to the VS Code window a conversation lives in
//
// Asking macOS to open a folder with VS Code goes to the VS Code running on the default data folder. With a VS Code
// started on its own data folder (--user-data-dir), the conversation's window would not come forward that way. The
// folder the AI last cd'd into is also not the folder its window is open on.
//
// The way there, each step read from the running system:
//  - which VS Code: --user-data-dir of the app process above the session (HostProbe);
//  - which window: VS Code numbers its windows, and the window's extension host keeps its log files open under
//    …/logs/<start time>/window<N>/. A link carrying windowId=N goes to that window only;
//  - which tab: vscode://anthropic.claude-code/open?session=<id> brings an open conversation's tab forward.
//
// VS Code asks before it hands a link to an extension, inside the target window, and only comes forward once the user
// agrees. So the window is brought forward first; otherwise the question would wait unseen behind other windows. The
// board does not answer or switch off that question: the user can tick VS Code's don't-ask-again box for this
// extension, once per environment.

enum EditorWindow {
    /// …/logs/<yyyymmddThhmmss>/window2/exthost/exthost.log → 2
    static func number(inPath p: String) -> Int? {
        guard let r = p.range(of: #"/logs/\d{8}T\d{6}/window\d+/"#, options: .regularExpression) else { return nil }
        return Int(p[r].dropLast().split(separator: "/").last?.dropFirst("window".count) ?? "")
    }

    /// The window an extension host serves, from the names of the files it has open. The files are not read.
    static func number(ofHost pid: Int32) -> Int? {
        let one = MemoryLayout<proc_fdinfo>.stride
        let need = proc_pidinfo(pid, PROC_PIDLISTFDS, 0, nil, 0)
        guard need > 0 else { return nil }
        var fds = [proc_fdinfo](repeating: proc_fdinfo(), count: Int(need) / one + 32)
        let got = proc_pidinfo(pid, PROC_PIDLISTFDS, 0, &fds, Int32(fds.count * one))
        guard got > 0 else { return nil }
        for fd in fds.prefix(Int(got) / one) where fd.proc_fdtype == UInt32(PROX_FDTYPE_VNODE) {
            var v = vnode_fdinfowithpath()
            let size = Int32(MemoryLayout<vnode_fdinfowithpath>.size)
            guard proc_pidfdinfo(pid, fd.proc_fd, PROC_PIDFDVNODEPATHINFO, &v, size) == size else { continue }
            let path = withUnsafeBytes(of: &v.pvip.vip_path) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
            if let n = number(inPath: path) { return n }
        }
        return nil
    }

    static func link(session: String, window: Int) -> String {
        "vscode://anthropic.claude-code/open?session=" + SendRoute.enc(session) + "&windowId=\(window)"
    }

    /// Read each time it is shown, so it follows the language chosen now.
    static var asks: String { L("VS Code 如果问「是否允许 Claude Code 扩展打开此 URI」，勾上「不再向我询问此扩展」再点打开，以后就直接跳到标签。") }

    /// nil when it worked, otherwise what to tell the user. Runs off the main thread: a `code` call is slow.
    static func show(session id: String, pid: Int32, cwd: String) -> String? {
        // Asked again on every click: a conversation that was reopened sits in another process, window or environment.
        let h = HostProbe.probe(pid: pid, entry: "claude-vscode", cwd: cwd, codex: false)
        guard HostProbe.exePath(pid) != nil else { return L("这个会话已经关掉了。") }
        guard h.app == "VS Code", SendRoute.hasCode else { return L("没找到它所在的 VS Code。") }
        guard Shell.run(SendRoute.code, SendRoute.codeArgs(h.envPath, [SendRoute.windowFolder(cwd)])) != nil else { return L("VS Code 没有回应，再点一次试试。") }
        // Without a window number no link is sent: it would go to whichever window is in front, and could open the
        // conversation a second time there.
        guard let host = h.window.flatMap({ Int32($0.dropFirst("exthost:".count)) }), let n = number(ofHost: host),
              Shell.run(SendRoute.code, SendRoute.codeArgs(h.envPath, ["--open-url", link(session: id, window: n)])) != nil
        else { return L("窗口已经调到前面，但没能跳到标签。") }
        return nil
    }

    /// The data folder of the VS Code to use for a project: the one its conversations run in, else the one used last.
    static func environment(for repo: String, _ sessions: [LiveSession]) -> String? {
        sessions.filter { $0.entry == "claude-vscode" }
            .sorted { ($0.repo == repo ? 0 : 1, $1.statusSince) < ($1.repo == repo ? 0 : 1, $0.statusSince) }
            .lazy.map { HostProbe.probe(pid: $0.pid, entry: $0.entry, cwd: $0.cwd, codex: false) }
            .first { $0.app == "VS Code" }?.envPath
    }
}

/// The button at the bottom of the right-hand detail.
struct ShowSessionButton: View {
    let s: LiveSession
    @State private var busy = false
    @State private var problem: String?
    @State private var hint = false

    var body: some View {
        let inCode = s.entry == "claude-vscode" && SendRoute.hasCode
        HStack(spacing: 8) {
            if let problem { Text(problem).font(T.meta).foregroundStyle(Color.wait).fixedSize(horizontal: false, vertical: true) }
            // Said before the first jump into a VS Code, not after: afterwards the board is behind VS Code and nobody reads it.
            else if hint || (inCode && !UserDefaults.standard.bool(forKey: "jumpHint." + (HostProbe.host(for: s).envPath ?? "default"))) {
                Text(EditorWindow.asks).font(T.meta).foregroundStyle(.secondaryInk).fixedSize(horizontal: false, vertical: true)
            }
            // Not in VS Code: the app it runs in comes to the front, as the menu bar panel does it. Codex cannot be
            // reached from outside.
            if s.isCodex { Text(L("看板跳不到 Codex 里的对话，要自己切过去")).font(T.meta).foregroundStyle(.secondaryInk) }
            Button(inCode ? (busy ? L("正在跳转…") : L("跳到这个对话")) : s.isCodex ? L("在访达中显示") : (busy ? L("正在打开…") : L("打开对话"))) {
                if inCode { jump() } else if s.isCodex { reveal() } else { bring() }
            }
                .disabled(busy)
                .keyboardShortcut(.return, modifiers: .command)      // the button is the last thing in the details: ⌘↩ from anywhere in them
                .help(inCode ? L("跳到这个对话所在的 VS Code 窗口和标签（⌘↩）。") + EditorWindow.asks : s.isCodex ? L("在访达里打开它的工作文件夹") : L("把它所在的应用（\(s.entryText)）调到前面（⌘↩）"))
        }
        .onChange(of: s.id) { problem = nil; hint = false }
    }

    private func bring() {
        busy = true; problem = nil
        BarJump.open(s) { e in busy = false; problem = e; if let e { Speak.say(e) } }
    }

    private func reveal() { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: s.liveCwd ?? s.cwd)]) }

    private func jump() {
        busy = true; problem = nil
        let (id, pid, cwd) = (s.sessionId, s.pid, s.cwd)
        // Said once per VS Code environment, at the moment the question can appear.
        let key = "jumpHint." + (HostProbe.host(for: s).envPath ?? "default")
        DispatchQueue.global(qos: .userInitiated).async {
            let e = EditorWindow.show(session: id, pid: pid, cwd: cwd)
            DispatchQueue.main.async {
                busy = false; problem = e
                if let e { Speak.say(e) }
                if e == nil, !UserDefaults.standard.bool(forKey: key) { hint = true; UserDefaults.standard.set(true, forKey: key) }
            }
        }
    }
}
