import Foundation

// MARK: - Recent commits of one repository, each sorted into a class
//
// Read-only over git. Merge commits are left out: they are not units of work. For each commit, the parts of the
// repository it touched (top folders; one level deeper under apps/, packages/, src/ and the like), so any count on the
// board can be opened up to which commits and where.

enum CommitFeed {
    struct Row: Equatable {
        let hash: String
        let time: Double
        let subject, cls: String
        let files: Int
        let areas: [String]
        /// It changed at least one code file.
        let code: Bool
    }

    /// Seconds git gets to answer.
    private static let patience = 30.0

    /// The commits of the last 56 days, newest first as git gives them; nil when git did not run, did not answer or
    /// failed (`outcome` says which). A repository with no commits yet gives an empty list.
    static func read(_ repo: String) -> (rows: [Row]?, outcome: Command.Outcome) {
        let window = "56 days ago"
        let format = "--format=%x1e%H%x1f%P%x1f%ct%x1f%s"
        func log(_ since: String) -> Command.Outcome {
            Command.run("/usr/bin/git", ["-c", "core.quotePath=false", "-C", repo, "log", since, format, "--name-only"], timeout: patience)
        }
        // Window by commit date as a filter (git 2.37+): plain --since stops reading at the first commit dated outside
        // the window, so one misdated old commit hides older ones still inside it. Older git: --since.
        var r = log("--since-as-filter=" + window)
        if case .done(let code, _) = r, code != 0 { r = log("--since=" + window) }
        guard case .done(let code, let out) = r else { return (nil, r) }
        // git log fails on a repository whose branch has no commit yet; that is an empty history, any other failure
        // (a broken repository, a folder git refuses to read) is said as such.
        if code != 0, !emptyHistory(repo) { return (nil, r) }
        return (rows(String(decoding: out, as: UTF8.self)), r)
    }

    /// A repository git reads whose HEAD names no commit yet.
    private static func emptyHistory(_ repo: String) -> Bool {
        guard case .done(0, _) = Command.run("/usr/bin/git", ["-C", repo, "rev-parse", "--git-dir"], timeout: patience) else { return false }
        if case .done(0, _) = Command.run("/usr/bin/git", ["-C", repo, "rev-parse", "-q", "--verify", "HEAD"], timeout: patience) { return false }
        return true
    }

    /// The rows in `git log --format=%x1e%H%x1f%P%x1f%ct%x1f%s --name-only` output.
    static func rows(_ out: String) -> [Row] {
        var rows: [Row] = []
        for piece in out.components(separatedBy: "\u{1e}") {
            let chunk = piece.trimmingCharacters(in: CharacterSet(charactersIn: "\n"))
            guard !chunk.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { continue }
            // Split at line feeds only (a subject may hold a carriage return); the first line is the commit's own.
            let lines = chunk.components(separatedBy: "\n")
            let p = lines[0].components(separatedBy: "\u{1f}")
            guard p.count >= 4, let time = Double(p[2].trimmingCharacters(in: .whitespaces)) else { continue }
            let hash = p[0].trimmingCharacters(in: .whitespacesAndNewlines), subject = p[3]
            if p[1].split(whereSeparator: \.isWhitespace).count > 1 || subject.hasPrefix("Merge ") { continue }
            let files = lines.dropFirst().filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            rows.append(Row(hash: String(hash.prefix(10)), time: time, subject: subject, cls: CommitClass.of(subject, files),
                            files: files.count, areas: areas(files), code: files.contains(where: isCode)))
        }
        return rows
    }

    /// The parts of the repository a commit touched, the three it touched most, ties in the order first seen.
    static func areas(_ files: [String]) -> [String] {
        var count: [String: Int] = [:], order: [String] = []
        for f in files {
            let a = area(f)
            if count[a] == nil { order.append(a) }
            count[a, default: 0] += 1
        }
        return Array(order.enumerated().sorted { (count[$0.1]!, -$0.0) > (count[$1.1]!, -$1.0) }.map(\.1).prefix(3))
    }

    /// The top folder of a path, one level deeper under container folders; files at the top count as `root`.
    static func area(_ path: String) -> String {
        let parts = path.components(separatedBy: "/")
        if parts.count >= 3, containers.contains(parts[0]) { return parts[0] + "/" + parts[1] }
        return parts.count > 1 ? parts[0] : root
    }
    static let root = "（根目录）"  // not UI text: the word for files at the top; areaTitle() shows it in the page's language

    /// A code file, by the rule the structure page counts code files with (arch_scan.mjs: CODE, SKIP, SKIP_FILE).
    static func isCode(_ path: String) -> Bool {
        let ext = (path as NSString).pathExtension.lowercased()
        guard codeEndings.contains("." + ext) else { return false }
        let r = NSRange(path.startIndex..., in: path)
        return notCodeFolder.firstMatch(in: path, range: r) == nil && notCodeFile.firstMatch(in: path, range: r) == nil
    }
    private static let codeEndings: Set<String> = [".ts", ".tsx", ".js", ".jsx", ".mjs", ".cjs", ".mts", ".cts", ".py", ".swift", ".go", ".rs", ".vue",
                                              ".svelte", ".kt", ".java", ".rb", ".php", ".dart", ".sql"]
    private static let notCodeFolderRule = #"(^|\/)(node_modules|dist|build|out|\.next|\.nuxt|\.svelte-kit|\.output|coverage|vendor|__pycache__|\.venv|venv|env|site-packages|Pods|DerivedData|\.build|archive|archives|docs|\.turbo|\.vercel|\.wrangler|generated|__generated__|third_party|bower_components)\/"#  // not UI text: folder names
    private static let notCodeFileRule = #"\.min\.(js|css)$|\.d\.ts$|\.bundle\.js$|-lock\.|\.map$|(^|\/)(Package\.swift|setup\.py)$"#  // not UI text: file names
    private static let notCodeFolder = try! NSRegularExpression(pattern: notCodeFolderRule, options: [.caseInsensitive])
    private static let notCodeFile = try! NSRegularExpression(pattern: notCodeFileRule, options: [.caseInsensitive])
    static let containers: Set<String> = ["apps", "packages", "Packages", "src", "Sources", "services", "lib", "libs", "modules",
                                          "docs", "app", "web", "functions", "workers"]
}

// MARK: - Commit classes, by explicit rules

/// Sorts a commit into the Flow Framework's four kinds of work, or one of three of the board's own, by explicit rules
/// applied in order; the first one that fires wins.
///   · feature: new value a user can use · defect: fixing what was wrong · risk: security, privacy, compliance ·
///     debt: refactoring, performance, build and CI, dependencies, tests, tooling.
///   · process: hand-over notes, logs, release notes, incident write-ups, plans, strategy, research, audits, version
///     bumps. Coordination around delivery, not a Flow Framework item.
///   · pending: product files changed, but the subject does not say which of the four it is; shown apart, never guessed.
///   · unsorted: no files changed and no rule matched; shown with pending, never guessed.
/// The class is given as WorkClass's raw value, the word the board's explanations are kept under.
enum CommitClass {
    static let unsorted = "未归类"  // not UI text: a class's key; WorkClass(label:) shows it as pending

    static func of(_ subject: String, _ files: [String]) -> String {
        let s = subject.trimmingCharacters(in: .whitespacesAndNewlines)
        let type = conventional(s)?.lowercased() ?? ""
        let record = files.map(isRecord)
        let allRecords = !files.isEmpty && !record.contains(false)
        // Whether it is process work is decided by the files first, whatever the prefix says.
        if allRecords { return WorkClass.process.rawValue }
        if type == "docs" || type == "doc" {
            if !files.isEmpty && !record.contains(true) { return WorkClass.feature.rawValue }  // product documentation
            return WorkClass.process.rawValue
        }
        if processTypes.contains(type) {
            if !files.isEmpty && !zip(files, record).contains(where: { $0.1 || $0.0.hasSuffix(".md") }) { return WorkClass.pending.rawValue }
            return WorkClass.process.rawValue
        }
        if type == "security" || (["fix", "feat", "chore"].contains(type) && found(risk, s)) { return WorkClass.risk.rawValue }
        if featureTypes.contains(type) { return WorkClass.feature.rawValue }
        if ["fix", "hotfix", "revert"].contains(type) || s.lowercased().hasPrefix("revert") { return WorkClass.defect.rawValue }
        if debtTypes.contains(type) { return WorkClass.debt.rawValue }
        // No conventional prefix: words in the subject.
        if found(risk, s) { return WorkClass.risk.rawValue }
        if found(fixWords, s) { return WorkClass.defect.rawValue }
        if found(addWords, s) { return WorkClass.feature.rawValue }
        if found(debtWords, s) { return WorkClass.debt.rawValue }
        // Mixed files and no prefix: process work when most of the files are records.
        if record.filter({ $0 }).count * 2 > files.count { return WorkClass.process.rawValue }
        return files.isEmpty ? unsorted : WorkClass.pending.rawValue
    }

    /// A record file: hand-over notes and changelogs (as documents, so Changelog.swift is not one), and the files
    /// under the usual record folders and under docs/ design, spec, product, engineering and marketing, the plan file
    /// (docs/versions.json) and the proof under evidence/.
    static func isRecord(_ path: String) -> Bool { found(recordPath, path) }

    /// The type of a conventional subject (`fix(search)!: …`), Latin letters or two to four Chinese characters.
    static func conventional(_ s: String) -> String? {
        guard let m = conventionalForm.firstMatch(in: s, range: NSRange(s.startIndex..., in: s)), let r = Range(m.range(at: 1), in: s) else { return nil }
        return String(s[r])
    }

    private static func found(_ re: NSRegularExpression, _ s: String) -> Bool {
        re.firstMatch(in: s, range: NSRange(s.startIndex..., in: s)) != nil
    }
    private static func rule(_ p: String, _ o: NSRegularExpression.Options = .caseInsensitive) -> NSRegularExpression { try! NSRegularExpression(pattern: p, options: o) }
    // The patterns hold words commit subjects are written with, Chinese ones among them; none is UI text.
    private static let risk = rule(#"secur|安全|漏洞|vuln|cve-|xss|csrf|inject|注入|越权|权限绕过|privacy|隐私|pdpa|gdpr|合规|complian|secret|密钥泄|leak"#)  // not UI text: subject words
    private static let recordPath = rule(#"(^|/)(CHANGELOG|交接)[^/.]*(\.(md|markdown|txt))?$"#  // not UI text: folder and file names
        + #"|(^|/)(releases|incidents|strategy|research|audit|audits|decisions|planning|archive|交接|调研|研究)/"#  // not UI text: folder names
        + #"|(^|/)docs/(design|specs?|product|engineering|marketing)/"#  // not UI text: folder names
        + #"|(^|/)docs/versions\.json$|(^|/)evidence/"#)  // not UI text: the plan file and the folder of proof the plan rule asks for
    private static let conventionalForm = rule(#"^([A-Za-z]+|[\u4e00-\u9fff]{2,4})(\([^)]*\))?!?\s*[:：]\s*"#, [])  // not UI text: subject form
    private static let fixWords = rule(#"修复|修正|\bfix|bug|报错|崩溃"#)  // not UI text: subject words
    private static let addWords = rule(#"新增|增加|实现|支持|上线|\badd\b|implement|feature"#)  // not UI text: subject words
    private static let debtWords = rule(#"重构|优化|升级依赖|refactor|cleanup|清理"#)  // not UI text: subject words
    private static let debtTypes: Set<String> = ["perf", "refactor", "build", "ci", "chore", "deps", "style", "test", "tests", "lint", "infra"]
    private static let processTypes: Set<String> = ["release", "log", "plan", "research", "audit", "record", "记录", "文档", "研究", "调研", "交接"]  // not UI text: subject types
    private static let featureTypes: Set<String> = ["feat", "copy", "content", "ui", "ux"]
}
