import SwiftUI
import Darwin

// MARK: - Which app and which terminal a session runs in
//
// Claude Code's session file only says the entry point (claude-desktop / claude-vscode / the CLI). The rest comes
// from the process tree, read with the same kind of system call the board already uses to tell a live session
// from a dead one: walk up from the session's pid to the first ancestor that lives inside an .app bundle (VS Code,
// Claude, Terminal, iTerm2 …), and read the terminal device the session is attached to (ttys003). Process metadata
// only; nothing is read from the sessions themselves, no permission is asked for.

struct SessionHost: Equatable {
    enum Kind: Equatable { case panel, editorTerminal, terminal, desktop, codex }
    let app: String          // the app's name as the page shows it
    let place: String?       // the window's folder, or the terminal device
    let symbol: String
    let kind: Kind
    /// VS Code can run several environments, each with several terminals. One VS Code started with its own
    /// --user-data-dir is a separate environment (one per Claude account, say: <folder>/<name>/data …).
    var env: String? = nil       // the environment's name as shown; nil when the editor runs with its default data folder
    var envPath: String? = nil
    /// The extension host process: one per VS Code window, so two windows on folders with the same name stay apart.
    var window: String? = nil
    var folder: String? = nil    // the window's folder; a Claude worktree counts as the repository it belongs to
    var worktree: String? = nil  // 「feature-x」 when the session works in <repo>/.claude/worktrees/feature-x
    var tty: String? = nil

    var text: String { [app, env, place].compactMap { $0 }.joined(separator: " · ") }
}

enum HostProbe {
    // By session id (a process never changes its parents) and by the pages' language: the names are written in it,
    // so after a switch each session is looked up once more rather than keeping the old language's names.
    private static var cache: [String: SessionHost] = [:]

    static func host(for s: LiveSession) -> SessionHost {
        let key = s.id + "|" + Lang.shared.code
        if let h = cache[key] { return h }
        let h = probe(pid: s.pid, entry: s.entry, cwd: s.cwd, codex: s.isCodex)
        cache[key] = h
        return h
    }

    static func probe(pid: Int32, entry: String, cwd: String, codex: Bool) -> SessionHost {
        if codex { return SessionHost(app: "Codex", place: nil, symbol: "chevron.left.forwardslash.chevron.right", kind: .codex) }
        let (folder, worktree) = splitWorktree(cwd)
        var app: String?
        var helper: Int32?              // first ancestor inside the bundle: VS Code's extension host or pty host
        var main: Int32?                // the app's own process (one .app in its path): holds --user-data-dir
        var p = ppid(pid) ?? 0          // from the parent: the claude binary itself may sit inside an app bundle
        for _ in 0..<16 {
            guard p > 1 else { break }
            if let path = exePath(p), let a = appName(path) {
                if app == nil { app = a; helper = p }
                if path.split(separator: "/").filter({ $0.hasSuffix(".app") }).count == 1 { main = p; break }
            } else if app != nil { break }
            guard let up = ppid(p), up != p else { break }
            p = up
        }
        let tty = ttyName(pid)
        let (env, envPath) = main.map { environment(args($0)) } ?? (nil, nil)
        switch entry {
        case "claude-desktop":
            return SessionHost(app: L("Claude 桌面版"), place: nil, symbol: "desktopcomputer", kind: .desktop)
        case "claude-vscode":
            // The extension's chat panel lives in the VS Code window opened on this folder.
            return SessionHost(app: display(app ?? "Visual Studio Code"), place: folder.map { $0 + L(" 窗口") }, symbol: "chevron.left.forwardslash.chevron.right",
                               kind: .panel, env: env, envPath: envPath, window: helper.map { "exthost:\($0)" }, folder: folder, worktree: worktree, tty: tty)
        default:
            let name = app.map(display) ?? L("终端")
            let inEditor = ["VS Code", "Cursor", "Windsurf", "Zed"].contains(name)
            return SessionHost(app: inEditor ? name + L(" 内置终端") : name,
                               place: inEditor ? [folder.map { $0 + L(" 窗口") }, tty].compactMap { $0 }.joined(separator: " · ") : tty,
                               symbol: "terminal", kind: inEditor ? .editorTerminal : .terminal,
                               env: inEditor ? env : nil, envPath: inEditor ? envPath : nil, folder: folder, worktree: worktree, tty: tty)
        }
    }

    /// 「/…/my-app/.claude/worktrees/feature-x」 → (my-app, feature-x): a worktree session sits in its repository's window.
    static func splitWorktree(_ cwd: String) -> (String?, String?) {
        guard !cwd.isEmpty else { return (nil, nil) }
        if let r = cwd.range(of: "/.claude/worktrees/") {
            let repo = (String(cwd[..<r.lowerBound]) as NSString).lastPathComponent
            let wt = String(cwd[r.upperBound...]).split(separator: "/").first.map(String.init)
            return (repo, wt)
        }
        return ((cwd as NSString).lastPathComponent, nil)
    }

    /// --user-data-dir=<folder>/<name>/data → the environment, shown by that name. No flag: the default environment (nil).
    static func environment(_ argv: [String]) -> (String?, String?) {
        var dir: String?
        for (i, a) in argv.enumerated() {
            if a.hasPrefix("--user-data-dir=") { dir = String(a.dropFirst("--user-data-dir=".count)) }
            else if a == "--user-data-dir", i + 1 < argv.count { dir = argv[i + 1] }
        }
        guard let dir, !dir.isEmpty else { return (nil, nil) }
        let parts = dir.split(separator: "/").map(String.init)
        // Only shown: what is remembered for a project is the data folder (SendRooms), never this name.
        let full = (dir as NSString).expandingTildeInPath
        if let root = Paths.profiles, full.hasPrefix(root + "/"), let name = full.dropFirst(root.count + 1).split(separator: "/").first {
            return (L("环境 ") + name, dir)
        }
        let last = parts.last ?? dir
        let name = ["vscode-data", "data", "user-data", "User"].contains(last) && parts.count > 1 ? parts[parts.count - 2] : last
        return (L("环境 ") + name, dir)
    }

    /// The process's command line (KERN_PROCARGS2). The kernel hands back the environment right after the arguments;
    /// parsing stops at argc, so environment variables (which can hold keys) are never turned into strings.
    static func args(_ pid: Int32) -> [String] {
        var mib: [Int32] = [CTL_KERN, KERN_PROCARGS2, pid]
        var size = 0
        guard sysctl(&mib, 3, nil, &size, nil, 0) == 0, size > 8 else { return [] }
        var buf = [UInt8](repeating: 0, count: size)
        guard sysctl(&mib, 3, &buf, &size, nil, 0) == 0, size > 8 else { return [] }
        defer { for i in buf.indices { buf[i] = 0 } }
        let argc = Int(buf.withUnsafeBytes { $0.load(as: Int32.self) })
        var i = 4
        while i < size && buf[i] != 0 { i += 1 }    // the executable path
        while i < size && buf[i] == 0 { i += 1 }    // padding
        var out: [String] = []
        while out.count < argc && i < size {
            let start = i
            while i < size && buf[i] != 0 { i += 1 }
            out.append(String(decoding: buf[start..<i], as: UTF8.self))
            i += 1
        }
        return out
    }

    /// 「Visual Studio Code」 → 「VS Code」, 「Terminal」 → its name in the page's language; others keep their bundle name.
    static func display(_ bundle: String) -> String {
        switch bundle {
        case "Visual Studio Code", "Code": return "VS Code"
        case "Terminal": return L("终端")
        case "iTerm", "iTerm2": return "iTerm2"
        case "Claude": return L("Claude 桌面版")
        default: return bundle
        }
    }

    /// The outermost .app in an executable path: …/Visual Studio Code.app/…/Code Helper (Plugin).app/… → Visual Studio Code.
    static func appName(_ path: String) -> String? {
        for part in path.split(separator: "/") where part.hasSuffix(".app") { return String(part.dropLast(4)) }
        return nil
    }

    static func ppid(_ pid: Int32) -> Int32? {
        var kp = kinfo_proc()
        var size = MemoryLayout<kinfo_proc>.stride
        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, pid]
        guard sysctl(&mib, u_int(mib.count), &kp, &size, nil, 0) == 0, size > 0 else { return nil }
        return kp.kp_eproc.e_ppid
    }

    static func ttyName(_ pid: Int32) -> String? {
        var kp = kinfo_proc()
        var size = MemoryLayout<kinfo_proc>.stride
        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, pid]
        guard sysctl(&mib, u_int(mib.count), &kp, &size, nil, 0) == 0, size > 0 else { return nil }
        let dev = kp.kp_eproc.e_tdev
        guard dev != -1, let name = devname(dev, S_IFCHR) else { return nil }   // -1: no controlling terminal
        let s = String(cString: name)
        return s.hasPrefix("tty") ? s : nil
    }

    static func exePath(_ pid: Int32) -> String? {
        var buf = [CChar](repeating: 0, count: 4096)
        let n = proc_pidpath(pid, &buf, UInt32(buf.count))
        return n > 0 ? String(cString: buf) : nil
    }
}

/// The where row: the app and the window or terminal tab, plus the account.
struct HostLine: View {
    let s: LiveSession
    var body: some View {
        let h = HostProbe.host(for: s)
        // VS Code and the desktop app label each conversation tab with the session's name: that finds the tab.
        let tabbed = s.entry == "claude-vscode" || s.entry == "claude-desktop"
        let name = s.title.trimmingCharacters(in: .whitespaces)
        let tab = tabbed && !name.isEmpty && name != SessionFile.unnamed ? L("标签「") + (name.count > 14 ? String(name.prefix(13)) + "…" : name) + L("」") : nil
        let account = s.isCodex ? nil : (s.profile == "default" ? L("默认账号") : L("账号 ") + s.profile)
        let envNote = h.envPath.map { L("（") + $0 + L("）") } ?? ""
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text(L("在哪")).font(T.label).foregroundStyle(.secondaryInk)
            Image(systemName: h.symbol).font(.system(size: 10)).foregroundStyle(.secondaryInk)
            // Wraps rather than cuts: cut in the middle, the board's own words (window, environment, tab) go first.
            Text([h.text, h.worktree.map { L("工作副本 ") + $0 }, tab, account].compactMap { $0 }.joined(separator: " · ")).font(T.meta).foregroundStyle(.secondaryInk)
                .lineLimit(3).truncationMode(.middle).fixedSize(horizontal: false, vertical: true)
        }
        .help(s.isCodex ? L("Codex 的会话") : L("按会话进程往上找到的应用；VS Code 的环境按它启动时用的数据目录区分\(envNote)；VS Code 和桌面版的标签上写的是会话名「\(name)」；终端按它挂着的终端设备（tty）区分标签。账号是 Claude Code 的配置目录。"))
        .accessibilityElement(children: .combine)
    }
}
