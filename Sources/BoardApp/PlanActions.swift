import SwiftUI
import AppKit

// MARK: - Approve, hand out, sign off, wrap up: from looking at the plan to acting on it
//
// Nothing here writes to a project.
// Every button fills in an instruction, the sheet in SendSheet.swift shows all of it, and it leaves when the user
// presses send. The AI makes the edit by the plan rules (which fields, one commit, whose words), and the board
// reads docs/versions.json back, so what is on screen is always what is in the file.

// MARK: What the plan file says beyond the items

/// Read in the background. Tolerant on purpose: an odd value in one field must not hide the plan.
struct PlanFacts: Equatable {
    var committed = true            // docs/versions.json has no uncommitted change and git knows it
    var risks = true
    var noChecks: [String] = []
    var findings: [String] = []     // plan-check.mjs, minus the "not approved yet" finding, which is what the button is for

    /// plan-check.mjs's own words for "nothing can start: the version is not approved yet". The script writes them in
    /// Chinese whatever language the board shows, and gives that finding no code of its own, so this is the one
    /// comparison with a sentence that stays; it is the script's sentence, never one the board shows itself.
    static let onlyUnapproved = "全部卡在还没定版上"  // not UI text: plan-check.mjs's own sentence, compared against

    /// Whether the plan file is byte for byte what the last commit holds; nil when git did not answer.
    /// Not `git status`: on a file whose time changed, that runs whatever program the folder's own git settings name as
    /// a content filter, so a folder from someone else could run a program just by having its plan page opened.
    /// These two commands only read, and `--no-filters` keeps the settings out of it.
    static func committed(_ path: String) -> Bool? {
        let git = "/usr/bin/git", word = { (d: Data) in String(decoding: d, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines) }
        guard let head = Proc.run(git, ["-C", path, "rev-parse", "-q", "--verify", "HEAD:docs/versions.json"], cwd: path, timeout: 10) else { return nil }
        guard head.code == 0 else { return false }          // never committed
        guard let now = Proc.run(git, ["-C", path, "hash-object", "--no-filters", "--", "docs/versions.json"], cwd: path, timeout: 10), now.code == 0 else { return nil }
        return word(head.out) == word(now.out)
    }

    static func load(repo path: String, version id: String) -> PlanFacts {
        var f = PlanFacts()
        let file = path + "/docs/versions.json"
        if let c = committed(path) { f.committed = c }
        if let d = FileManager.default.contents(atPath: file), let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any],
           let v = (o["versions"] as? [[String: Any]])?.first(where: { $0["id"] as? String == id }) {
            f.risks = filled(v["risks"])
            f.noChecks = (v["items"] as? [[String: Any]] ?? []).filter { !filled($0["checks"]) && $0["status"] as? String != "cut" }.compactMap { $0["id"] as? String }
        }
        if case .done(_, let out) = ScriptRunner.run(Paths.planDir + "/plan-check.mjs", [file, "--json"], cwd: path, timeout: 20),
           let o = try? JSONSerialization.jsonObject(with: out) as? [String: Any] {
            f.findings = (o["findings"] as? [[String: Any]] ?? []).filter { ["", id].contains($0["where"] as? String ?? "") || ($0["where"] as? String ?? "").hasPrefix(id + " ") }
                .compactMap { $0["text"] as? String }.filter { !$0.contains(Self.onlyUnapproved) }
        }
        return f
    }

    private static func filled(_ x: Any?) -> Bool {
        if let s = x as? String { return !s.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        if let a = x as? [Any] { return !a.isEmpty }
        return false
    }
}

// MARK: Checks before approval

struct PlanCheck: Identifiable, Equatable {
    enum Level { case ok, note, stop }      // stop: the rules want it filled in before the version is approved
    let level: Level
    let text: String
    var id: String { text }

    static func all(_ v: PlanFile.Version, _ f: PlanFacts?, today: Date) -> [PlanCheck] {
        let items = (v.items ?? []).filter { $0.status != "cut" }
        var out: [PlanCheck] = []
        func add(_ ok: Bool, _ good: String, _ bad: String, _ l: Level = .stop) { out.append(PlanCheck(level: ok ? .ok : l, text: ok ? good : bad)) }
        add(!(v.goal ?? "").isEmpty, L("写了这一版的目标"), L("没写这一版的目标"))
        add((1...7).contains(items.count), L("一共 \(items.count) 项，没超过 7 项"), items.isEmpty ? L("一项都没写") : L("有 \(items.count) 项，规则是最多 7 项，多的放下一版"))
        let bare = items.filter { ($0.accept ?? []).isEmpty }.map(\.id)
        add(bare.isEmpty, L("每一项都写了怎么验收"), L("没写怎么验收：") + bare.joined(separator: L("、")))
        add(!(v.notDoing ?? []).isEmpty, L("写了这一版不做什么"), L("没写这一版不做什么"))
        if let d = v.deadline.flatMap(dayDate) {
            let cal = Calendar.current, from = max(v.start.flatMap(dayDate) ?? today, cal.startOfDay(for: today))
            let left = cal.dateComponents([.day], from: cal.startOfDay(for: today), to: d).day ?? 0
            let span = cal.dateComponents([.day], from: from, to: d).day ?? 0
            if left < 0 { out.append(PlanCheck(level: .stop, text: L("到期日 \(shortDay(v.deadline)) 已经过了"))) }
            else { add(span <= 42, L("\(shortDay(v.deadline)) 到期，还有 \(left) 天"), L("到期日太远（\(span) 天），规则是最长 6 周")) }
        } else { out.append(PlanCheck(level: .stop, text: L("没写到期日"))) }
        if let f {
            if !f.risks { out.append(PlanCheck(level: .note, text: L("没写已知风险"))) }
            if !f.noChecks.isEmpty { out.append(PlanCheck(level: .note, text: L("没写自动检查：") + f.noChecks.joined(separator: L("、")))) }
            if !f.committed { out.append(PlanCheck(level: .note, text: L("计划文件还没提交进代码历史"))) }
            out += f.findings.map { PlanCheck(level: .note, text: ToolWords.shown($0)) }
        }
        return out
    }
}

// MARK: The instructions

enum PlanAction {
    /// Worked out each time, not once: an instruction made after the language changed has to be in the new one.
    static var tail: String { LA("\n\n（这段话由 WayLook 生成，我看过以后发给你的。）") }
    private static var spec: String { PlanStart.spec }

    static func key(_ repo: String, _ v: String, _ it: String, _ act: String) -> String { "plan|\(repo)|\(v)|\(it)|\(act)" }
    private static func numbered(_ a: [String]) -> String { a.enumerated().map { "\($0.offset + 1). \($0.element)" }.joined(separator: "\n") }

    static func approve(_ repo: String, _ path: String, _ v: PlanFile.Version) -> SendDraft { instruction {
        let items = (v.items ?? []).filter { $0.status != "cut" }
        let goal = v.goal ?? L("（没写）"), due = v.deadline ?? L("（没写）")
        let list = items.map { LA("\($0.id) \($0.title)（验收 \(($0.accept ?? []).count) 步）") }.joined(separator: L("；"))
        let notDoing = (v.notDoing ?? [L("（没写）")]).joined(separator: L("；"))
        return SendDraft(title: L("批准定版：\(repo) \(v.id)"), what: L("把 \(v.id)「\(v.title ?? "")」从草稿改成已定版。定了之后范围不动，新想法先放停车场。"),
                         scope: L("\(items.count) 项：") + items.map { $0.id + " " + $0.title }.joined(separator: L("；")),
                         size: L("很小，只改一个文件里的两处"), writes: L("只改 docs/versions.json，提交一次，不推送。不写代码。"),
                         text: LA("""
        批准定版：\(repo) \(v.id)「\(v.title ?? "")」。

        我在看板上看到、批准的是这些：
        - 目标：\(goal)
        - \(items.count) 项：\(list)
        - 到期：\(due)
        - 这一版不做：\(notDoing)

        按 \(spec)/版本规范.md 第 2 节来：
        1. 先把 \(path)/docs/versions.json 里的 \(v.id) 跟上面对一遍。有一处不一样就停下，告诉我哪里不一样，什么都不要改。
        2. 跑 node \(spec)/plan-check.mjs \(path)/docs/versions.json。有「错误」就停下告诉我。
        3. 只改 \(v.id) 的两处：status 改成 "active"，approved_on 填今天的日期。别的内容一个字都不动。
        4. 单独提交一次，只包含 docs/versions.json，提交说明写「docs(plan): 定版 \(v.id)」。不推送。
        5. 跑 node \(spec)/contract-status.mjs \(path)，确认在做的版本是 \(v.id)，把结果告诉我。
        这次只定版，不写代码。先做哪一项，我会另外交给你。
        """) + tail, repoName: repo, repoPath: path, key: key(repo, v.id, "", "approve"))
    } }

    /// `again`: the same checks worked out once more, for the instruction's text in its own language.
    static func complete(_ repo: String, _ path: String, _ v: PlanFile.Version, _ missing: [PlanCheck],
                         again: () -> [PlanCheck]) -> SendDraft { instruction {
        let listed = Lang.writing != nil ? again() : missing
        return SendDraft(title: L("定版前先补齐：\(repo) \(v.id)"), what: L("让 AI 把草稿里缺的补上，内容由你定，它只提建议。"),
                  scope: missing.map(\.text).joined(separator: L("；")), size: L("小，一问一答"), writes: L("只改 docs/versions.json，还是草稿"),
                  text: LA("""
        \(repo) 的 \(v.id) 草稿还不能定版，看板查出这些：
        \(listed.map { "- " + $0.text }.joined(separator: "\n"))

        按 \(spec)/版本规范.md 第 2 节补齐：
        1. 一次只问我一个问题，每个问题带上你的建议。内容由我定，不要替我定。
        2. 超过 7 项时，建议哪几项放进下一版草稿，说清理由，等我选。
        3. 补完跑 node \(spec)/plan-check.mjs \(path)/docs/versions.json，把结果告诉我。
        4. status 保持 "draft"，只改 docs/versions.json，不写代码。改完单独提交，提交说明以「docs(plan): 」开头，不推送。
        """) + tail, repoName: repo, repoPath: path, key: key(repo, v.id, "", "complete"))
    } }

    static func assign(_ repo: String, _ path: String, _ v: PlanFile.Version, _ it: PlanFile.Item, doing: [String]) -> SendDraft { instruction {
        let again = it.status == "doing" || it.status == "blocked"
        let note = it.note.map { L("：") + $0 } ?? ""
        let blocked = LA("""
        \(repo) \(v.id) 的 \(it.id)「\(it.title)」标着卡住了\(note)。

        先别写代码，告诉我：卡在哪、试过什么、需要我定什么（每个决定带上你的建议）、不等我也能先做的有哪些。我定了以后再接着做，那时按下面来。

        """)
        let head = LA("\(again ? LA("接着做") : LA("做")) \(repo) \(v.id) 的 \(it.id)：\(it.title)\n\n")
        let goal = v.goal ?? L("（没写）")
        let steps = (it.accept ?? []).isEmpty ? LA("（计划里没写。先问我怎么算做好，我定了你再动手）") : numbered(it.accept ?? [])
        let notDoing = (v.notDoing ?? [L("（没写）")]).joined(separator: L("；"))
        let first = again ? LA("先告诉我现在做到哪、还差什么、接下来怎么做、会改哪些文件。") : LA("动手前先告诉我：打算怎么做、分几步、会改哪些文件、有什么风险。")
        return SendDraft(title: (it.status == "blocked" ? L("问清卡在哪：") : again ? L("接着做：") : L("交给 AI 做：")) + it.id + " " + it.title,
                         what: it.status == "blocked" ? L("先说清卡在哪、要你定什么，再决定怎么往下走。") : L("做 \(v.id) 的 \(it.id)。它先说打算怎么做，你同意了才改代码。"),
                         scope: L("只做 \(it.id) 这一项") + (doing.isEmpty ? "" : L("。注意：\(doing.joined(separator: L("、"))) 还在做，规则是一次只做一项")),
                         size: L("看这一项有多大；它会先报几步、改哪些文件"), writes: L("会。先给方案，你说可以才动手；提交但不推送、不部署"),
                         text: (it.status == "blocked" ? blocked : head) + LA("""
        这一版的目标：\(goal)
        验收标准，我会照着一条一条试：
        \(steps)
        这一版不做：\(notDoing)

        按 \(spec)/版本规范.md 第 3 节来：
        1. 先读 \(path)/docs/versions.json 里 \(it.id) 的全部内容（前提、依赖、自动检查、要关掉的严重问题），再看相关代码。别的项还是 "doing"，或者前提没满足，就停下告诉我。
        2. \(first)我说可以，再改代码。
        3. 开工时把 \(it.id) 的 status 改成 "doing" 并提交，再用 \(Diag.cardTool) 登记任务卡，计划条目写 \(it.id)（格式看 board-card template）。
        4. 仓库里有别人没提交的改动，或者别的 AI 也在改，就在单独的工作副本（git worktree）里做，不碰别人的改动。
        5. 每次提交都带编号，例如「feat(\(it.id)): …」。跟 \(it.id) 无关的想法写进 parking_lot，不动手。
        6. 做完先跑它的自动检查，把结果存成仓库里的一个文件，路径填进 evidence；status 改成 "done"，done_on 填当天，跟代码同一次提交。不要改成 "accepted"，验收由我来。
        7. 不推送、不部署、不打标签，不改计划里的标题、验收步骤和到期日。最后告诉我：做了什么，每一条验收标准我该怎么试。
        """) + tail, repoName: repo, repoPath: path, key: key(repo, v.id, it.id, "assign"))
    } }

    static func evidence(_ repo: String, _ path: String, _ v: PlanFile.Version, _ it: PlanFile.Item) -> SendDraft { instruction {
        let steps = (it.accept ?? []).isEmpty ? LA("（计划里没写验收标准，先问我）") : numbered(it.accept ?? [])
        return SendDraft(title: L("让它补证据：\(it.id) \(it.title)"), what: L("\(it.id) 标着做完了，但没附证据，看板不算完成。"), scope: L("只补 \(it.id) 的证据"), size: L("小"),
                  writes: L("会加一个证据文件，改 docs/versions.json 一处，提交但不推送"),
                  text: LA("""
        \(repo) \(v.id) 的 \(it.id)「\(it.title)」标了做完，但没有证据，我没法验收。

        1. 按它的验收标准和自动检查真实跑一遍：
        \(steps)
        2. 都过了：把结果（命令输出或截图）存成仓库里的一个文件，路径填进 \(it.id) 的 evidence。有一条没过：如实告诉我，把 status 改回 "doing"，不要补一份假的。
        3. 提交说明写「docs(\(it.id)): 补证据」，不推送。不要改成 "accepted"，验收由我来。
        """) + tail, repoName: repo, repoPath: path, key: key(repo, v.id, it.id, "evidence"))
    } }

    static func accept(_ repo: String, _ path: String, _ v: PlanFile.Version, _ it: PlanFile.Item) -> SendDraft {
        // The user's own words, written into the plan as they are, in the language the user reads: worked out before
        // the instruction is, so an instruction in English still carries them as the window shows them.
        let words = LW("\(it.id) 我验过了，通过。")
        return instruction {
        let seen = it.evidence ?? L("（没有）")
        return SendDraft(title: L("验收通过：\(it.id) \(it.title)"), what: L("记下你的话：「\(words)」"), scope: L("只改 \(it.id) 这一项的状态"), size: L("很小"),
                         writes: L("只改 docs/versions.json，提交一次，不推送"),
                         text: LA("""
        \(words)

        我照这几步试过，结果都对：
        \(numbered(it.accept ?? []))
        看过的证据：\(seen)

        按 \(spec)/版本规范.md 第 3 节写进 \(path)/docs/versions.json：
        1. 先确认 \(v.id) 的 \(it.id) 现在是 "done"，而且有 evidence。不是就停下告诉我。
        2. 只改 \(it.id) 的三处：status 改成 "accepted"，accepted_on 填今天的日期，accept_source 写我的原话「\(words)」。
        3. 单独提交一次，只包含 docs/versions.json，提交说明写「docs(\(it.id)): 负责人验收通过」。不推送。
        4. 跑 node \(spec)/contract-status.mjs \(path)，告诉我这一版还剩哪几项没验收。
        """) + tail, repoName: repo, repoPath: path, key: key(repo, v.id, it.id, "accept"))
        }
    }

    static func reopen(_ repo: String, _ path: String, _ v: PlanFile.Version, _ it: PlanFile.Item, reason: String) -> SendDraft {
        // One line: the AI is told to copy the first line word for word. The reason is the user's, never translated; the
        // words around it are in the page's language, as for `accept`.
        let words = LW("\(it.id) 不对：") + reason.components(separatedBy: .newlines).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }.joined(separator: " ")
        return instruction {
        SendDraft(title: L("打回：\(it.id) \(it.title)"), what: L("记下你的话：「\(words)」，再让它找原因。"), scope: L("只改 \(it.id) 这一项"), size: L("先很小；改代码要等你同意"),
                         writes: L("先只改 docs/versions.json 并提交；修代码前会先给你方案"),
                         text: LA("""
        \(words)

        按 \(spec)/版本规范.md 第 4 节「返工」来，文件是 \(path)/docs/versions.json：
        1. 在 \(v.id) 的 changes 里加一条记录：on 填今天的日期，kind 写 "reopen"，item 写 "\(it.id)"，reason 用一句话概括，by 写 "负责人"，source 写我的原话，就是这段话的第一行，一字不改。旧记录一条都不删。
        2. 把 \(it.id) 的 status 改回 "doing"。其他内容不动。
        3. 单独提交一次，只包含 docs/versions.json，提交说明写「docs(\(it.id)): 负责人打回」。不推送。
        4. 然后照我说的情况重现一遍，找到真正的原因，告诉我：原因是什么、打算怎么改、会动哪些文件。我说可以，再改代码。
        """) + tail, repoName: repo, repoPath: path, key: key(repo, v.id, it.id, "reopen"))
        }
    }

    static func close(_ repo: String, _ path: String, _ v: PlanFile.Version) -> SendDraft { instruction {
        SendDraft(title: L("收尾：\(repo) \(v.id)"), what: L("写发布记录，结束这一版，从停车场挑下一版草稿。"), scope: L("\(v.id) 的收尾清单"), size: L("小"),
                  writes: L("会写发布记录、CHANGELOG 和 docs/versions.json；打标签前会先问你；不推送、不部署"),
                  text: LA("""
        \(repo) 的 \(v.id) 收尾。

        按 \(spec)/版本规范.md 第 7 节的清单逐条做：
        1. 先跑 node \(spec)/contract-status.mjs \(path)，确认每一项都是 "accepted"，或者是有我批准记录的 "cut"。不是就停下告诉我。
        2. 写 docs/releases/\(v.id).md：用用户的话写「这一版之后你可以……」，每一项对应一条。CHANGELOG 加上这一版。
        3. 把 release 记录、release、status、retro 要写的内容先给我看，retro 写清：按期了吗、范围变了几次、下一版要改什么。我说可以，再写进去，并把这几个文件单独提交一次，提交说明写「docs(release): \(v.id) 收尾」。
        4. 打标签 \(v.id) 之前单独问我。不推送、不部署。
        5. 从 parking_lot 和没做完的项里挑出下一版的草稿（status 写 "draft"），不超过 7 项，交给我看。
        """) + tail, repoName: repo, repoPath: path, key: key(repo, v.id, "", "close"))
    } }
}

// MARK: Ticks while the user tries the steps

/// Kept on this Mac only. A changed step or new evidence clears them: what was tried is no longer what is written.
@Observable final class AcceptTicks {
    static let shared = AcceptTicks()
    struct Mark: Codable, Equatable { var of: String; var on: Set<Int> }
    private var marks: [String: Mark]
    private static let key = "acceptTicks"
    private init() { marks = (UserDefaults.standard.data(forKey: Self.key)).flatMap { try? JSONDecoder().decode([String: Mark].self, from: $0) } ?? [:] }

    static func sign(_ it: PlanFile.Item) -> String { ((it.accept ?? []) + [it.evidence ?? ""]).joined(separator: "\u{1}") }
    func on(_ k: String, _ it: PlanFile.Item) -> Set<Int> { marks[k].flatMap { $0.of == Self.sign(it) ? $0.on : nil } ?? [] }
    func flip(_ k: String, _ it: PlanFile.Item, _ i: Int) {
        var s = on(k, it)
        if s.remove(i) == nil { s.insert(i) }
        marks[k] = s.isEmpty ? nil : Mark(of: Self.sign(it), on: s)
        if let d = try? JSONEncoder().encode(marks) { UserDefaults.standard.set(d, forKey: Self.key) }
    }
}

// MARK: Evidence the user can open

enum Evidence {
    enum Link: Equatable { case web(URL), file(String), missing(String) }
    static let safe: Set<String> = ["md", "txt", "log", "json", "csv", "png", "jpg", "jpeg", "gif", "webp", "heic", "pdf", "mp4", "mov"]

    /// The paths and addresses inside the field; other words stay text. Files outside the project are not offered.
    static func links(_ s: String, repo: String) -> [Link] {
        let root = realPath(repo) + "/"
        var out: [Link] = []
        for raw in s.components(separatedBy: CharacterSet(charactersIn: " \n\t；;，,、（）()「」")) where !raw.isEmpty {  // not UI text: punctuation that splits the evidence field
            let w = raw.trimmingCharacters(in: CharacterSet(charactersIn: "。：:`"))  // not UI text: same as above
            if w.hasPrefix("https://") || w.hasPrefix("http://") { if let u = URL(string: w) { out.append(.web(u)) } }
            else if w.contains("/") || w.range(of: #"\.[A-Za-z0-9]{1,5}$"#, options: .regularExpression) != nil {
                let p = realPath(repo + "/" + w)
                if p.hasPrefix(root), FileManager.default.fileExists(atPath: p) { out.append(.file(p)) }
                else if w.contains("/") { out.append(.missing(w)) }
            }
        }
        return out
    }

    /// Documents and pictures open; anything that could run is only shown in Finder.
    static func open(_ l: Link) {
        switch l {
        case .web(let u): NSWorkspace.shared.open(u)
        case .file(let p):
            let u = URL(fileURLWithPath: p)
            if safe.contains(u.pathExtension.lowercased()) { NSWorkspace.shared.open(u) } else { NSWorkspace.shared.activateFileViewerSelecting([u]) }
        case .missing: break
        }
    }
}

// MARK: - Views

/// Where it was sent and how long ago, and a word when the plan file has not moved half an hour after the send.
struct SentNote: View {
    let key: String
    var repo: RepoState? = nil
    @Environment(AppModel.self) private var m
    var body: some View {
        if let s = SendCenter.shared.sent[key] {
            // Late only when the plan file really has not been written since: the clock alone would warn half an hour
            // after every send, also when the item has long moved to doing.
            let moved = repo.map { RepoState.stamp($0.path) > s.at.timeIntervalSince1970 } ?? false
            let late = !moved && m.tick.timeIntervalSince(s.at) > 30 * 60
            Text(L("已送到\(s.to) · \(ago(s.at, m.tick))") + (late ? L("，计划文件还没变化：新开的对话要你在那边按一下回车才开始，去看看") : ""))
                .font(T.meta).foregroundStyle(late ? Color.wait : Color.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// Under the header of a draft: the checks the rules require, passed or not, then a line for each reminder. With
/// nothing blocking, the button that approves the version, beside one that asks the AI to take care of the reminders
/// if there are any; otherwise only the one that asks the AI to fill in the gaps.
struct ApprovePanel: View {
    let repo: RepoState
    let v: PlanFile.Version
    @Environment(AppModel.self) private var m
    @State private var facts: PlanFacts?

    /// The open checks worked out again, for an instruction written in another language than the page.
    private func recheck() -> [PlanCheck] { PlanCheck.all(v, facts, today: m.tick).filter { $0.level != .ok } }

    var body: some View {
        let checks = PlanCheck.all(v, facts, today: m.tick)
        let stop = checks.filter { $0.level == .stop }, open = checks.filter { $0.level != .ok }
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(L("定版前检查")).font(T.label).foregroundStyle(.secondary).explain("定版")  // not UI text: glossary key
                Text(facts == nil ? L("正在查…") : open.isEmpty ? L("都齐了") : stop.isEmpty ? L("可以定版，有 \(open.count) 处提醒") : L("还差 \(stop.count) 处")).font(T.meta)
                    .foregroundStyle(stop.isEmpty ? AnyShapeStyle(.secondary) : AnyShapeStyle(Color.wait))
            }
            VStack(alignment: .leading, spacing: 5) {
                ForEach(checks) { c in
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Image(systemName: c.level == .ok ? "checkmark.circle" : c.level == .note ? "info.circle" : "exclamationmark.triangle.fill").font(.system(size: 11))
                            .foregroundStyle(c.level == .stop ? AnyShapeStyle(Color.wait) : AnyShapeStyle(.secondary)).frame(width: 14)
                        Text(c.text).font(T.small).foregroundStyle(c.level == .ok ? .secondary : .primary).fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            HStack(spacing: 10) {
                if stop.isEmpty {
                    Button { SendCenter.shared.draft = PlanAction.approve(repo.name, repo.path, v) } label: { Label(L("批准定版"), systemImage: "checkmark.seal") }
                        .modifier(PrimaryButton()).disabled(facts == nil)
                    if !open.isEmpty { Button(L("先让 AI 补齐")) { SendCenter.shared.draft = PlanAction.complete(repo.name, repo.path, v, open, again: recheck) }.modifier(SecondaryButton()) }
                } else {
                    Button { SendCenter.shared.draft = PlanAction.complete(repo.name, repo.path, v, open, again: recheck) } label: { Label(L("先让 AI 补齐"), systemImage: "paperplane") }.modifier(PrimaryButton())
                }
                SentNote(key: PlanAction.key(repo.name, v.id, "", stop.isEmpty ? "approve" : "complete"), repo: repo)
            }
            .padding(.top, 2)
        }
        .padding(16).frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: T.radius, style: .continuous).fill(Color.primary.opacity(0.045)))
        .task(id: repo.plan) {
            let (p, id) = (repo.path, v.id)
            facts = await Task.detached(priority: .utility) { PlanFacts.load(repo: p, version: id) }.value
        }
    }
}

/// The last step: every item accepted (or cut).
struct ClosePanel: View {
    let repo: RepoState
    let v: PlanFile.Version
    static func due(_ v: PlanFile.Version) -> Bool {
        let a = v.items ?? []
        return a.contains { $0.status == "accepted" } && a.allSatisfy { ["accepted", "cut"].contains($0.status ?? "") }
    }
    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            Image(systemName: "flag.checkered").font(.system(size: 15)).foregroundStyle(.secondary)
            Text(L("这一版的每一项你都验收了，可以收尾。")).font(T.body)
            Spacer(minLength: 12)
            SentNote(key: PlanAction.key(repo.name, v.id, "", "close"), repo: repo)
            Button(L("收尾")) { SendCenter.shared.draft = PlanAction.close(repo.name, repo.path, v) }.modifier(PrimaryButton())
        }
        .padding(14)
        .background(RoundedRectangle(cornerRadius: T.radius, style: .continuous).fill(Color.primary.opacity(0.045)))
    }
}

/// What can be done with one item, right on its row: only the step that is due.
struct ItemQuick: View {
    let repo: RepoState
    let v: PlanFile.Version
    let it: PlanFile.Item
    let open: Bool
    let toggle: () -> Void

    /// The item to hand out next: the first one not started, when nothing is in progress.
    static func next(_ v: PlanFile.Version) -> String? {
        let a = v.items ?? []
        return a.contains { $0.status == "doing" } ? nil : a.first { ($0.status ?? "todo") == "todo" }?.id
    }
    var body: some View {
        if !repo.planIsDraft {
            if it.status == "done" && !open {
                if it.evidence != nil { Button(L("开始验收")) { toggle() } }
                else { Button(L("让它补证据")) { SendCenter.shared.draft = PlanAction.evidence(repo.name, repo.path, v, it) } }
            }
            else if it.id == Self.next(v) { Button(L("交给 AI 做")) { SendCenter.shared.draft = PlanAction.assign(repo.name, repo.path, v, it, doing: []) } }
        }
    }
}

/// The opened part of an item: try the steps and decide, or hand it out.
struct ItemActions: View {
    let repo: RepoState
    let v: PlanFile.Version
    let it: PlanFile.Item
    @Environment(AppModel.self) private var m
    @State private var reason = ""
    @State private var rejecting = false

    private var state: String { it.status ?? "todo" }
    private var trying: Bool { !repo.planIsDraft && state == "done" && it.evidence != nil }
    private var tickKey: String { PlanAction.key(repo.name, v.id, it.id, "ticks") }
    /// The open conversation that has this item on its task card: it knows the work, so it is offered first.
    private var worker: String? { m.sessions.first { !$0.isStale(at: m.tick) && m.card(for: $0)?.plan?.item == it.id && (m.card(for: $0)?.project == repo.name || $0.repo == repo.name) }?.id }
    private func send(_ d: SendDraft) { var d = d; d.session = worker; SendCenter.shared.draft = d }

    var body: some View {
        let steps = it.accept ?? []
        let on = AcceptTicks.shared.on(tickKey, it)
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(L("怎么验收")).font(T.label).foregroundStyle(.secondary).explain("验收")  // not UI text: glossary key
                if trying, !steps.isEmpty { Text(L("照着试，试对一条勾一条 · \(on.count)/\(steps.count)")).font(T.meta).foregroundStyle(.secondary) }
            }
            if steps.isEmpty { Text(L("计划里没写怎么验收，所以「通过」点不了。让这个项目的 AI 给这一项补上验收步骤，再回来。")).font(T.small).foregroundStyle(Color.wait).fixedSize(horizontal: false, vertical: true) }
            ForEach(Array(steps.enumerated()), id: \.offset) { i, a in
                if trying {
                    Button { AcceptTicks.shared.flip(tickKey, it, i) } label: {
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Image(systemName: on.contains(i) ? "checkmark.square.fill" : "square").font(.system(size: 13)).foregroundStyle(on.contains(i) ? AnyShapeStyle(.primary) : AnyShapeStyle(.secondary))
                            Text(a).font(T.small).fixedSize(horizontal: false, vertical: true).multilineTextAlignment(.leading)
                        }
                        .roomy()
                    }
                    .buttonStyle(.plain).accessibilityAddTraits(on.contains(i) ? .isSelected : [])
                } else {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text("\(i + 1).").font(T.num(11, .medium)).foregroundStyle(Color.faint)
                        Text(a).font(T.small).fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            if let e = it.evidence { evidence(e) }
            if !repo.planIsDraft { actions(steps.count, on.count) }
            else { Text(L("定版以后才能交给 AI 做。")).font(T.meta).foregroundStyle(Color.faint) }
        }
    }

    @ViewBuilder private func evidence(_ e: String) -> some View {
        let ls = Evidence.links(e, repo: repo.path)
        VStack(alignment: .leading, spacing: 5) {
            // One line when it fits: the word, what the AI wrote, and the one way to open it. Several links each
            // get their own line under it.
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(L("证据")).font(T.label).foregroundStyle(.secondary).explain("证据")  // not UI text: glossary key
                Text(e).font(T.small).foregroundStyle(.secondary).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                if ls.count == 1 { link(ls[0]) }
            }
            if ls.count > 1 { ForEach(Array(ls.enumerated()), id: \.offset) { _, l in link(l) } }
        }
        .padding(.top, 2)
    }

    @ViewBuilder private func link(_ l: Evidence.Link) -> some View {
        switch l {
        case .web(let u): Button { Evidence.open(l) } label: { Text(L("打开 ") + (u.host ?? L("网页"))).roomy() }.buttonStyle(.link).font(T.small).fixedSize()
        case .file(let p): Button { Evidence.open(l) } label: { Text(L("打开 ") + (p as NSString).lastPathComponent).roomy() }.buttonStyle(.link).font(T.small).fixedSize()
        case .missing(let w): Label(L("项目里找不到 ") + w, systemImage: "exclamationmark.triangle.fill").font(T.small).foregroundStyle(Color.wait).fixedSize(horizontal: false, vertical: true)
        }
    }

    @ViewBuilder private func actions(_ total: Int, _ done: Int) -> some View {
        let doing = (v.items ?? []).filter { $0.status == "doing" && $0.id != it.id }.map(\.id)
        VStack(alignment: .leading, spacing: 8) {
            if trying {
                HStack(spacing: 10) {
                    Button { send(PlanAction.accept(repo.name, repo.path, v, it)) } label: { Label(L("通过"), systemImage: "checkmark") }
                        .modifier(PrimaryButton()).disabled(done < total || total == 0)
                    Button(L("打回")) { withAnimation(.smooth) { rejecting.toggle() } }.modifier(SecondaryButton())
                    if done < total { Text(L("还有 \(total - done) 条没试")).font(T.meta).foregroundStyle(.secondary) }
                }
                if rejecting {
                    HStack(alignment: .top, spacing: 8) {
                        TextField(L("哪里不对？写一句你看到的情况"), text: $reason, axis: .vertical).textFieldStyle(.roundedBorder).font(T.small).lineLimit(1...4)
                        Button(L("写好了")) { send(PlanAction.reopen(repo.name, repo.path, v, it, reason: reason)) }
                            .disabled(reason.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                    .frame(maxWidth: 520)
                }
                SentNote(key: PlanAction.key(repo.name, v.id, it.id, "accept"), repo: repo)
                SentNote(key: PlanAction.key(repo.name, v.id, it.id, "reopen"), repo: repo)
            } else if state == "done" {
                Button(L("让它补证据")) { send(PlanAction.evidence(repo.name, repo.path, v, it)) }.modifier(SecondaryButton())
                SentNote(key: PlanAction.key(repo.name, v.id, it.id, "evidence"), repo: repo)
            } else if ["todo", "doing", "blocked"].contains(state) {
                HStack(spacing: 10) {
                    Button { send(PlanAction.assign(repo.name, repo.path, v, it, doing: doing)) } label: {
                        Label(state == "blocked" ? L("问它卡在哪") : state == "doing" ? L("让它接着做") : L("交给 AI 做"), systemImage: "paperplane")
                    }
                    .modifier(SecondaryButton())
                    if state == "todo", !doing.isEmpty { Text(L("\(doing.joined(separator: L("、"))) 还在做，规则是一次只做一项")).font(T.meta).foregroundStyle(Color.wait) }
                }
                SentNote(key: PlanAction.key(repo.name, v.id, it.id, "assign"), repo: repo)
            }
        }
        .padding(.top, 4)
    }
}
