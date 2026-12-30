import SwiftUI

// MARK: - Conversations that closed before their work was done

/// A conversation that closed with work left: its task card still had steps to do, or, without steps on a card, it was
/// working when it went. Kept in the board's data folder for a week, so it can be opened again where it ran.
struct ClosedWork: Codable, Identifiable, Equatable {
    var id: String { session }
    let session: String
    let profile: String
    let entry: String
    let cwd: String
    let project: String
    let title: String
    /// The step the card was on (its number and name), and how many of its steps were done; nil and 0 of 0 without steps.
    let stepNo: Int?
    let step: String?
    let done: Int
    let total: Int
    let closedAt: Date
    /// The VS Code data folder it ran in, when the board had looked: the same account opens it again.
    let envPath: String?

    static let keep: Double = 7 * 86400
    static let most = 50

    /// What the board knew about a conversation in its last look before it went.
    struct Gone {
        let session: String, profile: String, entry: String, cwd: String, project: String, title: String
        let card: TaskCard?
        let busy: Bool
        let envPath: String?
    }

    /// Work left: steps on the card not marked done; without steps, it was still working.
    static func unfinished(card: TaskCard?, busy: Bool) -> Bool {
        if let st = card?.steps, !st.isEmpty { return st.contains { $0.status != "done" } }
        return busy
    }

    /// The list after a look: the ones that went unfinished come in (newest first), the ones running again, put
    /// aside, or older than a week go out.
    static func update(_ have: [ClosedWork], gone: [Gone], live: Set<String>) -> [ClosedWork] {
        let now = Date()
        let fresh = gone.filter { $0.entry != Codex.entry && !live.contains($0.session) && unfinished(card: $0.card, busy: $0.busy) }.map { g in
            let steps = g.card?.steps ?? []
            return ClosedWork(session: g.session, profile: g.profile, entry: g.entry, cwd: g.cwd, project: g.project,
                              title: g.card?.title ?? g.title, stepNo: g.card?.currentStep?.index, step: g.card?.currentStep?.name,
                              done: steps.filter { $0.status == "done" }.count,
                              total: steps.count, closedAt: now, envPath: g.envPath)
        }
        let new = Set(fresh.map(\.session))
        let kept = have.filter { !new.contains($0.session) && !live.contains($0.session) && now.timeIntervalSince($0.closedAt) < keep }
        return Array((fresh + kept).sorted { $0.closedAt > $1.closedAt }.prefix(most))
    }

    /// The Claude Code settings folder of an account: the default one, or the one in its folder under the profiles folder.
    static func configDir(profile: String) -> String? {
        if profile == "default" { return nil }
        guard let root = Paths.profiles, !root.isEmpty else { return nil }
        let folder = profile.hasSuffix("/") ? String(profile.dropLast()) : profile
        return root + "/" + folder + "/.claude"
    }

    /// The ones whose record is neither in `~/.claude/projects` nor in the `projects` folder of their own account: Claude
    /// Code cannot open those again.
    /// Not said when either folder cannot be listed, or when the board does not know where the account's folder is.
    static func lost(_ list: [ClosedWork]) -> Set<String> {
        let fm = FileManager.default
        var listed: [String: [String]?] = [:]
        func folders(_ root: String) -> [String]? {
            if let known = listed[root] { return known }
            let found = (try? fm.contentsOfDirectory(atPath: root)) ?? (fm.fileExists(atPath: root) ? nil : [])
            listed[root] = .some(found)
            return found
        }
        return Set(list.filter { c in
            var roots = [Paths.projects]
            if c.profile != "default" {
                guard let own = configDir(profile: c.profile) else { return false }
                roots.append(own + "/projects")
            }
            var unknown = false
            for root in roots {
                guard let all = folders(root) else { unknown = true; continue }
                if all.contains(where: { Paths.changed(root + "/" + $0 + "/" + c.session + ".jsonl") != nil }) { return false }
            }
            return !unknown
        }.map(\.session))
    }

    /// The command that carries it on in a terminal, for the user to copy; the board never runs it.
    var resumeCommand: String {
        let q: (String) -> String = { "'" + $0.replacingOccurrences(of: "'", with: "'\\''") + "'" }
        let env = Self.configDir(profile: profile).map { "CLAUDE_CONFIG_DIR=" + q($0) + " " } ?? ""
        return "cd " + q(cwd) + " && " + env + "claude --resume " + q(session)
    }

    /// The link that opens the conversation in VS Code's Claude Code panel, in the window in front.
    var vscodeLink: String { "vscode://anthropic.claude-code/open?session=" + SendRoute.enc(session) }

    /// What the list says about how far it got.
    var howFar: String {
        if total > 0, let n = stepNo, let s = step { return L("停在第 \(n)/\(total) 步：\(s)") }
        if total > 0 { return L("任务卡上 \(done)/\(total) 步做完") }
        return L("关掉时还在干活，没有登记步骤")
    }
}

extension AppModel {
    /// Called with the conversations of the new look, before they replace the old ones: the ones that went with work
    /// left join `closed`, and the ones that are back leave it.
    func noteClosed(_ next: [LiveSession]) {
        let live = Set(next.map(\.sessionId))
        let gone = sessions.filter { !live.contains($0.sessionId) }.map { s in
            ClosedWork.Gone(session: s.sessionId, profile: s.profile, entry: s.entry, cwd: s.cwd, project: card(for: s)?.project ?? s.repo,
                            title: s.title, card: card(for: s), busy: s.busy, envPath: HostProbe.host(for: s).envPath)
        }
        let list = ClosedWork.update(closed, gone: gone, live: live)
        if list != closed { closed = list; ClosedStore.save(list) }
    }

    /// The warning for a card file that cannot be read now; it says whether the card shown is the one read before.
    func cardTroubleText(for s: LiveSession) -> String? {
        guard let t = cardTrouble[s.sessionId] else { return nil }
        return card(for: s) == nil ? t : L("\(t)，先显示上次读到的")
    }

    /// Not to be carried on: off the list for good.
    func dismissClosed(_ session: String) {
        closed.removeAll { $0.session == session }
        ClosedStore.save(closed)
    }
}

/// The list on disk, in the board's data folder.
enum ClosedStore {
    static let path = Paths.data + "/closed-work.json"

    static func load() -> [ClosedWork] {
        guard let d = FileManager.default.contents(atPath: path) else { return [] }
        let dec = JSONDecoder(); dec.dateDecodingStrategy = .iso8601
        return (try? dec.decode([ClosedWork].self, from: d)) ?? []
    }

    static func save(_ list: [ClosedWork]) {
        let enc = JSONEncoder(); enc.dateEncodingStrategy = .iso8601; enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let d = try? enc.encode(list) else { return }
        try? FileManager.default.createDirectory(atPath: Paths.data, withIntermediateDirectories: true)
        let tmp = path + ".tmp"
        if FileManager.default.createFile(atPath: tmp, contents: d) { _ = try? FileManager.default.replaceItemAt(URL(fileURLWithPath: path), withItemAt: URL(fileURLWithPath: tmp)) }
        if FileManager.default.fileExists(atPath: tmp) { try? FileManager.default.removeItem(atPath: tmp) }
    }
}

// MARK: - Task cards that cannot be read

extension TaskCard {
    /// The cards in the folder, keyed by session. A file that cannot be read keeps the card read from it before, and
    /// says why in `trouble`; the card never disappears because an AI wrote it badly once.
    static func readAll(_ files: [(name: String, data: Data)], before: [String: TaskCard]) -> (cards: [String: TaskCard], trouble: [String: String]) {
        let dec = JSONDecoder(); dec.keyDecodingStrategy = .convertFromSnakeCase
        var cards: [String: TaskCard] = [:], trouble: [String: String] = [:]
        for f in files {
            let sid = (f.name as NSString).deletingPathExtension
            do { let c = try dec.decode(TaskCard.self, from: f.data); cards[c.session] = c }
            catch {
                // A field in an odd shape never fails the card (TaskCard.init), so these three are the ways it can.
                let obj = try? JSONSerialization.jsonObject(with: f.data, options: .fragmentsAllowed)
                trouble[sid] = obj == nil ? L("任务卡文件不是合法的 JSON")
                    : !(obj is [String: Any]) ? L("任务卡要是一个 JSON 对象")
                    : L("任务卡里缺 session 这一栏")
                if let old = before[sid] { cards[sid] = old }
            }
        }
        return (cards, trouble)
    }
}

// MARK: - On the Now page

struct ClosedWorkSection: View {
    @Environment(AppModel.self) private var m
    @State private var problem: [String: String] = [:]
    @State private var copied: String?

    var body: some View {
        if !m.closed.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Text(L("关掉了，没做完")).font(T.section)
                    Text(L("对话关掉时任务卡上还有没做完的步骤，或者它还在干活。不开窗口、由程序自动跑的 Claude Code 也算。留一周。")).font(T.meta).foregroundStyle(.secondary)
                }
                ForEach(m.closed) { c in row(c) }
            }
        }
    }

    private func row(_ c: ClosedWork) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 10) {
                Text(SessionUse.shown(c.project)).font(T.body.weight(.medium))
                Text(c.title == SessionFile.unnamed ? L("未命名") : c.title).font(T.body).foregroundStyle(.secondary).lineLimit(1)
                Spacer()
                Text(L("关掉于 ") + ago(c.closedAt, m.tick)).font(T.meta).foregroundStyle(Color.faint)
            }
            Text(c.howFar).font(T.small).foregroundStyle(.secondary).lineLimit(2)
            HStack(spacing: 12) {
                if m.closedLost?.contains(c.session) == true {
                    Text(L("这台电脑上没有它的会话记录，接不上了")).font(T.small).foregroundStyle(.secondary)
                } else if c.entry == "claude-vscode" && SendRoute.hasCode {
                    Button { open(c) } label: { Text(L("在 VS Code 里接着做")).roomy() }.buttonStyle(.link)
                } else if c.entry == "claude-desktop" {
                    Text(L("在 Claude 桌面版的对话列表里打开它接着做")).font(T.small).foregroundStyle(.secondary)
                } else {
                    Button { SendRoute.copy(c.resumeCommand); copied = c.session } label: {
                        Text(copied == c.session ? L("已复制，到终端里粘贴运行") : L("复制接着做的命令")).roomy()
                    }
                    .buttonStyle(.link).help(c.resumeCommand)
                }
                Button { m.dismissClosed(c.session) } label: { Text(L("不用接着做了")).roomy() }
                    .buttonStyle(.link).foregroundStyle(.secondary)
            }
            if let p = problem[c.session] { Text(p).font(T.small).foregroundStyle(Color.wait) }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassCard()
    }

    /// Opens the project's window in the VS Code the conversation ran in, then its tab there.
    private func open(_ c: ClosedWork) {
        problem[c.session] = nil
        let dir = c.envPath ?? EditorWindow.environment(for: c.project, m.sessions)
        DispatchQueue.global(qos: .userInitiated).async {
            let shown = Shell.run(SendRoute.code, SendRoute.codeArgs(dir, [SendRoute.windowFolder(c.cwd)])) != nil
                && Shell.run(SendRoute.code, SendRoute.codeArgs(dir, ["--open-url", c.vscodeLink])) != nil
            DispatchQueue.main.async { problem[c.session] = shown ? EditorWindow.asks : L("VS Code 没有回应，再点一次试试。") }
        }
    }
}
