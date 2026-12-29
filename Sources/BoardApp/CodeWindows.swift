import Foundation
import Darwin

// MARK: - Which VS Code window is open on a project
//
// A link without a window number goes to whichever VS Code window is in front. A project's window that opens for the
// first time may not be there yet after a fixed wait: the instruction would land in another project's window, the
// conversation would run in that project's folder, and the project's own window would stay empty.
//
// So the link carries the number of the project's window (the windowId the jump to a conversation already uses), and it
// is sent only once that window is known and its extensions are running. When the window cannot be told apart, nothing
// is sent: the instruction is on the clipboard and the user is told. Not arriving is better than arriving in another
// project.
//
// How the window is found:
//  - VS Code keeps one folder of logs per start, <data>/logs/<start time>/, with window<N>/ inside for every window it
//    opened since. Every `code …` call leaves a folder too, without windows: the newest one that has windows is the
//    running VS Code's.
//  - window<N>/exthost/exthost.log gets, at each start of that window's extension host, the lines
//    「Extension host with pid P started」 and 「Skipping acquiring lock for <data>/User/workspaceStorage/<id>.」
//    (and 「… pid P exiting」 when one ends, which on a reload is written after the next one's start);
//  - <data>/User/workspaceStorage/<id>/workspace.json holds the folder, as a full path;
//  - the window is open now when process P is running and has a file open under that window<N>/ (a closed window's
//    log stays behind, and a process number can be given out again).
//
// `code --status` is not used: once two windows are open its 「Folder (name)」 lines are not printed under their
// 「Window (title)」 (all windows first, then folders as they finish), so it can name the other project's window.

enum CodeWindows {
    enum Match: Equatable {
        case found(Int)
        case none
        case twice                  // two open windows claim this folder: should not happen, and then nothing is sent
    }

    /// What one window's own log says, and whether that window is open now.
    struct Seen { let number: Int; let folder: String?; let open: Bool }

    /// The path the system itself uses (what an open file's path looks like). A path that does not exist stays as given.
    static func real(_ p: String) -> String {
        guard let r = realpath(p, nil) else { return p }
        defer { free(r) }
        return String(cString: r)
    }

    /// VS Code's data folder: the environment's (--user-data-dir), or the default one.
    static func dataFolder(_ dir: String?) -> String { real(dir ?? NSHomeDirectory() + "/Library/Application Support/Code") }

    static func number(ofWindowFolder name: String) -> Int? { name.hasPrefix("window") ? Int(name.dropFirst("window".count)) : nil }

    /// The running VS Code's log folder: the newest one with window folders in it.
    static func batch(in data: String) -> String? {
        let logs = data + "/logs", fm = FileManager.default
        for b in ((try? fm.contentsOfDirectory(atPath: logs)) ?? []).sorted(by: >)
        where ((try? fm.contentsOfDirectory(atPath: logs + "/" + b)) ?? []).contains(where: { number(ofWindowFolder: $0) != nil }) {
            return logs + "/" + b
        }
        return nil
    }

    private static func tail(_ path: String) -> String? {
        let most: UInt64 = 4 << 20
        guard let h = FileHandle(forReadingAtPath: path) else { return nil }
        defer { try? h.close() }
        let size = (try? h.seekToEnd()) ?? 0
        try? h.seek(toOffset: size > most ? size - most : 0)
        guard let d = try? h.readToEnd() else { return nil }
        return String(decoding: d, as: UTF8.self)
    }

    static func folder(ofStorage id: String, data: String) -> String? {
        guard let d = FileManager.default.contents(atPath: data + "/User/workspaceStorage/" + id + "/workspace.json"),
              let j = try? JSONSerialization.jsonObject(with: d) as? [String: Any],
              let f = j["folder"] as? String, let u = URL(string: f), u.isFileURL else { return nil }
        return real(u.path)
    }

    /// The extension host that wrote last into this log, and the folder it serves. Only what it wrote itself counts: a
    /// window that reloads, or opens another folder, starts a new extension host in the same log.
    static func host(log: String, data: String) -> (pid: Int32?, folder: String?) {
        // The log also says 「Extension host with pid P exiting」, and on a reload the old one's exit comes after the new
        // one's start: only 「started」 lines count, and the last of them.
        guard let text = tail(log), let re = try? NSRegularExpression(pattern: #"Extension host with pid (\d+) started"#),
              let m = re.matches(in: text, range: NSRange(text.startIndex..., in: text)).last,
              let whole = Range(m.range, in: text), let num = Range(m.range(at: 1), in: text) else { return (nil, nil) }
        let part = text[whole.upperBound...]
        let pid = Int32(text[num])
        guard let r = part.range(of: #"/User/workspaceStorage/[0-9a-f]{32}"#, options: .regularExpression) else { return (pid, nil) }
        return (pid, folder(ofStorage: String(part[r].suffix(32)), data: data))
    }

    /// Process `pid` is running and has a file open under `dir`. The files are not read.
    static func serves(_ pid: Int32, _ dir: String) -> Bool {
        let one = MemoryLayout<proc_fdinfo>.stride
        let need = proc_pidinfo(pid, PROC_PIDLISTFDS, 0, nil, 0)
        guard need > 0 else { return false }
        var fds = [proc_fdinfo](repeating: proc_fdinfo(), count: Int(need) / one + 32)
        let got = proc_pidinfo(pid, PROC_PIDLISTFDS, 0, &fds, Int32(fds.count * one))
        guard got > 0 else { return false }
        for fd in fds.prefix(Int(got) / one) where fd.proc_fdtype == UInt32(PROX_FDTYPE_VNODE) {
            var v = vnode_fdinfowithpath()
            let size = Int32(MemoryLayout<vnode_fdinfowithpath>.size)
            guard proc_pidfdinfo(pid, fd.proc_fd, PROC_PIDFDVNODEPATHINFO, &v, size) == size else { continue }
            let path = withUnsafeBytes(of: &v.pvip.vip_path) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
            if path.hasPrefix(dir) { return true }
        }
        return false
    }

    static func windows(dir: String?) -> [Seen] {
        let data = dataFolder(dir)
        guard let b = batch(in: data) else { return [] }
        var out: [Seen] = []
        for name in (try? FileManager.default.contentsOfDirectory(atPath: b)) ?? [] {
            guard let n = number(ofWindowFolder: name) else { continue }
            let w = b + "/" + name + "/"
            let (pid, folder) = host(log: w + "exthost/exthost.log", data: data)
            out.append(Seen(number: n, folder: folder, open: pid.map { serves($0, w) } ?? false))
        }
        return out.sorted { $0.number < $1.number }
    }

    static func match(path: String, in wins: [Seen]) -> Match {
        let want = real(path)
        let hit = wins.filter { $0.open && $0.folder?.caseInsensitiveCompare(want) == .orderedSame }
        return hit.count > 1 ? .twice : hit.first.map { .found($0.number) } ?? .none
    }

    /// Looks again, for up to 30 seconds, until the project's window is open with its extensions running. Blocks: not
    /// for the main thread.
    static func wait(path: String, dir: String?) -> Match {
        let end = Date().addingTimeInterval(30)
        while true {
            let m = match(path: path, in: windows(dir: dir))
            if m != .none || Date() >= end { return m }
            Thread.sleep(forTimeInterval: 0.25)
        }
    }

    /// The link that opens a new conversation with the instruction filled in, in that window and no other.
    static func link(prompt: String, window: Int) -> String {
        "vscode://anthropic.claude-code/open?prompt=" + SendRoute.enc(prompt) + "&windowId=\(window)"
    }

    /// Opens the project's window, finds its number and sends the link there. nil when it went out, otherwise what to tell
    /// the user. Does not touch the clipboard.
    static func newTab(prompt: String, path: String, dir: String?) -> String? {
        let code = SendRoute.code
        let name = (path as NSString).lastPathComponent, began = Date()
        guard Shell.run(code, SendRoute.codeArgs(dir, [path])) != nil else { return L("VS Code 没有打开，指令已经在剪贴板里。") }
        switch wait(path: path, dir: dir) {
        case .found(let n):
            // VS Code asks whether the extension may open the link, inside the target window. After a start that took
            // over 4 s the user may have moved on, so the window is brought forward once more; otherwise the question
            // would wait unseen.
            if Date().timeIntervalSince(began) > 4 { _ = Shell.run(code, SendRoute.codeArgs(dir, [path])) }
            return Shell.run(code, SendRoute.codeArgs(dir, ["--open-url", link(prompt: prompt, window: n)])) == nil
                ? L("窗口开了，但新会话没有打开。在里面新开一个 Claude 会话，粘贴就行。") : nil
        case .twice:
            return L("有两个 VS Code 窗口都说自己开着「\(name)」，分不出该发给哪一个，所以没有发。指令在剪贴板里：到对的那个窗口里新开一个 Claude 会话，粘贴就行。")
        case .none:
            return L("「\(name)」的窗口打开了，但一直没认出是哪一个，所以没有把指令发过去，免得落到别的项目里。指令在剪贴板里：在它的窗口里新开一个 Claude 会话，粘贴就行。")
        }
    }
}
