import SwiftUI

// MARK: - Diagnostics: the lines at the top
//
//   · Serious problems: the project's docs/incidents/active-p1-queue.md, sorted into tiers by plan/system/p1-tiers.mjs,
//     the copy the plan calculator uses, so the board and the calculator never disagree about a problem's tier.
//   · Automated checks: GitHub Actions, the newest finished run of each workflow on this branch, asked through gh.
//     Shares the dependency check's switch: with it off the board does not go online. A failed ask is said as such,
//     never shown as passing.
//   · Uncommitted changes: `git status` of the project folder. Ignored files do not count.
//   · Distance from the standard: the gaps the sessions logged against the project's standard (StandardTally in
//     Diagnostics.swift).

enum Serious {
    /// Tier codes as p1-tiers.mjs gives them, worst first. "closed" is the only resolved tier.
    static let unresolved = ["open", "unclear", "stopgap", "signoff", "accepted"]
    struct Row: Equatable { let id, title, tier, date: String }
    enum State: Equatable {
        case noList                                  // no docs/incidents/active-p1-queue.md
        case unreadable                              // the list is there, but it can't be read or its header has no status column
        case failed(String)                          // the tier rules could not be run
        case list(tiers: [String: Int], rows: [Row]) // rows: the unresolved ones, worst tier first, newest first
        var unresolved: Int { if case .list(let t, _) = self { return Serious.unresolved.reduce(0) { $0 + (t[$1] ?? 0) } }; return 0 }
        var total: Int { if case .list(let t, _) = self { return t.values.reduce(0, +) }; return 0 }
    }
    static let rules = ((Paths.planDir as NSString).deletingLastPathComponent as NSString).appendingPathComponent("system/p1-tiers.mjs")
    static func listFile(_ repo: String) -> String { repo + "/docs/incidents/active-p1-queue.md" }

    /// Reads the list with the shared rules (`readP1Table`) and prints one JSON line. Titles: the bold part of the title
    /// cell, else the part before「——」; markup stripped, at most 96 characters.
    static let reader = "import { readP1Table } from \(ScriptRunner.quoted(rules));\n" + #"""
    const dir = process.argv[2];
    const tb = readP1Table(dir);
    const clean = (s) => String(s || "").replace(/[`*\[\]<>]/g, "").replace(/\s+/g, " ").trim();
    const rows = tb ? tb.rows.map(({ cells, raw, id, t }) => {
      const cell = tb.cols.title > 0 ? cells[tb.cols.title] || "" : "";
      const bold = cell.match(/\*\*(.+?)\*\*/);
      const title = clean(bold ? bold[1] : cell.split(/\s+——\s+/)[0]).slice(0, 96);
      const d = ((tb.cols.date > 0 ? cells[tb.cols.date] || "" : "") + " " + raw).match(/\d{4}-\d{2}-\d{2}/);
      return [id || "", title, t.tier, d ? d[0] : ""];
    }) : null;
    process.stdout.write(JSON.stringify({ rows }) + "\n");
    """#

    /// Not for the main thread.
    static func read(_ repo: String) -> State {
        guard FileManager.default.fileExists(atPath: listFile(repo)) else { return .noList }
        guard FileManager.default.fileExists(atPath: rules) else { return .failed(L("分档规则 p1-tiers.mjs 找不到")) }
        let at = ((rules as NSString).deletingLastPathComponent as NSString).appendingPathComponent("read-tiers.mjs")
        let r = ScriptRunner.run(source: reader, as: at, [repo], cwd: repo, timeout: 20)
        guard let t = r.text, let j = (try? JSONSerialization.jsonObject(with: Data(t.utf8))) as? [String: Any] else {
            return .failed(r.trouble(L("分档规则")))
        }
        guard let raw = j["rows"] as? [[String]] else { return .unreadable }
        var tiers: [String: Int] = [:]
        var rows: [Row] = []
        for x in raw where x.count == 4 {
            tiers[x[2], default: 0] += 1
            if x[2] != "closed" { rows.append(Row(id: x[0], title: x[1], tier: x[2], date: x[3])) }
        }
        let rank = { (t: String) in unresolved.firstIndex(of: t) ?? unresolved.count }
        rows.sort { rank($0.tier) != rank($1.tier) ? rank($0.tier) < rank($1.tier) : $0.date > $1.date }
        return .list(tiers: tiers, rows: rows)
    }

    static func tierTitle(_ t: String) -> String {
        switch t {
        case "open": return L("还开着")
        case "unclear": return L("状态没写清，按还开着算")
        case "stopgap": return L("临时挡住，还没彻底修好")
        case "signoff": return L("修好了等你签字")
        case "accepted": return L("你同意暂时不修")
        default: return L("关了")
        }
    }
}

enum Checks {
    struct Run: Decodable { let workflowName: String; let conclusion: String?; let status: String; let createdAt: String; let headSha: String }
    struct Outcome: Equatable {
        enum Kind: String { case pass, fail, stale }
        var kind: Kind
        var names: [String]         // the checks counted: run in the last 14 days, or (stale) the ones there are
        var failed: [String]
        var newest: String          // the day of the last run counted: yyyy-MM-dd, local
        var failedOn: String        // the same for the failed ones alone; empty when none failed
        var onHead: Bool            // one of the counted runs was on the commit checked out now
    }
    enum State: Equatable {
        case none                   // the project has no .github/workflows
        case off                    // the network check is off in Settings
        case noGh, notGitHub, failed
        case noBranch               // a commit is checked out, not a branch
        case untouched              // no finished run on this branch
        case result(Outcome)
        /// GitHub was asked and answered.
        var answered: Bool { if case .result = self { return true }; return self == .untouched }
    }
    static let failing: Set<String> = ["failure", "timed_out", "startup_failure", "action_required"]
    static let skipped: Set<String> = ["cancelled", "skipped", "neutral", "stale"]
    static let recentDays = 14
    static var gh: String? { ["/opt/homebrew/bin/gh", "/usr/local/bin/gh"].first { FileManager.default.isExecutableFile(atPath: $0) } }

    static func workflows(_ repo: String) -> Int {
        ((try? FileManager.default.contentsOfDirectory(atPath: repo + "/.github/workflows")) ?? []).filter { $0.hasSuffix(".yml") || $0.hasSuffix(".yaml") }.count
    }
    /// account/repository of a GitHub remote, the form `gh -R` takes; else nil. The host has to be github.com itself:
    /// only a scheme and a user name may come before it (git@github.com:a/b, and the ssh:// and https:// forms of github.com/a/b).
    static func slug(_ url: String) -> String? {
        let u = url.trimmingCharacters(in: .whitespacesAndNewlines)
        let form = try! NSRegularExpression(pattern: #"^(?:(?:https?|ssh|git)://)?(?:[^@/\s]+@)?github\.com[:/]([^/\s]+/[^/\s]+?)(?:\.git)?/?$"#,
                                            options: .caseInsensitive)
        guard let m = form.firstMatch(in: u, range: NSRange(u.startIndex..., in: u)), let r = Range(m.range(at: 1), in: u) else { return nil }
        return String(u[r])
    }

    private static var today: Date {
        Calendar.current.startOfDay(for: Date())
    }

    /// The newest 100 runs however old, and every run of the last 14 days, newest first; nil when the date to ask back
    /// to could not be worked out, when an answer was missing or not understood, or when the runs further back could not
    /// be reached. The newest 100 come first, so checks that have not run lately are known too. When those do not reach
    /// back to `from` below, the rest is asked for by date, in as many parts as it takes: a check that runs once a week
    /// must not go unseen behind the runs of the busy ones.
    /// GitHub gives at most 1,000 runs for one question with a branch or a date in it.
    static func runs(_ ask: (_ limit: Int, _ created: String?) -> Data?) -> [Run]? {
        let iso = ISO8601DateFormatter()
        let now = Date()
        // Asked from midnight UTC, 15 days before the UTC date of now. That depends on the UTC clock alone, so the
        // question says nothing of this Mac's time zone, and in every time zone it is no later than the start of the
        // 14 days that `summarize` counts in this Mac's time zone.
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = .gmt
        guard let from = utc.date(byAdding: .day, value: -(recentDays + 1), to: utc.startOfDay(for: now)) else { return nil }
        var all: [Run] = [], limit = 100, created: String?
        while true {
            guard let part = ask(limit, created).flatMap({ try? JSONDecoder().decode([Run].self, from: $0) }) else { return nil }
            all += part
            guard part.count == limit, let last = part.last?.createdAt, let t = iso.date(from: last), t >= from else { return all }
            let next = "\(iso.string(from: from))..\(last)"
            guard next != created else { return nil }   // no further back than before: the rest cannot be reached
            limit = 1000; created = next
        }
    }

    /// The newest finished run of each check. Of those, the ones in the last 14 days stand for now: any failed → failed,
    /// all passed → passed; when none is that recent, the checks have not run lately. `runs`: newest first.
    static func summarize(_ runs: [Run], head: String) -> State {
        let today = today
        var latest: [String: Run] = [:], order: [String] = []
        for r in runs where r.status == "completed" && !skipped.contains(r.conclusion ?? "") && latest[r.workflowName] == nil {
            latest[r.workflowName] = r; order.append(r.workflowName)
        }
        guard !order.isEmpty else { return .untouched }
        let iso = ISO8601DateFormatter(), f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyy-MM-dd"
        let all = order.compactMap { n -> (name: String, ok: Bool, day: String, sha: String)? in
            guard let r = latest[n], let t = iso.date(from: r.createdAt) else { return nil }
            return (n, !failing.contains(r.conclusion ?? ""), f.string(from: t), r.headSha)
        }
        let age = { (s: String) in dayDate(s).flatMap { Calendar.current.dateComponents([.day], from: $0, to: today).day } ?? .max }
        let recent = all.filter { age($0.day) <= recentDays }
        guard !all.isEmpty else { return .untouched }
        let counted = recent.isEmpty ? all : recent
        let failed = recent.filter { !$0.ok }
        return .result(Outcome(kind: recent.isEmpty ? .stale : failed.isEmpty ? .pass : .fail, names: counted.map(\.name), failed: failed.map(\.name),
                               newest: counted.map(\.day).max() ?? "", failedOn: failed.map(\.day).max() ?? "", onHead: recent.contains { $0.sha == head }))
    }

    /// Not for the main thread. Goes online only when the project has checks and the switch is on.
    static func ask(_ repo: String) -> State {
        guard workflows(repo) > 0 else { return .none }
        if Diag.depsOff { return .off }
        guard let gh else { return .noGh }
        let git = "/usr/bin/git"
        guard let url = Shell.run(git, ["-C", repo, "remote", "get-url", "origin"]), let s = slug(url) else { return .notGitHub }
        let branch = (Shell.run(git, ["-C", repo, "rev-parse", "--abbrev-ref", "HEAD"]) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let head = (Shell.run(git, ["-C", repo, "rev-parse", "HEAD"]) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !branch.isEmpty, branch != "HEAD" else { return .noBranch }
        let found = runs { limit, created in
            let r = Command.run(gh, ["run", "list", "-R", s, "--branch", branch, "--limit", "\(limit)", "--json", "workflowName,conclusion,status,createdAt,headSha"]
                                + (created.map { ["--created", $0] } ?? []),
                                env: ["GH_PROMPT_DISABLED": "1", "GH_NO_UPDATE_NOTIFIER": "1"], timeout: created == nil ? 25 : 90)
            guard case .done(0, let out) = r else { return nil }
            return out
        }
        guard let found else { return .failed }
        return summarize(found, head: head)
    }
}

enum Uncommitted {
    struct Count: Equatable { var changed = 0, new = 0 }
    /// Entries of `git status --porcelain -z`: changed tracked files (staged or not, counted once) and untracked
    /// files or folders. nil when git could not read the folder. Not for the main thread.
    /// A repository inside this one counts when it is at another commit; what is not committed in it is its own.
    static func count(_ repo: String) -> Count? {
        guard let off = filtersOff(repo),
              case .done(0, let out) = Command.run("/usr/bin/git", ["-C", repo, "status", "--porcelain=v1", "-z", "--untracked-files=normal", "--ignore-submodules=dirty"],
                                                   env: Command.gitSettings(off), timeout: 20) else { return nil }
        return parse(out)
    }

    /// `git status` passes a file through the content filter its folder names for it, and the filter is a program the
    /// folder's own git settings name. Each one named there is given nothing to run, even when the user's own settings
    /// define a filter of the same name; filters defined only in the user's or the system's settings stay. nil when the
    /// settings could not be read.
    private static func filtersOff(_ repo: String) -> [(key: String, value: String)]? {
        let r = Command.run("/usr/bin/git", ["-C", repo, "config", "--show-scope", "--name-only", "-z", "--get-regexp", #"^filter\..*\.(clean|smudge|process)$"#], timeout: 20)
        if case .done(1, _) = r { return [] }   // none
        guard let text = r.text else { return nil }
        let f = text.split(separator: "\0", omittingEmptySubsequences: false)
        let names = Set(stride(from: 0, to: f.count - 1, by: 2).filter { ["local", "worktree"].contains(f[$0]) }.compactMap { i in f[i + 1].lastIndex(of: ".").map { String(f[i + 1][..<$0]) } })
        return names.flatMap { n in [("clean", ""), ("smudge", ""), ("process", ""), ("required", "false")].map { (key: "\(n).\($0.0)", value: $0.1) } }
    }

    static func parse(_ d: Data) -> Count {
        var c = Count()
        var fields = d.split(separator: 0, omittingEmptySubsequences: true).makeIterator()
        while let f = fields.next() {
            guard f.count > 3 else { continue }
            let x = f[f.startIndex], y = f[f.startIndex + 1]
            if x == UInt8(ascii: "?") && y == UInt8(ascii: "?") { c.new += 1; continue }
            if x == UInt8(ascii: "!") { continue }
            c.changed += 1
            if x == UInt8(ascii: "R") || x == UInt8(ascii: "C") { _ = fields.next() }   // a rename carries the old path as one more field
        }
        return c
    }
}

/// What the three lines last read for one project. Kept in memory only.
struct DiagQuality {
    var serious: Serious.State?
    var dirty: Uncommitted.Count?
    var dirtyFailed = false
    var checks: Checks.State?
    var checksAt: Date?          // when gh last answered
    var checksTried: Date?       // the hourly limit counts attempts
}

/// Under the diagnostics title: serious problems by tier, automated checks, uncommitted changes, and how far the
/// project is from its standard (the open gaps themselves are listed in the section below).
struct QualityLines: View {
    let q: DiagQuality
    let running: Bool
    let now: Date
    var standard: StandardTally?
    private let cap = 4

    var body: some View {
        Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 14, verticalSpacing: 10) {
            GridRow { label(L("严重问题")); serious }
            GridRow { label(L("自动检查")); checks }
            GridRow { label(L("没提交的改动")); dirty }
            if let standard { GridRow { label(L("离标准")); gap(standard) } }
        }
    }

    /// Never checked, or every logged gap dealt with: one line and the button that asks for a check. Open gaps: how many,
    /// against which standards.
    @ViewBuilder private func gap(_ t: StandardTally) -> some View {
        if t.open > 0 {
            VStack(alignment: .leading, spacing: 3) {
                line(L("还差 \(num(t.open)) 条，在下面"), AP.amber, strong: true)
                if let a = t.against { note(a) }
            }
        } else {
            let sent = t.draft.key.flatMap { SendCenter.shared.sent[$0] }
            VStack(alignment: .leading, spacing: 3) {
                // The button goes under the line when the two do not fit side by side, so the line keeps whole words.
                LineOrStack(spacing: 10, lineSpacing: 6, onBaseline: true) {
                    line(t.logged == 0 ? L("还没按标准体检过") : L("记下的 \(num(t.logged)) 条都处理完了"), t.logged == 0 ? AP.ink3 : AP.live)
                    Button(t.logged == 0 ? L("按标准体检一次") : L("再按标准体检一次")) { SendCenter.shared.draft = t.draft }
                        .fixedSize()
                        .help(t.logged == 0 ? L("还没有按标准体检过。AI 找出项目自己写下的标准（没有就用一份通用清单），逐条对照，差的每一条记到这里。")
                                            : L("记下的差距都处理完了。标准改过或代码变了很多时，可以再体检一次。"))
                }
                if let sent { note(L("\(ago(sent.at, now))已派给：\(sent.to)")) }
            }
        }
    }

    /// A row label starts with a capital in the languages that have them: some labels are entries that also sit
    /// inside sentences, written there in lower case.
    private func label(_ s: String) -> some View {
        Text(verbatim: s.prefix(1).uppercased() + s.dropFirst()).font(.system(size: 12.5, weight: .semibold)).foregroundStyle(AP.ink2).fixedSize()
    }
    private func line(_ s: String, _ c: Color, strong: Bool = false) -> some View {
        Text(s).font(.system(size: 12.5, weight: strong ? .semibold : .regular)).foregroundStyle(c).fixedSize(horizontal: false, vertical: true)
    }
    private func note(_ s: String) -> some View {
        Text(s).font(T.meta).foregroundStyle(AP.ink3).fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder private var serious: some View {
        switch q.serious {
        case nil: line(running ? L("正在读") : L("还没读"), AP.ink3)
        case .noList?: line(L("这个项目没有严重问题清单（docs/incidents/active-p1-queue.md）"), AP.ink3)
        case .unreadable?: line(L("清单读不出来：文件打不开，或者表头里没有「状态」这一栏"), AP.amber)
        case .failed(let why)?: line(L("没分出档（\(why)）"), AP.amber)
        case .list(let tiers, let rows)?:
            let s = q.serious!
            VStack(alignment: .leading, spacing: 4) {
                if s.total == 0 { line(L("清单里还没有严重问题"), AP.ink3) }
                else if s.unresolved == 0 { line(L("清单里 \(num(s.total)) 个都关了"), AP.live) }
                else {
                    line(L("没关的 \(num(s.unresolved)) 个"), AP.bad, strong: true)
                    note(Serious.unresolved.compactMap { t in tiers[t].map { L("\(Serious.tierTitle(t)) \(num($0))") } }.joined(separator: "  ·  "))
                    ForEach(Array(rows.prefix(cap).enumerated()), id: \.offset) { _, r in
                        Text(r.id + "  " + (r.title.isEmpty ? Serious.tierTitle(r.tier) : r.title + " · " + Serious.tierTitle(r.tier)) + (r.date.isEmpty ? "" : " · " + r.date))
                            .font(T.small).foregroundStyle(r.tier == "open" || r.tier == "unclear" ? AP.ink : AP.ink2).lineLimit(2)
                    }
                    if rows.count > cap { note(L("还有 \(num(rows.count - cap)) 个")) }
                }
            }
        }
    }

    @ViewBuilder private var checks: some View {
        VStack(alignment: .leading, spacing: 3) {
            switch q.checks {
            case nil: line(running ? L("正在查") : L("还没查"), AP.ink3)
            case .none?: line(L("没设自动检查（项目里没有 .github/workflows）"), AP.ink3)
            case .off?: line(L("没查：设置里「联网查依赖漏洞和自动检查」关着"), AP.ink3)
            case .noGh?: line(L("没查：在 /opt/homebrew/bin 和 /usr/local/bin 里都没找到 gh"), AP.ink3)
            case .notGitHub?: line(L("没查：项目不在 GitHub 上"), AP.ink3)
            case .failed?: line(L("这次没查到（比如没联网、gh 没登录，或者 gh 版本太旧）"), AP.amber)
            case .noBranch?: line(L("没查：现在取出的是一个提交，不在哪条开发线上"), AP.ink3)
            case .untouched?: line(L("这条开发线上还没跑过"), AP.ink3)
            case .result(let o)?:
                switch o.kind {
                case .pass: line(L("最近一次都过了（\(num(o.names.count)) 项 · \(o.newest)）"), AP.live, strong: true)
                case .fail: line(L("没过：\(o.failed.joined(separator: L("、")))（\(o.failedOn)）"), AP.bad, strong: true)
                case .stale: line(L("最近 \(num(Checks.recentDays)) 天没跑过（上次 \(o.newest)）"), AP.amber)
                }
                if o.kind != .stale && !o.onHead { note(L("还不是现在这次提交的结果")) }
            }
            if let at = q.checksAt { note(L("问的是 GitHub · \(ago(at, now))")) }
        }
    }

    @ViewBuilder private var dirty: some View {
        if let d = q.dirty {
            switch (d.changed, d.new) {
            case (0, 0): line(L("都提交了"), AP.live)
            case (let c, 0): line(L("改了 \(num(c)) 个文件，还没提交"), AP.amber, strong: true)
            case (0, let n): line(L("\(num(n)) 个新文件或文件夹还没加进 git"), AP.amber, strong: true)
            case (let c, let n): line(L("改了 \(num(c)) 个文件，还有 \(num(n)) 个新文件或文件夹没加进 git"), AP.amber, strong: true)
            }
        } else if q.dirtyFailed { line(L("git 没读出来"), AP.amber) }
        else { line(running ? L("正在读") : L("还没读"), AP.ink3) }
    }
}
