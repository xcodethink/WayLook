import Foundation
import Darwin

// MARK: - Which VS Code a project's new conversation opens in
//
// A list of every VS Code with an AI conversation open, ordered by where the user spoke last, changes from one minute
// to the next for someone who talks to several AIs in several VS Codes, and a short list can cut off the right one.
//
// So one line is offered, for the VS Code this project belongs to, with the reason written under it:
//  1. where the project's window, or a conversation of it, is open now;
//  2. the one the user chose for this project the last time they sent something;
//  3. where the project's window was in use last. VS Code keeps this itself: <data>/User/workspaceStorage/<id>/ holds
//     workspace.json with the folder, and the files next to it change when that window opens, closes or saves its
//     state. A project is usually opened in one environment, or in several with days between the newest and the
//     next; two within minutes of each other cannot be told apart this way;
//  4. only one VS Code is running.
// None of these: nothing is chosen for the user. Every running VS Code is listed, the user picks once, and that is
// remembered (2). Where the user spoke last (SendPick.rooms) only breaks ties and orders the rest. The other places
// stay one click away, folded under 「Somewhere else」.
//
// Only a VS Code that is running is offered. How one that is not running would have to be started (which account,
// which settings) is not something the board knows.

enum SendRooms {
    /// One running VS Code, and what is known about one project there.
    struct Room: Equatable {
        let env: String?            // 「Environment work」; nil: the default data folder
        let dir: String?            // --user-data-dir; nil: the default
        let open: Bool              // the project's window is open there now
        let talks: Bool             // a conversation of this project runs there now
        let chosen: Bool            // the user's last choice for this project
        let used: Date?             // when the project's window was last in use there
        let rank: Int               // lower: the user spoke there later (SendPick.rooms)
    }

    enum Why: String { case here, chosen, used, only, unknown }

    private static func key(_ r: Room) -> [Double] {
        [r.open || r.talks ? 0 : 1, r.talks ? 0 : 1, r.chosen ? 0 : 1, -(r.used?.timeIntervalSince1970 ?? 0), Double(min(r.rank, 1 << 30))]
    }

    /// Best first, and why the first one is first. 「unknown」: nothing says which, so nothing is chosen for the user.
    static func pick(_ rooms: [Room]) -> (order: [Room], why: Why) {
        let order = rooms.map { ($0, key($0)) }.sorted { a, b in
            for (x, y) in zip(a.1, b.1) where x != y { return x < y }
            return (a.0.dir ?? "") < (b.0.dir ?? "")
        }.map(\.0)
        guard let f = order.first else { return ([], .unknown) }
        let why: Why = f.open || f.talks ? .here : f.chosen ? .chosen : f.used != nil ? .used : order.count == 1 ? .only : .unknown
        return (order, why)
    }

    private static func day(_ t: Date, _ now: Date) -> String {
        let f = DateFormatter()
        f.locale = Lang.shared.locale                                        // the Mac's own in Chinese
        f.dateFormat = Calendar.current.isDate(t, inSameDayAs: now) ? L("今天 HH:mm") : (Calendar.current.component(.year, from: t) == Calendar.current.component(.year, from: now) ? L("M 月 d 日") : L("yyyy 年 M 月"))
        return f.string(from: t)
    }

    /// The sentence under a VS Code: what is known about this project there. For the first one, why it is first.
    static func says(_ r: Room, first: Bool, why: Why, project p: String, now: Date) -> String {
        if first {
            switch why {
            case .here: return r.talks ? L("\(p) 的对话现在就开在这里。") : L("\(p) 的窗口现在就开在这里。")
            case .chosen: return L("你上次给 \(p) 选的是这里。")
            case .used: return L("\(p) 的窗口上次开在这里（\(day(r.used ?? now, now))）。")
            case .only: return L("现在只开着这一个 VS Code。")
            case .unknown: break
            }
        }
        if r.open || r.talks { return L("\(p) 的窗口现在也开在这里。") }
        if let u = r.used { return L("\(p) 的窗口在这里开过（\(day(u, now))）。") }
        // Nothing is known anywhere: the sheet says so once, above the list, not under every line.
        return why == .unknown ? "" : L("\(p) 没在这里开过。")
    }

    // MARK: What is read from the Mac (folders and the process list: not for the main thread)

    /// The VS Codes that are running: the app's own processes (one .app in the path) and their --user-data-dir.
    static func running() -> [(env: String?, dir: String?)] {
        let room = Int(proc_listallpids(nil, 0)) + 256
        var pids = [pid_t](repeating: 0, count: room)
        let n = Int(proc_listallpids(&pids, Int32(room * MemoryLayout<pid_t>.stride)))
        var out: [(env: String?, dir: String?)] = [], seen = Set<String>()
        for pid in pids.prefix(max(n, 0)) where pid > 1 {
            guard let path = HostProbe.exePath(pid), path.split(separator: "/").filter({ $0.hasSuffix(".app") }).count == 1,
                  let app = HostProbe.appName(path), HostProbe.display(app) == "VS Code" else { continue }
            let argv = HostProbe.args(pid)
            // The `code` command is the same program run as a script (…/cli.js): it is gone in a second and is not a VS Code.
            if argv.contains(where: { $0.hasSuffix("/cli.js") }) { continue }
            let (env, dir) = HostProbe.environment(argv)
            if seen.insert(CodeWindows.dataFolder(dir)).inserted { out.append((env, dir)) }
        }
        return out.sorted { ($0.dir ?? "") < ($1.dir ?? "") }
    }

    /// When the project's folder was last in use in this VS Code: the newest change among what VS Code keeps for it.
    static func used(path: String, data: String) -> Date? {
        let root = data + "/User/workspaceStorage", fm = FileManager.default, want = CodeWindows.real(path)
        var best: Double?
        for id in (try? fm.contentsOfDirectory(atPath: root)) ?? [] {
            guard CodeWindows.folder(ofStorage: id, data: data)?.caseInsensitiveCompare(want) == .orderedSame else { continue }
            for f in (try? fm.contentsOfDirectory(atPath: root + "/" + id)) ?? [] {
                if let t = Paths.changed(root + "/" + id + "/" + f), t > (best ?? 0) { best = t }
            }
        }
        return best.map { Date(timeIntervalSince1970: $0) }
    }

    /// `talks`, `rank` and `chosen` are keyed by data folder (CodeWindows.dataFolder).
    static func read(path: String, running: [(env: String?, dir: String?)], talks: Set<String>, rank: [String: Int], chosen: String?) -> [Room] {
        running.map { r in
            let data = CodeWindows.dataFolder(r.dir)
            return Room(env: r.env, dir: r.dir, open: CodeWindows.match(path: path, in: CodeWindows.windows(dir: r.dir)) != .none,
                        talks: talks.contains(data), chosen: chosen == data, used: used(path: path, data: data), rank: rank[data] ?? Int.max)
        }
    }

    // MARK: The user's last choice, by project folder

    private static func name(_ path: String) -> String { "sendRoom." + CodeWindows.real(path) }

    /// The data folder of the VS Code the user sent this project's last instruction to.
    static func chosen(path: String) -> String? { UserDefaults.standard.string(forKey: name(path)) }
    static func remember(path: String, dir: String?) { UserDefaults.standard.set(CodeWindows.dataFolder(dir), forKey: name(path)) }
}
