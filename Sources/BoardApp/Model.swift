import Foundation
import Observation
import AppKit
import SwiftUI
import CoreServices

// MARK: - Paths

enum Paths {
    static let home = FileManager.default.homeDirectoryForCurrentUser.path

    /// The settings domain of the installed app (build-app.sh gives it this bundle identifier). The commands in bin/
    /// read the same values (board-statusline from the preferences file, the others with `defaults read`), so the app
    /// and the commands always agree on the folders.
    static let settingsDomain = "io.wayjet.waylook"
    enum Setting: String { case projectsFolder, dataFolder, profilesFolder, planFolder, ruleRepos }
    /// A folder the user set (`~` allowed). It is read from the app's settings domain by name, so the installed app
    /// and a bare binary run from .build read the same settings.
    static func setting(_ s: Setting) -> String? {
        guard let v = CFPreferencesCopyAppValue(s.rawValue as CFString, settingsDomain as CFString) as? String,
              !v.trimmingCharacters(in: .whitespaces).isEmpty else { return nil }
        return (v as NSString).expandingTildeInPath
    }
    /// Names the user listed in a setting (an array of strings); empty when not set.
    static func names(_ s: Setting) -> [String] {
        guard let v = CFPreferencesCopyAppValue(s.rawValue as CFString, settingsDomain as CFString) as? [String] else { return [] }
        return v.filter { !$0.isEmpty && !$0.contains("/") }
    }
    static func set(_ s: Setting, _ path: String?) {
        CFPreferencesSetAppValue(s.rawValue as CFString, path as CFString?, settingsDomain as CFString)
        CFPreferencesAppSynchronize(settingsDomain as CFString)
    }

    /// Stands in for the projects folder until the user has chosen one: a system folder that is always empty, so
    /// no repository is listed and no path counts as inside a project.
    static let noProjects = "/var/empty"
    /// The folder whose git repositories the board shows (set in Settings, or asked the first time the app opens).
    static let dev = setting(.projectsFolder) ?? noProjects
    /// The board's own data: task cards, findings, the health record, caches. Outside every project repo, so none
    /// of it becomes a commit.
    static let data = setting(.dataFolder) ?? home + "/Library/Application Support/WayLook"
    /// Folder holding arch_scan.mjs, the plan rules and the bin tools: the copy packed inside the app
    /// (Contents/Resources/scripts) when there is one, so they always match the app's own code; else the repository
    /// the app was built from, found by looking upward from the app's own location. An app with neither gets the
    /// folder it sits in, where they are missing.
    static let appDir = packed ?? sourceRoot ?? Bundle.main.bundleURL.deletingLastPathComponent().path
    private static let packed: String? = {
        guard let dir = Bundle.main.resourceURL?.appendingPathComponent("scripts").path else { return nil }
        return FileManager.default.fileExists(atPath: dir + "/arch_scan.mjs") ? dir : nil
    }()
    /// The app runs from <repository>/build/WayLook.app/Contents/MacOS/BoardApp (or .build/release/BoardApp):
    /// the first folder above it that holds arch_scan.mjs.
    private static let sourceRoot: String? = {
        guard var dir = Bundle.main.executableURL?.resolvingSymlinksInPath().deletingLastPathComponent() else { return nil }
        for _ in 0..<6 {
            if FileManager.default.fileExists(atPath: dir.appendingPathComponent("arch_scan.mjs").path) { return dir.path }
            dir.deleteLastPathComponent()
        }
        return nil
    }()
    static let projects = realPath(home + "/.claude/projects")
    /// Task cards written by AI sessions with bin/board-card.
    static let live = data + "/live"
    /// One subfolder per extra Claude account, each with its own .claude (an account started with
    /// CLAUDE_CONFIG_DIR); nil when the user has not set one.
    static let profiles = setting(.profilesFolder)
    /// The names the board gives accounts itself: the one in ~/.claude, and on the usage page Codex and the column for
    /// conversations no account was seen for.
    static let ownAccountIDs: Set<String> = ["default", FlowGraph.codex, DayPart.unknown]
    /// The id of the account in a folder under the profiles folder: the folder's name, or, for a folder named exactly
    /// as one of `ownAccountIDs`, that name with a "/" on the end. No folder name has a "/", so no two accounts share
    /// an id; every other folder's id is just its name.
    static func accountID(folder name: String) -> String { ownAccountIDs.contains(name) ? name + "/" : name }
    /// A path as the board shows it: inside the home folder as ~/….
    static func shown(_ p: String) -> String {
        p == home ? "~" : p.hasPrefix(home + "/") ? "~" + p.dropFirst(home.count) : p
    }
    /// Inside the board's own data folder (task cards, findings, the health record, caches and the status line backup).
    static func inData(_ p: String) -> Bool { p == data || p.hasPrefix(data + "/") }
    /// When a file was last changed; nil when it is not there. One `stat`: FileManager's attributes also read the
    /// extended attributes, which is more work.
    static func changed(_ p: String) -> Double? {
        var st = stat()
        guard stat(p, &st) == 0 else { return nil }
        return Double(st.st_mtimespec.tv_sec) + Double(st.st_mtimespec.tv_nsec) / 1e9
    }
    static var sessionDirs: [(profile: String, path: String)] {
        var out: [(String, String)] = [("default", home + "/.claude/sessions")]
        let root = profiles ?? ""
        for p in (root.isEmpty ? [] : (try? FileManager.default.contentsOfDirectory(atPath: root)) ?? []).sorted() where !p.hasPrefix(".") {
            out.append((Paths.accountID(folder: p), root + "/\(p)/.claude/sessions"))
        }
        return out.filter { FileManager.default.fileExists(atPath: $0.1) }
    }
    /// The version-plan rules and their checks (the rules document, the schema and examples, plan-check.mjs,
    /// contract-status.mjs): the copy that comes with the app, unless a folder is set (`planFolder`, no switch in
    /// Settings: for using a copy kept somewhere else).
    static let planDir = setting(.planFolder) ?? appDir + "/plan/version"
    /// The contract calculator: progress, health and what waits for the user, per version.
    static let contractStatus = planDir + "/contract-status.mjs"
    static var node: String? {
        let nvm = home + "/.nvm/versions/node"
        let fromNvm = ((try? FileManager.default.contentsOfDirectory(atPath: nvm)) ?? [])
            .sorted { $0.localizedStandardCompare($1) == .orderedDescending }.map { nvm + "/\($0)/bin/node" }
        return (fromNvm + ["/opt/homebrew/bin/node", "/usr/local/bin/node", "/usr/bin/node"]).first { FileManager.default.isExecutableFile(atPath: $0) }
    }
}

/// realpath(3). NSString.resolvingSymlinksInPath strips the leading "/private" (as from the system temp folder),
/// but FSEvents reports paths with it, and prefix matching then silently fails.
func realPath(_ p: String) -> String {
    guard let r = realpath(p, nil) else { return p }
    defer { free(r) }
    return String(cString: r)
}

// MARK: - FSEvents: push, not poll

final class FSWatcher {
    private var stream: FSEventStreamRef?
    private let handler: ([String]) -> Void

    init(paths: [String], latency: Double = 0.1, handler: @escaping ([String]) -> Void) {
        self.handler = handler
        guard !paths.isEmpty else { return }
        var ctx = FSEventStreamContext(version: 0, info: Unmanaged.passUnretained(self).toOpaque(), retain: nil, release: nil, copyDescription: nil)
        let cb: FSEventStreamCallback = { _, info, _, eventPaths, _, _ in
            guard let info else { return }
            let me = Unmanaged<FSWatcher>.fromOpaque(info).takeUnretainedValue()
            let arr = Unmanaged<CFArray>.fromOpaque(eventPaths).takeUnretainedValue() as? [String] ?? []
            me.handler(arr)
        }
        let flags = UInt32(kFSEventStreamCreateFlagFileEvents | kFSEventStreamCreateFlagUseCFTypes | kFSEventStreamCreateFlagNoDefer)
        stream = FSEventStreamCreate(nil, cb, &ctx, paths as CFArray, FSEventStreamEventId(kFSEventStreamEventIdSinceNow), latency, flags)
        if let stream {
            FSEventStreamSetDispatchQueue(stream, .main)
            FSEventStreamStart(stream)
        }
    }

    deinit {
        if let s = stream { FSEventStreamStop(s); FSEventStreamInvalidate(s); FSEventStreamRelease(s) }
    }
}

// MARK: - Process helpers

enum ProcInfo {
    static let lstart: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX"); f.timeZone = TimeZone(identifier: "UTC")
        f.dateFormat = "EEE MMM d HH:mm:ss yyyy"
        return f
    }()

    static func startTime(_ pid: Int32) -> Date? {
        var kp = kinfo_proc()
        var size = MemoryLayout<kinfo_proc>.stride
        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, pid]
        guard sysctl(&mib, u_int(mib.count), &kp, &size, nil, 0) == 0, size > 0 else { return nil }
        let tv = kp.kp_proc.p_un.__p_starttime
        return Date(timeIntervalSince1970: TimeInterval(tv.tv_sec) + TimeInterval(tv.tv_usec) / 1e6)
    }

    /// Alive = the pid exists AND it is the same process Claude Code recorded (pids get reused).
    static func alive(pid: Int32, lstartText: String?) -> Bool {
        guard pid > 0 else { return false }
        if kill(pid, 0) != 0 && errno != EPERM { return false }
        guard let t = lstartText, let want = lstart.date(from: t.split(separator: " ").joined(separator: " ")),
              let got = startTime(pid) else { return true }
        return abs(want.timeIntervalSince(got)) < 2
    }
}

enum Shell {
    /// What a program printed, or nil when it failed, was missing, or did not answer in time. Not for the main thread.
    static func run(_ exe: String, _ args: [String]) -> String? {
        Command.run(exe, args, timeout: 20).text
    }

    static func repoName(commonDir: String) -> String {
        let top = commonDir.hasSuffix("/.git") ? (commonDir as NSString).deletingLastPathComponent : commonDir
        return (top as NSString).lastPathComponent
    }
}

// MARK: - Transcript tail (incremental: only new bytes are read)

final class TranscriptTail {
    let path: String
    private var offset: UInt64
    private var carry = Data()
    private var skipPartialFirstLine: Bool
    /// Where in the file the lines read here begin; 0 when it was read from the top. What lies before is for LookBack.
    private(set) var start: UInt64

    init(path: String) {
        self.path = path
        let size = ((try? FileManager.default.attributesOfItem(atPath: path))?[.size] as? NSNumber)?.uint64Value ?? 0
        let backfill: UInt64 = 300_000      // how much of the end is read at first
        offset = size > backfill ? size - backfill : 0
        skipPartialFirstLine = offset > 0
        start = offset
    }

    func readNew() -> [[String: Any]] {
        guard let h = FileHandle(forReadingAtPath: path) else { return [] }
        defer { try? h.close() }
        let size = (try? h.seekToEnd()) ?? 0
        if size < offset { offset = 0; carry = Data(); start = 0 }
        guard size > offset else { return [] }
        try? h.seek(toOffset: offset)
        var data = carry + ((try? h.readToEnd()) ?? Data())
        offset = size
        if skipPartialFirstLine, let nl = data.firstIndex(of: 0x0A) {
            start += UInt64(data.distance(from: data.startIndex, to: nl) + 1)
            data = Data(data[data.index(after: nl)...])
            skipPartialFirstLine = false
        }
        var parts = data.split(separator: 0x0A, omittingEmptySubsequences: false)
        carry = parts.isEmpty ? Data() : Data(parts.removeLast())
        return parts.compactMap { try? JSONSerialization.jsonObject(with: Data($0)) as? [String: Any] }
    }
}

// MARK: - What the AI is doing, in plain words

func oneLine(_ s: String, _ n: Int) -> String {
    let t = s.replacingOccurrences(of: "\n", with: " ").trimmingCharacters(in: .whitespaces)
    return t.count > n ? String(t.prefix(n)) + "…" : t
}

/// Markdown read as a person would see it: no **, backticks, heading marks, table bars or link syntax.
func plainText(_ s: String) -> String {
    var t = s
    for (p, r) in [(#"\[([^\]]+)\]\([^)]+\)"#, "$1"), (#"\*\*|__|`"#, ""), (#"(?m)^\s{0,3}#{1,6}\s*"#, ""), (#"(?m)^\s*[-*>]\s+"#, ""), (#"\|"#, " "), (#":?-{3,}:?"#, "")] {
        t = t.replacingOccurrences(of: p, with: r, options: .regularExpression)
    }
    return t.replacingOccurrences(of: #"\s{2,}"#, with: " ", options: .regularExpression)
}

func describe(tool name: String, input: [String: Any]) -> (icon: String, verb: String, object: String) {
    func base(_ v: Any?) -> String { ((v as? String) ?? "").split(separator: "/").last.map(String.init) ?? "" }
    func short(_ v: Any?, _ n: Int = 60) -> String { oneLine((v as? String) ?? "", n) }
    switch name {
    case "Read": return ("doc.text", L("读"), base(input["file_path"]))
    case "Edit", "MultiEdit": return ("pencil", L("改"), base(input["file_path"]))
    case "Write": return ("square.and.pencil", L("写"), base(input["file_path"]))
    case "NotebookEdit": return ("pencil", L("改"), base(input["notebook_path"]))
    case "Bash": return ("terminal", L("命令"), short(input["description"] ?? input["command"]))
    case "Grep", "Glob": return ("magnifyingglass", L("搜索"), short(input["pattern"], 40))
    case "Agent", "Task": return ("person.2", L("派子代理"), short(input["description"]))
    case "WebSearch": return ("globe", L("搜网页"), short(input["query"]))
    case "WebFetch": return ("globe", L("读网页"), URL(string: (input["url"] as? String) ?? "")?.host ?? "")
    case "Skill": return ("book", L("用技能"), short(input["skill"], 40))
    case "TodoWrite", "TaskCreate", "TaskUpdate": return ("checklist", L("更新任务清单"), "")
    case "ToolSearch": return ("wrench.and.screwdriver", L("加载工具"), "")
    case "AskUserQuestion": return ("questionmark.bubble", L("在问你问题"), "")
    case "Artifact": return ("doc.richtext", L("发布页面"), "")
    default:
        if name.hasPrefix("mcp__memory") { return ("brain", L("读写记忆"), "") }
        if name.hasPrefix("mcp__") {
            let parts = name.split(separator: "_").filter { !$0.isEmpty }
            return ("puzzlepiece.extension", L("调用"), parts.count > 1 ? String(parts[1]) : name)
        }
        return ("gearshape", name, "")
    }
}

// MARK: - Work classes (Flow Framework + Process & records), colours chosen for contrast and distance

enum WorkClass: String, CaseIterable, Identifiable {
    case feature = "特性", defect = "缺陷", risk = "风险", debt = "债务", pending = "交付·类型待定", process = "过程与记录"  // not UI text: glossary keys, also the class names CommitFeed gives
    var id: String { rawValue }
    /// The class's name on the pages. `rawValue` stays as it is: the key of its explanation and the classifier's word.
    var title: String {
        switch self {
        case .feature: return L("特性")
        case .defect: return L("缺陷")
        case .risk: return L("风险")
        case .debt: return L("债务")
        case .pending: return L("交付·类型待定")
        case .process: return L("过程与记录")
        }
    }
    /// Each hue stays at least ΔE 15 (normal vision) from the waiting colour.
    /// Process is a neutral gray: colour on a bar means delivery, gray means overhead.
    var color: Color {
        switch self {
        case .feature: return .hex(0x3f86ee)
        case .defect: return .hex(0xdb5aa0)
        case .risk: return .hex(0x9178e6)
        case .debt: return .hex(0x1ea2b0)
        case .pending: return .hex(0x8fa03a)
        case .process: return .hex(0x6f6a64)
        }
    }
    init(label: String) { self = WorkClass(rawValue: label) ?? .pending }
}

extension NSColor {
    convenience init(hex: UInt32) {
        self.init(srgbRed: CGFloat((hex >> 16) & 0xff) / 255, green: CGFloat((hex >> 8) & 0xff) / 255, blue: CGFloat(hex & 0xff) / 255, alpha: 1)
    }
}

extension Color {
    /// A colour written as 0xRRGGBB. The windows that use these colours are drawn dark only (see the note on
    /// SettingsView in LoginItem.swift), so each colour is the one for the dark look.
    static func hex(_ v: UInt32) -> Color { Color(nsColor: NSColor(hex: v)) }
    /// Working is the normal state, so it stays neutral (like macOS's own progress indicators);
    /// waiting for the user is the one warm accent on screen.
    static let busyHex: UInt32 = 0xd1d1d6
    static let busy = hex(busyHex)
    static let wait = hex(0xf08a4b)
}

// MARK: - Live sessions

struct Action: Identifiable, Equatable {
    let id: String
    let time: Date
    let icon: String
    let verb: String      // the shown verb, in the page's language
    let object: String    // file name, command description, message text
    var path: String? = nil   // full file path for file tools, used for the scope check
    /// What the step did, from the tool's name. Decisions read this, never `verb`, which is a shown word.
    var act: Act = .other
    var text: String { object.isEmpty ? verb : verb + " " + object }
    var writes: Bool { act == .edit || act == .write }
}

/// A plan-progress line the AI wrote itself, e.g. `第 3/7 项（数据导入）` (item 3/7 (data import)).
struct ProgressLine: Equatable {
    let index: Int
    let total: Int
    let label: String
    let offTrack: Bool?      // true: says `跑偏` (off track) / `计划外` (off plan) something; false: says `没有跑偏` (not off track); nil: says neither
    let time: Date
}

/// What the AI declared with bin/board-card. Every field optional: a half-filled card still shows what it has.
struct TaskCard: Decodable, Equatable {
    struct Step: Decodable, Equatable { let name: String; let status: String? }
    struct Check: Decodable, Equatable { let text: String; let done: Bool? }
    struct Ref: Decodable, Equatable { let name: String; let point: String?; let url: String? }
    struct Plan: Decodable, Equatable { let inPlan: Bool?; let ref: String?; let whyOff: String?; let item: String? }
    let session: String
    let project: String?
    let channel: String?
    /// As written on the card, which may be another name for one of the seven types; `type` gives the type itself.
    let rawType: String?
    let title: String?
    let problem: String?
    let ask: String?
    let plan: Plan?
    let steps: [Step]?
    let acceptance: [Check]?
    let references: [Ref]?
    let scopePaths: [String]?
    let updated: String?

    enum CodingKeys: String, CodingKey {
        case session, project, channel, rawType = "type", title, problem, ask, plan, steps, acceptance, references, scopePaths, updated
    }

    /// AIs write the cards. A field in an unexpected shape costs that field, never the whole card: a dropped card
    /// would make the board report a missing card for a session that has one.
    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        func get<T: Decodable>(_ k: CodingKeys) -> T? { (try? c.decodeIfPresent(T.self, forKey: k)) ?? nil }
        /// A list whose entries may be plain words instead of objects.
        func list<T: Decodable>(_ k: CodingKeys, _ word: (String) -> T) -> [T]? {
            guard let all: [Entry<T>] = get(k) else { return nil }
            return all.compactMap { $0.full ?? $0.word.map(word) }
        }
        session = try c.decode(String.self, forKey: .session)
        project = get(.project); channel = get(.channel); rawType = get(.rawType); title = get(.title); problem = get(.problem); ask = get(.ask)
        plan = get(.plan); scopePaths = get(.scopePaths); updated = get(.updated)
        steps = list(.steps) { Step(name: $0, status: nil) }
        acceptance = list(.acceptance) { Check(text: $0, done: nil) }
        references = list(.references) { Ref(name: $0, point: nil, url: nil) }
    }
    private struct Entry<T: Decodable>: Decodable {
        let full: T?, word: String?
        init(from d: Decoder) throws { full = try? T(from: d); word = full == nil ? try? d.singleValueContainer().decode(String.self) : nil }
    }

    /// The seven work types; same table as bin/board-card's TYPE_ALIASES.
    /// What a task card says is data: the names below are matched, never shown as they are (`typeTitle` is).
    static let typeAliases: [String: String] = [
        "新增功能": "新增功能", "新增": "新增功能", "新模块": "新增功能", "新功能": "新增功能",  // not UI text: types as written in a task card
        "升级功能": "升级·功能", "功能升级": "升级·功能",  // not UI text: same as above
        "升级体验": "升级·体验", "体验升级": "升级·体验", "体验优化": "升级·体验",  // not UI text: same as above
        "修bug": "修 bug", "bug修复": "修 bug", "修复bug": "修 bug", "缺陷修复": "修 bug", "修缺陷": "修 bug",  // not UI text: same as above
        "修漏洞": "修漏洞", "漏洞修复": "修漏洞", "风险加固": "修漏洞", "安全加固": "修漏洞", "安全修复": "修漏洞",  // not UI text: same as above
        "优化": "优化", "技术债": "优化", "性能优化": "优化", "重构": "优化",  // not UI text: same as above
        "过程与记录": "过程与记录",  // not UI text: same as above
    ]
    /// The seven types as shown, in the pages' language; a type outside them as the card wrote it.
    static func typeTitle(_ t: String) -> String {
        switch t {
        case "新增功能": return L("新增功能")  // not UI text: the left side is a type as written in a task card
        case "升级·功能": return L("升级·功能")  // not UI text: same as above
        case "升级·体验": return L("升级·体验")  // not UI text: same as above
        case "修 bug": return L("修 bug")  // not UI text: same as above
        case "修漏洞": return L("修漏洞")  // not UI text: same as above
        case "优化": return L("优化")  // not UI text: same as above
        case "过程与记录": return L("过程与记录")  // not UI text: same as above
        default: return t
        }
    }
    static func canonicalType(_ t: String?) -> String? {
        guard let t, !t.isEmpty else { return nil }
        let key = t.lowercased().replacingOccurrences(of: #"[\s·・•.\-_/]"#, with: "", options: .regularExpression)
        return typeAliases[key] ?? t
    }
    /// The work type as one of the seven; an unknown name is shown as written.
    var type: String? { Self.canonicalType(rawType) }

    var updatedAt: Date? { updated.flatMap { ISO8601DateFormatter().date(from: $0) } }
    var currentStep: (index: Int, name: String)? {
        guard let st = steps else { return nil }
        if let i = st.firstIndex(where: { $0.status == "doing" }) { return (i + 1, st[i].name) }
        if let i = st.firstIndex(where: { $0.status != "done" }) { return (i + 1, st[i].name) }
        return nil
    }
    /// Map the declared work type onto the commit classes, so one colour language runs through the app.
    var workClass: WorkClass? {
        // Colours stay on the commit classes; the seven types have none of their own.
        switch type ?? "" {
        case "新增功能", "升级·功能", "升级·体验": return .feature  // not UI text: types as written in a task card
        case "修 bug": return .defect  // not UI text: same as above
        case "修漏洞": return .risk  // not UI text: same as above
        case "优化": return .debt  // not UI text: same as above
        case "过程与记录": return .process  // not UI text: same as above
        default: return nil
        }
    }
}

@Observable final class LiveSession: Identifiable {
    let id: String
    let pid: Int32
    let sessionId: String
    let profile: String
    var cwd = ""
    var repo = ""
    var title = ""
    /// The title for the page. An untitled session keeps SessionFile.unnamed as its title (other code compares with
    /// it); only what the page shows follows the language.
    var shownTitle: String { title == SessionFile.unnamed ? L("未命名") : title }
    var busy = false
    var statusSince = Date()
    /// What the status file itself says; `busy` / `statusSince` are this corrected by an open question.
    @ObservationIgnored var fileBusy = false
    @ObservationIgnored var fileSince = Date()
    @ObservationIgnored var question: OpenQuestion?
    /// What Claude's status file says it is waiting for (「permission prompt」), nil while it is not waiting. And for
    /// saying what the yes is for: the tool calls the transcript has shown and no result has come back for, the id of the
    /// open question when it is a permission one, and the wait the transcript has already answered (Approval.swift).
    @ObservationIgnored var fileWaitingFor: String?
    @ObservationIgnored var calls: [Approval.Call] = []
    @ObservationIgnored var asking: String?
    @ObservationIgnored var answeredWait: Date?
    @ObservationIgnored var saidBeforeAsking: String?
    /// The words the board put in the last-said line for a permission question, so it knows them again without reading them.
    @ObservationIgnored var approvalNote: String?
    @ObservationIgnored var unshown = Unshown()
    var entry = ""
    var actions: [Action] = []
    /// The files it wrote, kept apart from `actions`: those hold the last forty of every kind, so commands can
    /// push a write out of them (ArchSeen).
    var wrote: [Action] = []
    var current: Action?
    /// The AI's most recent message, kept longer than the one-line action, so a waiting session shows what it stopped on.
    var lastSaid: String?
    /// The user's latest real instruction (not compaction summaries or bare screenshots).
    var lastAsk: String?
    var lastAskAt: Date?
    var progress: ProgressLine?
    /// Working directory from the newest transcript record; it follows the session when it moves into a repo.
    var liveCwd: String?
    /// Top-level folders in the projects folder that recent file tools touched, newest last.
    var recentTops: [String] = []
    @ObservationIgnored var tail: TranscriptTail?

    init(id: String, pid: Int32, sessionId: String, profile: String) {
        self.id = id; self.pid = pid; self.sessionId = sessionId; self.profile = profile
    }

    func waitingMinutes(at now: Date) -> Double { busy ? 0 : now.timeIntervalSince(statusSince) / 60 }
    /// Quiet for two hours. Not with a question still open: a question asked late at night stays in the waiting group and the
    /// menu bar number in the morning, not in the grey list that cannot be clicked.
    func isStale(at now: Date) -> Bool { waitingMinutes(at: now) > 120 && question == nil }
    var entryText: String { entry == "claude-desktop" ? L("桌面版") : entry == "claude-vscode" ? "VS Code" : entry == Codex.entry ? "Codex" : (entry.isEmpty ? L("终端") : entry) }
    var isCodex: Bool { entry == Codex.entry }

    /// On a language switch: back to how it was before its record was read, for what the board put into words while reading it (each
    /// action's verb, the approval line, a question's count). AppModel.relocalize then reads the record again.
    /// What is the same in every language stays: what the AI said before it had to ask, the wait the record already
    /// answered, the user's last words, the progress it reported, where it works, and the files it wrote (`wrote` reaches
    /// further back than the record read again; the same write read twice is counted once, ArchSeen.writes).
    func forgetWords() {
        tail = nil; unshown = Unshown(); actions = []; current = nil; recentTops = []
        question = nil; calls = []; asking = nil; approvalNote = nil
    }
}

// MARK: - Repositories

struct Commit: Identifiable, Equatable {
    let id: String
    let time: Date
    let subject: String
    let cls: WorkClass
    let files: Int
    let areas: [String]     // parts of the repo it touched, most first
    let code: Bool             // it changed at least one code file
}

/// Same rule as CommitFeed.area, for a path a session wrote: the top folder, one level deeper under container folders.
func codeArea(_ rel: String) -> String {
    let parts = rel.split(separator: "/").map(String.init)
    if parts.count >= 3, CommitFeed.containers.contains(parts[0]) { return parts[0] + "/" + parts[1] }
    return parts.count > 1 ? parts[0] : L("（根目录）")
}

/// A folder from CommitFeed.area as the page shows it. Files at the top come as `（根目录）` ((root)) and the commit
/// list groups by it, so the value stays; only what the page shows follows the language.
func areaTitle(_ a: String) -> String { a == CommitFeed.root ? L("（根目录）") : a }

struct WeekBucket: Identifiable {
    let id: Int          // 0 = the last 7 days
    let start: Date
    var counts: [WorkClass: Int] = [:]
    var total: Int { counts.values.reduce(0, +) }
    /// nil when the week has fewer than 10 commits: too few for a share to mean anything.
    var processPct: Int? { total >= 10 ? Int((Double(counts[.process] ?? 0) / Double(total) * 100).rounded()) : nil }
    var label: String { let c = Calendar.current.dateComponents([.month, .day], from: start); return "\(c.month ?? 0)/\(c.day ?? 0)" }
}

/// Output of contract-status.mjs (one project's version contract, computed from the file + git).
struct ContractStatus: Decodable, Equatable {
    struct Item: Decodable, Equatable { let id: String; let title: String }
    struct Progress: Decodable, Equatable { let delivered: Int; let denom: Int; let accepted: Int; let cut: Int? }   // shown through PlanCount only
    /// `kind` is the calculator's own code for the reason (versions-lib.mjs, e.g. "review"); the board decides by it, never by `text`.
    struct Reason: Decodable, Equatable { let level: String; let text: String; let kind: String? }
    struct Active: Decodable, Equatable {
        let id: String; let title: String?; let deadline: String?; let daysLeft: Int?
        let progress: Progress; let doing: [Item]; let todo: [Item]; let awaiting: [Item]
        let itemIds: [String]; let reasons: [Reason]?
    }
    struct Draft: Decodable, Equatable { let id: String; let title: String?; let items: Int; let itemIds: [String] }
    let mode: String?
    let modeZh: String?
    let active: Active?
    let draft: Draft?
}

/// Which plan item a commit message names, by the contract's own rule (「feat(X1): …」, 「[X1]」).
func planItem(in subject: String, ids: [String]) -> String? {
    guard !ids.isEmpty else { return nil }
    let re = try! NSRegularExpression(pattern: #"[\[(（#]\s*([A-Z]{1,3}\d{1,3})\s*[\])）]?"#)  // not UI text: finds the item number in a commit message
    let ns = subject as NSString
    for m in re.matches(in: subject, range: NSRange(location: 0, length: ns.length)) {
        let id = ns.substring(with: m.range(at: 1))
        if ids.contains(id) { return id }
    }
    return nil
}

/// The plan as the user and the AI wrote it (docs/versions.json), read as-is: the declared side.
struct PlanFile: Decodable, Equatable {
    struct Item: Decodable, Equatable, Identifiable {
        let id: String; let title: String; let status: String?; let accept: [String]?; let note: String?; let evidence: String?
        /// Plain words for the status, with the plan rule that 「done」 needs evidence.
        var stateText: String {
            switch status ?? "todo" {
            case "doing": return L("在做")
            case "blocked": return L("卡住了")
            case "done": return evidence == nil ? L("说做完了，没附证据") : L("做完了，等你验收")
            case "accepted": return L("你已验收")
            case "cut": return L("已砍掉")
            default: return L("还没开始")
            }
        }
        var symbol: String {
            switch status ?? "todo" {
            case "doing": return "circle.lefthalf.filled"
            case "blocked": return "exclamationmark.circle"
            case "done": return "checkmark.circle"
            case "accepted": return "checkmark.circle.fill"
            case "cut": return "minus.circle"
            default: return "circle"
            }
        }
        /// Not delivered, the way the calculator counts it: done without evidence is not done yet.
        var unfinished: Bool {
            switch status ?? "todo" {
            case "accepted", "cut": return false
            case "done": return evidence == nil
            default: return true
            }
        }
    }
    /// One entry of a version's change record. Read field by field: an entry in an odd shape costs that entry, never the plan.
    struct Change: Decodable, Equatable {
        let on: String?, kind: String?, item: String?, by: String?, source: String?
        /// The plan rule: a change counts only with who approved it and the user's own words.
        var approved: Bool { !(by ?? "").isEmpty && !(source ?? "").isEmpty }
        enum CodingKeys: String, CodingKey { case on, kind, item, by, source }
        init(from d: Decoder) {
            let c = try? d.container(keyedBy: CodingKeys.self)
            func s(_ k: CodingKeys) -> String? { (try? c?.decodeIfPresent(String.self, forKey: k)) ?? nil }
            on = s(.on); kind = s(.kind); item = s(.item); by = s(.by); source = s(.source)
        }
    }
    struct ChangeList: Decodable, Equatable {
        let all: [Change]
        init(from d: Decoder) { all = (try? d.singleValueContainer().decode([Change].self)) ?? [] }
    }
    struct Version: Decodable, Equatable, Identifiable {
        /// The states named in `history`, as far as they can be read: a record that is not `{ "state": … }`, or a
        /// `history` that is not a list, reads as nothing rather than leaving the whole plan unread (the calculator
        /// reports a broken `history` itself).
        struct Moves: Decodable, Equatable {
            private struct One: Decodable {
                let state: String?
                enum K: String, CodingKey { case state }
                init(from d: Decoder) throws { state = (try? d.container(keyedBy: K.self)).flatMap { try? $0.decodeIfPresent(String.self, forKey: .state) } ?? nil }
            }
            let states: [String]
            init(from d: Decoder) throws {
                var out: [String] = []
                if var c = try? d.unkeyedContainer() {
                    while !c.isAtEnd { guard let one = try? c.decode(One.self) else { break }; if let s = one.state { out.append(s) } }
                }
                states = out
            }
        }
        let id: String; let title: String?; let goal: String?; let status: String?
        /// The nine states a version can be written in instead of `status`, and the record of how it moved between them.
        let state: String?; let history: Moves?
        let start: String?; let deadline: String?; let notDoing: [String]?; let items: [Item]?
        let approvedOn: String?
        let changes: ChangeList?
        /// The version's status in the four words of `status` (draft, active, released, cancelled). When only `state`
        /// is written it is folded as the plan calculator folds it (effStatus in plan/version/versions-lib.mjs): paused
        /// counts as released once `history` has reached released, otherwise as active. When both are written, `status`
        /// wins; the calculator reports the mismatch.
        var phase: String {
            if let s = status, !s.isEmpty { return s }
            switch state ?? "" {
            case "dev", "rc", "review", "rollout": return "active"
            case "paused": return (history?.states ?? []).contains("released") ? "released" : "active"
            case "released", "eol": return "released"
            case "cancelled": return "cancelled"
            default: return "draft"
            }
        }
        /// Still to be done: neither shipped nor cancelled.
        var isOpen: Bool { phase != "released" && phase != "cancelled" }
    }
    struct Parked: Decodable, Equatable { let on: String?; let idea: String?; let takenInto: String? }
    let productGoal: String?
    let versions: [Version]
    let parkingLot: [Parked]?
}

/// Where a commit stands against the plan: an item number in brackets makes it planned, then records, then incident
/// work, the rest is unplanned. Commits before the version started are not judged. The classes and the record and
/// incident patterns follow classifyCommit in plan/version/versions-lib.mjs. Two ways the calculator can still say
/// otherwise: the board takes the items of every version in progress, the calculator those of its current one; and
/// the rules of the copy in the folder the `planFolder` setting names may differ from the bundled ones.
enum PlanFit: String, CaseIterable, Identifiable {
    case planned = "计划内", unplanned = "计划外", incident = "事故处理", docs = "记录类", before = "版本开始前"  // not UI text: same names as the classes in versions-lib.mjs
    var id: String { rawValue }
    /// The name on the pages, in their language.
    var title: String {
        switch self {
        case .planned: return L("计划内")
        case .unplanned: return L("计划外")
        case .incident: return L("事故处理")
        case .docs: return L("记录类")
        case .before: return L("版本开始前")
        }
    }
}

private let reIncident = try! NSRegularExpression(pattern: #"\bP-?[01]\b|hotfix|incident|事故|止血|stopgap|回滚|\brevert\b|紧急"#, options: [.caseInsensitive])  // not UI text: recognises how commit messages are written, the same rule as in versions-lib.mjs
private let reDocs = try! NSRegularExpression(pattern: #"^(docs|doc)(\(|:|!)|^chore\((release|changelog|log)\)|交接|发布记录"#, options: [.caseInsensitive])  // not UI text: same as above
private func hits(_ re: NSRegularExpression, _ s: String) -> Bool { re.firstMatch(in: s, range: NSRange(location: 0, length: (s as NSString).length)) != nil }

/// An item number mentioned without the brackets the rule needs (「fix: X1 widget…」): still unplanned by the rule, but worth saying.
func bareItemMention(in subject: String, ids: [String]) -> String? {
    ids.first { id in subject.range(of: "(?<![A-Za-z0-9])\(id)(?![0-9])", options: .regularExpression) != nil }
}

@Observable final class RepoState: Identifiable {
    let id: String
    let name: String
    let path: String
    let commonDir: String
    var commits: [Commit] = []
    var loaded = false
    var error: String?
    /// No commits to show because they could not be read, or not yet; not because there are none.
    var commitsUnread: Bool { commits.isEmpty && (error != nil || !loaded) }
    var flashUntil: Date?
    var flashIDs: Set<String> = []
    var contract: ContractStatus?
    /// Why the numbers could not be worked out just now. What was worked out before stays on the page next to it.
    var contractError: String?
    var plan: PlanFile?
    var planError: String?
    /// The versions the plan file marks as being worked on. The plan rule allows one, but a plan can have several, and
    /// work on any of them is planned work.
    var activeVersions: [PlanFile.Version] { plan?.versions.filter { $0.phase == "active" } ?? [] }
    /// Item numbers a commit can name to count as planned: those of every version being worked on, else the
    /// calculator's version, else the next draft.
    var planIds: [String] {
        let ids = activeVersions.flatMap { $0.items ?? [] }.map(\.id)
        return ids.isEmpty ? (contract?.active?.itemIds ?? contract?.draft?.itemIds ?? []) : ids
    }
    /// An item of a version being worked on, else of the version the work is measured against.
    func planEntry(_ id: String) -> (version: PlanFile.Version, item: PlanFile.Item)? {
        for v in activeVersions + [planVersion].compactMap({ $0 }) {
            if let it = v.items?.first(where: { $0.id == id }) { return (v, it) }
        }
        return nil
    }
    /// The version the work is measured against, as written in the plan file.
    var planVersion: PlanFile.Version? {
        guard let id = contract?.active?.id ?? contract?.draft?.id else { return plan?.versions.first(where: \.isOpen) }
        return plan?.versions.first { $0.id == id }
    }
    /// Until the calculator has answered, the plan file's own word counts: an approved version must not read Draft.
    var planIsDraft: Bool { contract.map { $0.active == nil } ?? (planVersion?.phase != "active") }
    /// The day commits are judged from: the earliest start among the versions being worked on.
    var planStartDay: String? { activeVersions.compactMap(\.start).filter { dayDate($0) != nil }.min() ?? planVersion?.start }
    var planStart: Date? { planStartDay.flatMap(dayDate) }

    func fit(_ c: Commit) -> (fit: PlanFit, item: String?)? { fit(c, ids: planIds, start: planStart) }
    /// `ids` and `start` are the same for every commit: a caller judging many works them out once.
    func fit(_ c: Commit, ids: [String], start: Date?) -> (fit: PlanFit, item: String?)? {
        guard !ids.isEmpty else { return nil }
        if let st = start, c.time < st { return (.before, nil) }
        if let id = planItem(in: c.subject, ids: ids) { return (.planned, id) }
        if hits(reDocs, c.subject) { return (.docs, nil) }
        if hits(reIncident, c.subject) { return (.incident, nil) }
        return (.unplanned, nil)
    }

    /// How the commits since the version started line up with the plan: the count per class, the commits per item, the
    /// item numbers mentioned without the brackets, and how many of the commits judged name no item.
    struct PlanMix {
        var since: [Commit] = []
        var mix: [PlanFit: Int] = [:]
        var perItem: [String: [Commit]] = [:]
        var bare: [String: Int] = [:]
        /// The commits judged: planned or unplanned, and changing at least one code file.
        var relevant = 0
        /// Of those, the ones that name no item.
        var off = 0
        var offShare: Double { relevant > 0 ? Double(off) / Double(relevant) : 0 }
    }

    func planMix() -> PlanMix {
        var p = PlanMix()
        let ids = planIds, start = planStart
        p.since = commits.filter { c in start.map { c.time >= $0 } ?? true }
        for c in p.since {
            guard let f = fit(c, ids: ids, start: start) else { continue }
            p.mix[f.fit, default: 0] += 1
            if let id = f.item { p.perItem[id, default: []].append(c) }
            else if f.fit == .unplanned, let id = bareItemMention(in: c.subject, ids: ids) { p.bare[id, default: 0] += 1 }
            if c.code && (f.fit == .planned || f.fit == .unplanned) { p.relevant += 1 }
            if c.code && f.fit == .unplanned { p.off += 1 }
        }
        return p
    }

    init(name: String, path: String, commonDir: String) {
        self.id = commonDir; self.name = name; self.path = path; self.commonDir = commonDir
    }

    /// The last eight weeks by the calendar: today and the six days before it, then the seven days before those, and so
    /// on. A commit dated after today (a clock that was off) is in none.
    func weeks(at now: Date) -> [WeekBucket] {
        let cal = Calendar.current, today = cal.startOfDay(for: now)
        var b = (0..<8).map { WeekBucket(id: $0, start: cal.date(byAdding: .day, value: -($0 * 7 + 6), to: today) ?? today) }
        for c in commits {
            guard let d = cal.dateComponents([.day], from: cal.startOfDay(for: c.time), to: today).day, d >= 0 else { continue }
            if d / 7 < 8 { b[d / 7].counts[c.cls, default: 0] += 1 }
        }
        return b
    }

    /// Run the plan calculator in the background; only projects that have (or had) a contract need it.
    func loadContract() {
        guard FileManager.default.fileExists(atPath: path + "/docs/versions.json") else { contract = nil; contractError = nil; return }
        let repoPath = path
        DispatchQueue.global(qos: .utility).async {
            let r = ScriptRunner.run(Paths.contractStatus, [repoPath], cwd: repoPath, timeout: 30), out = r.text
            let dec = JSONDecoder(); dec.keyDecodingStrategy = .convertFromSnakeCase
            let c = out.flatMap { try? dec.decode(ContractStatus.self, from: Data($0.utf8)) }
            DispatchQueue.main.async {
                self.contractError = c == nil ? L("进度没算出来：") + r.trouble(L("计算进度的脚本")) + L("，一分钟后再试") : nil
                if let c, c != self.contract { withAnimation(.smooth) { self.contract = c } }
                if c == nil { DispatchQueue.main.asyncAfter(deadline: .now() + 60) { if self.contractError != nil { self.loadContract() } } }
            }
        }
    }

    /// When the plan file was last changed, as of the last read; 0 when there is none.
    @ObservationIgnored var planStamp: Double = -1
    static func stamp(_ repo: String) -> Double {
        Paths.changed(repo + "/docs/versions.json") ?? 0
    }

    func loadVersion() {
        planStamp = Self.stamp(path)
        loadContract()
        let p = path + "/docs/versions.json"
        let dec = JSONDecoder(); dec.keyDecodingStrategy = .convertFromSnakeCase
        planError = nil
        guard let d = FileManager.default.contents(atPath: p) else { plan = nil; return }
        do { plan = try dec.decode(PlanFile.self, from: d) }
        catch { plan = nil; planError = L("计划文件 docs/versions.json 读不了（格式和看板认的不一样）：\(error.localizedDescription)") }
    }
}

/// The start of the day written as yyyy-MM-dd (the first ten characters), where the Mac is now.
func dayDate(_ s: String) -> Date? { DayFormat.date(String(s.prefix(10))) }

/// Making a formatter is slow, and a page asks for the same few days once a commit: one is kept for the time zone of
/// the moment and made again when that changes. Reads go through the lock as well.
private enum DayFormat {
    private static let lock = NSLock()
    private static var kept: (zone: TimeZone, f: DateFormatter)?
    static func date(_ s: String) -> Date? {
        let zone = TimeZone.current
        lock.lock(); defer { lock.unlock() }
        if let k = kept, k.zone == zone { return k.f.date(from: s) }
        let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd"; f.locale = Locale(identifier: "en_US_POSIX"); f.timeZone = zone
        kept = (zone, f)
        return f.date(from: s)
    }
}

// MARK: - App model

enum Page: Hashable { case now, overview, usage, project(String) }

@Observable final class AppModel {
    static let shared = AppModel()

    var sessions: [LiveSession] = []
    var repos: [RepoState] = []
    var page: Page? = .now
    /// The clock for words that say how long ago. A page body that reads it is worked out again, and redrawn whole, at every
    /// move, so pages leave it to the small views that show such words (ClockText) and read `today` or `staleClock`.
    var tick = Date()
    /// Midnight today: what day-level values (days left, this week's dates) are worked out against. Moves once a day.
    var today = Calendar.current.startOfDay(for: Date())
    /// The time the lists that leave out stale conversations (quiet for two hours) are worked out at. It moves only when
    /// a conversation turns stale or stops being stale, at most one beat (2 s) late, so the result is the same as with
    /// the current time and the pages showing those lists are not worked out again at every clock move.
    var staleClock = Date()
    var notifyOn = Notify.isOn
    /// The switch is on but the system does not let the board notify (looked up at launch and when the switch is turned).
    var notifyDenied = false
    /// The last read of commits found no git on this Mac (DevTools): the overview says so once, with a way to install it.
    var gitMissing = false
    var lastEventAt: Date?
    /// The main window's page is let go (RootView draws only the window's backdrop): no window showed it for
    /// `restAfter`, or the system is short of memory. It is drawn again, at the page it was on, when the main window
    /// comes into view.
    var resting = false
    var cards: [String: TaskCard] = [:]      // by sessionId
    var selectedSession: String?        // LiveSession.id shown in the inspector
    /// Project page drill-down: which class and which plan bucket the commit list is narrowed to.
    var classFilter: WorkClass?
    var fitFilter: PlanFit?

    /// Conversations that closed with work left (KeepWork.swift), newest first.
    var closed: [ClosedWork] = []
    /// The ones of `closed` that cannot be opened again (ClosedWork.lost); nil until the first look.
    var closedLost: Set<String>?
    /// Why a session's task card file could not be read just now; the card read before stays in `cards`.
    var cardTrouble: [String: String] = [:]
    @ObservationIgnored let gate = RefreshGate()
    /// The clashes worked out at one tick (Clash.swift): every card asks, the work is done once.
    @ObservationIgnored var clashMemo: (tick: Date, list: [Clash]) = (.distantPast, [])
    @ObservationIgnored private var watchers: [FSWatcher] = []
    @ObservationIgnored private var repoNameByCwd: [String: String] = [:]
    /// One look at the disk at a time; `scanStamp` goes up with every direct reload, so a look that was already under
    /// way does not put older news over newer.
    @ObservationIgnored private var scanning = false
    @ObservationIgnored private var scanAgain = false
    @ObservationIgnored private var plansDue = false
    @ObservationIgnored private var scanStamp = 0
    @ObservationIgnored private var pendingRepos: Set<String> = []
    @ObservationIgnored var timer: Timer?
    @ObservationIgnored private var beat = 0
    @ObservationIgnored private var staleIDs: Set<String> = []
    /// Since when no window has shown the page (nil while one does), and the system's word that memory is short.
    @ObservationIgnored var pageHiddenSince: Date?
    @ObservationIgnored var memoryPressure: DispatchSourceMemoryPressure?
    @ObservationIgnored private let feedQueue: OperationQueue = {
        let q = OperationQueue(); q.maxConcurrentOperationCount = 3; return q
    }()
    static let iso: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter(); f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]; return f
    }()

    init() {
        reloadSessions()
        watchers.append(FSWatcher(paths: Paths.sessionDirs.map(\.path)) { [weak self] _ in self?.pollSessions() })
        // The first write after a quiet spell arrives at once (NoDefer); the rest are gathered for 0.75 s and read in
        // one go, not line by line.
        watchers.append(FSWatcher(paths: [Paths.projects], latency: 0.75) { [weak self] p in self?.transcriptsChanged(p) })
        if FileManager.default.fileExists(atPath: Codex.sessionsDir) {
            watchers.append(FSWatcher(paths: [Codex.sessionsDir]) { [weak self] p in self?.codexChanged(p) })
        }
        try? FileManager.default.createDirectory(atPath: Paths.live, withIntermediateDirectories: true)
        closed = ClosedStore.load()
        reloadCards()
        watchers.append(FSWatcher(paths: [realPath(Paths.live)]) { [weak self] _ in self?.reloadCards() })
        // Safety net only: catches processes that died without touching their status file. Events do the real work.
        // The clock text is minute-grained, so `tick` moves every 10 s, plus once right when a
        // new-commit highlight runs out, and only while a window can be seen. A window coming into view moves it and
        // puts the collected changes on the page (`watchVisibility`); this catches one that did so without saying.
        timer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
            guard let self else { return }
            let now = Date()
            if self.gate.seen {
                let flashEnded = self.repos.contains { r in r.flashUntil.map { $0 > self.tick && $0 <= now } ?? false }
                if now.timeIntervalSince(self.tick) >= Self.clockGap || flashEnded { self.tick = now }
                if !self.gate.waiting.isEmpty { self.gate.request { [weak self] in self?.showAll() } }
            }
            self.restOrWake(now)
            let day = Calendar.current.startOfDay(for: now)
            if day != self.today { self.today = day }
            let stale = Set(self.sessions.filter { $0.isStale(at: now) }.map(\.id))
            if stale != self.staleIDs { self.staleIDs = stale; self.staleClock = now }
            // The folder watch only knows a `docs` that was there when the board started, so a project's first draft,
            // written later, would not show until a restart. One look at a file's date each, every fifth beat.
            self.beat += 1
            self.pollSessions(plans: self.beat % 5 == 0)
            Notify.shared.check(self)
        }
        DispatchQueue.global(qos: .userInitiated).async {
            let found = Self.discoverRepos()
            DispatchQueue.main.async { self.install(found) }
        }
        watchVisibility()
        NotificationCenter.default.addObserver(forName: Lang.changed, object: nil, queue: .main) { [weak self] _ in self?.relocalize() }
    }

    // MARK: task cards

    func reloadCards() {
        let files = ((try? FileManager.default.contentsOfDirectory(atPath: Paths.live)) ?? []).filter { $0.hasSuffix(".json") }
            .compactMap { f in FileManager.default.contents(atPath: Paths.live + "/" + f).map { (name: f, data: $0) } }
        let (next, trouble) = TaskCard.readAll(files, before: cards)
        if trouble != cardTrouble { cardTrouble = trouble }
        if next != cards {
            withAnimation(Motion.move) { cards = next }
            lastEventAt = Date()
        }
    }

    func card(for s: LiveSession) -> TaskCard? { cards[s.sessionId] }

    /// Signs the session may be off course, each one checkable from data the board already has.
    /// What to do about one goes by its kind; the sentence is only shown.
    func drifts(for s: LiveSession) -> [Drift] {
        guard let c = card(for: s) else { return [] }
        var out: [Drift] = []
        if c.plan?.inPlan == false { out.append(Drift(kind: .offPlan, text: L("计划外：") + (c.plan?.whyOff ?? L("没写原因")))) }
        if let check = planCheck(for: s), !check.ok { out.append(Drift(kind: .planItem, text: check.text)) }
        if let scope = c.scopePaths, !scope.isEmpty,
           let w = s.actions.last(where: { $0.writes && $0.path != nil }), let path = w.path,
           (c.updatedAt.map { w.time >= $0 } ?? true),
           !scope.contains(where: { Self.matches(path, $0) }) {
            let file = (path as NSString).lastPathComponent
            out.append(Drift(kind: .outOfScope, text: L("在改任务卡范围外的文件：") + file, file: file))
        }
        if let at = s.lastAskAt, let up = c.updatedAt, at > up.addingTimeInterval(60), s.busy, tick.timeIntervalSince(at) > 600 {
            out.append(Drift(kind: .cardBehind, text: L("你 \(Int(tick.timeIntervalSince(at) / 60)) 分钟前发话后，任务卡还没跟着更新")))
        }
        return out
    }

    /// The same signs as sentences, for the places that only show them.
    func drift(for s: LiveSession) -> [String] { drifts(for: s).map(\.text) }

    /// The card's on-plan field checked against the project's plan file: the item number has to exist there.
    /// nil when there is nothing to check (no card, card says off-plan, or the project has no plan).
    func planCheck(for s: LiveSession) -> (ok: Bool, text: String)? {
        guard let c = card(for: s), c.plan?.inPlan == true,
              let r = repos.first(where: { $0.name == (c.project ?? s.repo) }) ?? repos.first(where: { $0.name == s.repo }),
              r.plan != nil else { return nil }
        guard let id = c.plan?.item, !id.isEmpty else {
            return (false, L("说是计划内，但没写对应计划的哪一项（\(r.name) 有计划，条目 \(r.planIds.first ?? "")…），没法核对"))
        }
        if let e = r.planEntry(id) {
            return (true, L("\(e.version.id) \(id)：\(e.item.title)"))
        }
        return (false, L("写的条目 \(id) 不在 \(r.name) 当前的计划里"))
    }

    /// What the session actually changed, read from its own file edits (not from what it says):
    /// [(project, area, number of edits)], most edited first.
    func touched(by s: LiveSession) -> [(project: String, area: String, count: Int)] {
        var counts: [String: (String, String, Int)] = [:]
        for a in s.actions where a.writes {
            guard let p = a.path else { continue }
            let repo = repos.filter { p.hasPrefix($0.path + "/") }.max { $0.path.count < $1.path.count }
            let project: String, rel: String
            if let r = repo { project = r.name; rel = String(p.dropFirst(r.path.count + 1)) }
            else if p.hasPrefix(Paths.dev + "/") {
                let rest = p.dropFirst(Paths.dev.count + 1)
                let first = rest.split(separator: "/").first.map(String.init) ?? ""
                project = Paths.inData(p) ? SessionUse.dataFolder : first  // must equal the project name repoName(forCwd:) gives; the details pane compares with it
                rel = String(rest.dropFirst(first.count + 1))
            } else { project = L("其他位置"); rel = (p as NSString).lastPathComponent }
            let area = rel.contains("/") ? codeArea(rel) : L("（根目录）")
            let key = project + "|" + area
            counts[key] = (project, area, (counts[key]?.2 ?? 0) + 1)
        }
        return counts.values.map { (project: $0.0, area: $0.1, count: $0.2) }.sorted { $0.count > $1.count }
    }

    static func matches(_ path: String, _ pattern: String) -> Bool {
        var p = pattern
        if p.hasPrefix("~/") { p = Paths.home + p.dropFirst(1) }
        if !p.hasPrefix("/") { p = "*/" + p }
        return fnmatch(p, path, 0) == 0
    }

    // MARK: derived lists (read `staleClock` so they change when a conversation turns stale)

    var busySessions: [LiveSession] { sessions.filter { $0.busy } }
    var waitingSessions: [LiveSession] {
        let now = staleClock
        return sessions.filter { !$0.busy && !$0.isStale(at: now) }.sorted { $0.statusSince < $1.statusSince }
    }
    var staleSessions: [LiveSession] { let now = staleClock; return sessions.filter { $0.isStale(at: now) } }
    func sessions(in repo: String) -> [LiveSession] {
        let now = staleClock
        return sessions.filter { $0.repo == repo && !$0.isStale(at: now) }
    }
    var visibleRepos: [RepoState] { repos.filter { !$0.commits.isEmpty || $0.error != nil || !sessions(in: $0.name).isEmpty } }
    /// What only the user can unblock, from the plan files and the live sessions: decide, supply, accept.
    /// `names`: the projects a row is about, for places that list them in their own words (not read out of `text`).
    struct Decision: Identifiable { let id: String; let repo: RepoState?; let symbol: String; let urgent: Bool; let text: String; var names: [String] = [] }
    var decisions: [Decision] {
        var out: [Decision] = []
        let now = tick
        for s in waitingSessions where s.waitingMinutes(at: now) > 15 {
            out.append(Decision(id: "wait-" + s.id, repo: repos.first { $0.name == s.repo }, symbol: "pause.circle.fill", urgent: true,
                                text: L("\(SessionUse.shown(s.repo)) 的 AI 停下来等你 \(Int(s.waitingMinutes(at: now))) 分钟了：\(cards[s.sessionId]?.title ?? s.shownTitle)")))
        }
        for r in repos {
            guard let v = r.planVersion else { continue }
            if r.planIsDraft {
                out.append(Decision(id: "draft-" + r.id, repo: r, symbol: "signature", urgent: false,
                                    text: L("\(r.name) 的 \(v.id)「\(v.title ?? "")」还是草稿，等你定版；定版前 AI 做的事都只能按草稿对照")))
            }
            for it in (r.activeVersions.isEmpty ? [v] : r.activeVersions).flatMap({ $0.items ?? [] }) {
                let st = it.status ?? "todo"
                if st == "done", it.evidence != nil {
                    out.append(Decision(id: "accept-\(r.id)-\(it.id)", repo: r, symbol: "checkmark.seal", urgent: false, text: L("\(r.name) \(it.id) 做完了，等你验收：\(it.title)")))
                } else if let n = it.note, !["done", "accepted", "cut"].contains(st) {
                    out.append(Decision(id: "need-\(r.id)-\(it.id)", repo: r, symbol: "person.fill.questionmark", urgent: false, text: "\(r.name) \(it.id) \(n)"))
                }
            }
        }
        let weekAgo = now.addingTimeInterval(-7 * 86400)
        for r in repos where r.planError != nil {
            out.append(Decision(id: "planerr-" + r.id, repo: r, symbol: "exclamationmark.triangle.fill", urgent: false, text: L("\(r.name) 的计划文件读不了，看板没法对照")))
        }
        let noPlan = repos.filter { $0.plan == nil && $0.planError == nil && ($0.commits.first?.time ?? .distantPast) > weekAgo }
        if !noPlan.isEmpty {
            // Clicking it opens the first of them, where the plan-it button is: it looks like the other rows, so it
            // acts like them.
            out.append(Decision(id: "noplan", repo: noPlan.first, symbol: "exclamationmark.triangle.fill", urgent: false,
                                text: L("\(noPlan.count) 个这周在动的项目没有写下计划，做的事无法对照：") + noPlan.prefix(6).map(\.name).joined(separator: L("、")) + (noPlan.count > 6 ? L(" 等") : ""),
                                names: noPlan.map(\.name)))
        }
        return out
    }

    /// Not one project's commits are known: a share of them would be made up.
    var commitsUnread: Bool { !repos.isEmpty && repos.allSatisfy(\.commitsUnread) }
    var quietRepoCount: Int { repos.filter { $0.loaded }.count - visibleRepos.filter { $0.loaded }.count }
    var overviewRepos: [RepoState] {
        func rank(_ r: RepoState) -> Int {
            let s = sessions(in: r.name)
            return s.contains { !$0.busy } ? 0 : (s.contains { $0.busy } ? 1 : 2)
        }
        return visibleRepos.sorted {
            let a = rank($0), b = rank($1)
            return a != b ? a < b : ($0.commits.first?.time ?? .distantPast) > ($1.commits.first?.time ?? .distantPast)
        }
    }

    // MARK: sessions

    /// Reads the disk and takes the answer in, here and now: at start-up, after a language switch, and when a Codex
    /// record not seen before appears.
    func reloadSessions() {
        scanStamp += 1
        take(SessionScan.shared.look())
    }

    /// The pages change language at once. What is drawn straight from data follows by itself; what the board
    /// put into words while reading a conversation's record does not (LiveSession.forgetWords), so each listed
    /// conversation is read again from where start-up reads it, and the notes about a project that could not be read
    /// are worked out again. Codex keeps its readers apart, so those of the listed Codex conversations start over too.
    func relocalize() {
        let codex = CodexState.shared
        for s in sessions {
            s.forgetWords()
            if s.isCodex { for p in codex.tails.keys where Codex.threadId(of: p) == s.sessionId { codex.tails[p] = nil } }
        }
        reloadSessions()
        for r in repos {
            if r.planError != nil { r.loadVersion() } else if r.contractError != nil { r.loadContract() }
            if r.error != nil { refresh(r) }
        }
    }

    /// The same for the two-second look and the status-file events, with the reading done off the main thread
    /// (see SessionScan for why).
    func pollSessions(plans: Bool = false) {
        if plans { plansDue = true }
        guard !scanning else { scanAgain = true; return }
        scanning = true
        let stamp = scanStamp
        let folders = plansDue ? repos.map(\.path) : []
        let ended = plansDue || closedLost == nil ? closed : nil
        plansDue = false
        // The first walk of Codex's folders belongs to start-up; after it, the look checks the files already known.
        let known = CodexState.shared.walked ? CodexState.shared.candidates : nil
        SessionScan.queue.async {
            let found = SessionScan.shared.look(plans: folders, codex: known, closed: ended)
            DispatchQueue.main.async {
                self.scanning = false
                if stamp == self.scanStamp { self.take(found, codexFrom: known) }
                if let lost = found.lost, lost != self.closedLost { self.closedLost = lost }
                for r in self.repos {
                    guard let t = found.stamps[r.path], t != r.planStamp else { continue }
                    r.loadVersion()
                }
                if self.scanAgain { self.scanAgain = false; self.pollSessions() }
            }
        }
    }

    private func take(_ found: SessionScan.Found, codexFrom known: Set<String>? = nil) {
        var next: [LiveSession] = []
        for f in found.files {
            let key = "\(f.pid)-\(f.sid)"
            let s = sessions.first { $0.id == key } ?? LiveSession(id: key, pid: f.pid, sessionId: f.sid, profile: f.profile)
            if s.cwd != f.cwd { s.cwd = f.cwd; s.repo = projectName(for: s) }
            if s.title != f.title { s.title = f.title }
            s.fileBusy = f.busy
            s.fileSince = f.sinceMs.map { Date(timeIntervalSince1970: $0 / 1000) } ?? s.fileSince
            s.fileWaitingFor = f.waitingFor
            let asked = Approval.settle(s)
            let (busy, since) = s.settled
            if setState(s, busy: busy, since: since) || asked { show(s) }
            if s.entry != f.entry { s.entry = f.entry }
            if s.tail == nil, let p = f.transcript { attach(s, p) }
            next.append(s)
        }
        if let known, let read = found.codex { reloadCodexSessions(into: &next, read: (read, known)) }
        else { reloadCodexSessions(into: &next) }
        let order: (LiveSession, LiveSession) -> Bool = { a, b in a.busy != b.busy ? a.busy : a.statusSince < b.statusSince }
        next.sort(by: order)
        if next.map(\.id) != sessions.map(\.id) {
            noteClosed(next)
            withAnimation(Motion.move) { sessions = next }
        }
        NoNap.watching(!next.isEmpty)
    }

    func repoName(forCwd cwd: String) -> String {
        if let c = repoNameByCwd[cwd] { return c }
        let name: String
        if cwd == Paths.dev { name = Paths.shown(Paths.dev) }
        else if let common = GitFolder.common(of: cwd) { name = Shell.repoName(commonDir: common) }
        else if cwd.hasPrefix(Paths.dev + "/"), let first = cwd.dropFirst(Paths.dev.count + 1).split(separator: "/").first {
            name = Paths.inData(cwd) ? SessionUse.dataFolder : String(first)  // the board's own data folder; usage groups and the cache go by this name
        }
        else { name = (cwd as NSString).lastPathComponent }
        repoNameByCwd[cwd] = name
        return name
    }

    private func attach(_ s: LiveSession, _ p: String) {
        let tail = TranscriptTail(path: p)
        s.tail = tail; ingest(s)
        let start = tail.start
        if start > 0 { lookBackForWrites(s) { LookBack.claudeWrites(in: p, before: start, now: $0) } }
        if s.progress == nil || s.lastAsk == nil { backfill(s, path: p) }
    }

    func transcriptsChanged(_ paths: [String]) {
        let changed = Set(paths)
        // A record that has just been created belongs to a conversation the board already lists without one.
        for s in sessions where s.tail == nil && !s.isCodex {
            if let p = paths.first(where: { $0.hasSuffix("/" + s.sessionId + ".jsonl") }), FileManager.default.fileExists(atPath: p) {
                SessionScan.shared.found(s.sessionId, at: p)
                attach(s, p)
            }
        }
        for s in sessions where s.tail.map({ changed.contains($0.path) }) == true {
            ingest(s)
        }
    }

    private func ingest(_ s: LiveSession) {
        guard let tail = s.tail else { return }
        let recs = tail.readNew()
        guard !recs.isEmpty else { return }
        let first = s.actions.isEmpty
        var question = s.question
        // The general approval line stands in until the call shows up in the transcript. It is not a question these records
        // can answer: it is put back below, by then with what the yes is for.
        if s.asking == Approval.unnamed { question = nil; s.asking = nil }
        var (acts, current, said, ask, progress, cwd, tops) = s.unshown.parts
        let devPrefix = Paths.dev + "/"
        func top(_ path: String) -> String? {
            guard path.hasPrefix(devPrefix) else { return nil }
            return path.dropFirst(devPrefix.count).split(separator: "/").first.map(String.init)
        }
        for r in recs {
            if (r["isSidechain"] as? Bool) == true { continue }
            if question?.isOver(after: r) == true { question = nil }
            if let c = r["cwd"] as? String, !c.isEmpty { cwd = c }
            let type = r["type"] as? String
            let t = (r["timestamp"] as? String).flatMap { Self.iso.date(from: $0) } ?? Date()
            let uuid = (r["uuid"] as? String) ?? UUID().uuidString
            if type == "attachment" {
                if let clean = Self.ownerText(r), !clean.isEmpty {
                    acts.append(Action(id: uuid, time: t, icon: "person.fill", verb: L("你"), object: oneLine(clean, 90)))
                    ask = (oneLine(clean, 400), t)
                }
                continue
            }
            guard type == "assistant" || type == "user", let msg = r["message"] as? [String: Any] else { continue }
            if type == "assistant", let content = msg["content"] as? [[String: Any]] {
                // A new message from the AI: calls of an earlier message that never got a result were interrupted or
                // skipped, and nobody is being asked about them.
                if let mid = msg["id"] as? String, !mid.isEmpty { s.calls.removeAll { $0.message != mid } }
                for (i, c) in content.enumerated() {
                    switch c["type"] as? String {
                    case "tool_use":
                        let input = c["input"] as? [String: Any] ?? [:]
                        let a = Self.action(c, id: (c["id"] as? String) ?? "\(uuid)-\(i)", at: t)
                        if let p = a.path, let tp = top(p) { tops.append(tp) }
                        acts.append(a); current = a
                        if let q = OpenQuestion.asked(tool: c["name"] as? String ?? "", input: input, id: a.id, message: msg["id"] as? String ?? "", at: t) {
                            question = q; said = q.text
                        } else if c["id"] is String {
                            // If Claude says it waits for a permission, this is what the yes is for (Approval.settle).
                            s.calls = Array((s.calls + [Approval.Call(id: a.id, message: msg["id"] as? String ?? "", name: c["name"] as? String ?? "", text: a.text)]).suffix(12))
                        }
                    case "text":
                        let raw = c["text"] as? String ?? ""
                        let txt = oneLine(raw, 90)
                        if !txt.isEmpty {
                            acts.append(Action(id: "\(uuid)-\(i)", time: t, icon: "text.bubble", verb: L("说"), object: txt))
                            said = oneLine(plainText(raw), 240)
                            if let pl = Self.parseProgress(raw, at: t) { progress = pl }
                        }
                    default: break
                    }
                }
            } else if type == "user" {
                if let content = msg["content"] as? [[String: Any]], content.contains(where: { ($0["type"] as? String) == "tool_result" }) {
                    let done = Set(content.compactMap { $0["tool_use_id"] as? String })
                    s.calls.removeAll { done.contains($0.id) }
                    current = nil; continue
                }
                s.calls.removeAll()         // the user spoke, or broke in: whatever was waiting belongs to the turn before
                guard let clean = Self.ownerText(r) else { continue }
                current = nil
                acts.append(Action(id: uuid, time: t, icon: "person.fill", verb: L("你"), object: oneLine(clean.isEmpty ? L("（发了截图）") : clean, 90)))
                if !clean.isEmpty { ask = (oneLine(clean, 400), t) }
            }
        }
        // The permission question was answered in the transcript (a result came, or the AI moved on) before the status
        // file said so: this wait is over, and is not asked about again.
        if s.asking != nil, question?.id != s.asking {
            s.asking = nil; s.answeredWait = s.fileSince
            if said == nil || said == s.approvalNote, let before = s.saidBeforeAsking { said = before }
            s.saidBeforeAsking = nil; s.approvalNote = nil
        }
        s.question = question
        s.unshown = Unshown(actions: acts, current: current, said: said, ask: ask, progress: progress, cwd: cwd, tops: tops)
        Approval.settle(s)          // the call it waits for may only now have arrived
        let (busy, since) = s.settled
        let turned = setState(s, busy: busy, since: since)
        post(s, now: turned || first || !busy)
    }

    /// A tool call in a Claude record, as the board lists it.
    static func action(_ call: [String: Any], id: String, at t: Date) -> Action {
        let input = call["input"] as? [String: Any] ?? [:], name = call["name"] as? String
        let d = describe(tool: name ?? "?", input: input)
        return Action(id: id, time: t, icon: d.icon, verb: d.verb, object: d.object,
                      path: (input["file_path"] ?? input["notebook_path"]) as? String, act: Act(claudeTool: name ?? ""))
    }

    /// Transcripts grow large; the last self-reported progress line and the user's last real instruction
    /// may lie before the startup tail (300 KB). Each time a record is attached and either of the two is still missing,
    /// look further back, off the main thread.
    /// One at a time: many conversations looking back at once at start-up, each holding megabytes of
    /// parsed records, would make the board's memory jump.
    private static let lookBack = DispatchQueue(label: "board.lookback", qos: .utility)

    private func backfill(_ s: LiveSession, path: String) {
        Self.lookBack.async {
            let found = Self.scanBack(path: path)
            DispatchQueue.main.async {
                if s.progress == nil, let p = found.progress { s.progress = p }
                if s.lastAsk == nil, let a = found.ask { s.lastAsk = a.0; s.lastAskAt = a.1 }
            }
        }
    }

    /// Puts the writes `find` finds further back in the conversation's record with the ones the board has. `find` gets the
    /// time it is run at.
    func lookBackForWrites(_ s: LiveSession, _ find: @escaping (Date) -> [Action]) {
        Self.lookBack.async {
            let found = find(Date())
            guard !found.isEmpty else { return }
            DispatchQueue.main.async { s.wrote = ArchSeen.earlier(found, s.wrote) }
        }
    }

    private static let userMark = Data(#""type":"user""#.utf8), diMark = Data("第".utf8)  // not UI text: bytes for finding Chinese progress lines in the transcript
    /// An English report (「Step 3/8 (schema), on track」, progressRegexEn) starts with one of these words. Only the AI's
    /// own lines are looked at for them: the words also appear in what tools print.
    private static let aiMark = Data(#""type":"assistant""#.utf8)
    private static let enMarks = ["step", "item", "task", "part", "batch"].flatMap { w in [w, w.capitalized].map { Data(($0 + " ").utf8) } }

    static func scanBack(path: String) -> (progress: ProgressLine?, ask: (String, Date)?) {
        var progress: ProgressLine?, ask: (String, Date)?
        LookBack.pieces(of: path) { lines in
            for line in lines.reversed() {
                if progress != nil && ask != nil { break }
                // Only two kinds can hold what is looked for: the user's own words, and a line of the AI's with `第` (the
                // Chinese ordinal mark) in it, or with one of the English words a report starts with. The rest is not
                // parsed at all.
                let wanted = (ask == nil && line.range(of: Self.userMark) != nil) || (progress == nil && (line.range(of: Self.diMark) != nil
                    || (line.range(of: Self.aiMark) != nil && Self.enMarks.contains { line.range(of: $0) != nil })))
                guard wanted, let o = try? JSONSerialization.jsonObject(with: Data(line)) as? [String: Any],
                      (o["isSidechain"] as? Bool) != true else { continue }
                let t = (o["timestamp"] as? String).flatMap { iso.date(from: $0) } ?? Date()
                if ask == nil, let clean = ownerText(o), !clean.isEmpty { ask = (oneLine(clean, 400), t) }
                guard let msg = o["message"] as? [String: Any] else { continue }
                if progress == nil, (o["type"] as? String) == "assistant", let content = msg["content"] as? [[String: Any]] {
                    for c in content.reversed() where (c["type"] as? String) == "text" {
                        if let p = parseProgress(c["text"] as? String ?? "", at: t) { progress = p; break }
                    }
                }
            }
            return progress == nil || ask == nil
        }
        return (progress, ask)
    }

    /// The project a session is actually pushing: the repo of its newest working directory; when that is
    /// the projects folder itself, the folder its recent file tools touched most.
    func projectName(for s: LiveSession) -> String {
        let cwd = s.liveCwd ?? s.cwd
        if cwd != Paths.dev { return repoName(forCwd: cwd) }
        let counts = Dictionary(s.recentTops.suffix(30).map { ($0, 1) }, uniquingKeysWith: +)
        if let best = counts.max(by: { $0.value < $1.value })?.key { return repoName(forCwd: Paths.dev + "/" + best) }
        return Paths.shown(Paths.dev)
    }

    /// Strip what is not the user's own words: pasted-image placeholders, interrupts, compaction summaries.
    /// What the user typed, from any record that carries it; nil for tool results, reminders and hook text.
    /// Three shapes: a plain user message; a user message whose first block is an editor tag (VS Code puts
    /// <ide_selection> first, the words come in a later block); and a message sent while the AI was working,
    /// which is stored as a queued-command attachment, not as a user message.
    /// Returns "" for a user message that has no words (only a screenshot).
    static func ownerText(_ r: [String: Any]) -> String? {
        let type = r["type"] as? String
        if type == "attachment", let a = r["attachment"] as? [String: Any], (a["type"] as? String) == "queued_command",
           ((a["origin"] as? [String: Any])?["kind"] as? String) == "human" || (a["humanTurn"] as? Bool) == true {
            if let p = a["prompt"] as? String { return ownerWords(p) }
            let blocks = (a["prompt"] as? [[String: Any]]) ?? []
            return ownerWords(blocks.compactMap { ($0["type"] as? String) == "text" ? $0["text"] as? String : nil }.joined(separator: "\n"))
        }
        guard type == "user", (r["isMeta"] as? Bool) != true, let msg = r["message"] as? [String: Any] else { return nil }
        if let str = msg["content"] as? String { return str.hasPrefix("<") ? nil : ownerWords(str) }
        guard let content = msg["content"] as? [[String: Any]],
              !content.contains(where: { ($0["type"] as? String) == "tool_result" }) else { return nil }
        let texts = content.compactMap { ($0["type"] as? String) == "text" ? $0["text"] as? String : nil }
        if let words = texts.first(where: { !$0.hasPrefix("<") }) { return ownerWords(words) }
        return content.contains(where: { ($0["type"] as? String) == "image" }) ? "" : nil
    }

    static func ownerWords(_ raw: String) -> String {
        if raw.hasPrefix("This session is being continued") || raw.hasPrefix("[Request interrupted") { return "" }
        let noImages = raw.replacingOccurrences(of: #"\[Image[^\]]*\]"#, with: "", options: .regularExpression)
        return noImages.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// The number has to be followed by a word for a piece of work, or straight by 「（」 or 「：」. Without that, the
    /// number of a document, a date, a page or a day would be shown as plan progress.
    /// What the work is called may be left out (`第 3/7 项，导入完成`, item 3/7, import done).
    static let progressRegex = try! NSRegularExpression(pattern: #"第\s*(\d{1,3})\s*/\s*(\d{1,3})\s*(?:(?:项|步|批|件)\s*(?:[（(：:]\s*([^）)\n，,。]{1,40}))?|[（(：:]\s*([^）)\n，,。]{1,40}))"#)  // not UI text: recognises the Chinese progress lines the AI writes

    /// The same report in English, for AIs given English instructions: 「Step 3/7 (data import), on track」,
    /// 「Item 2 of 5: schema, off plan: …」. A word for a piece of work has to come first, as in Chinese, so a date or a
    /// document's number is not read as progress.
    static let progressRegexEn = try! NSRegularExpression(
        pattern: #"\b(?:step|item|task|part|batch)\s+(\d{1,3})\s*(?:/|of)\s*(\d{1,3})\b(?:\s*[(:]\s*([^)\n,.;—–]{1,40}))?"#, options: [.caseInsensitive])
    private static let onTrackEn = try! NSRegularExpression(
        pattern: #"(?<!not )\bon[ -]track\b|\bno drift\b|\bnot (?:drifting|off[ -](?:track|plan))\b|\b(?:off[ -]plan|unplanned)\s*:\s*none\b|\bnothing (?:is )?off[ -]plan\b"#,
        options: [.caseInsensitive])
    private static let offTrackEn = try! NSRegularExpression(
        pattern: #"\bnot on[ -]track\b|\boff[ -](?:track|plan|course)\b|\bdrift(?:ed|ing|s)?\b|\bunplanned\b|\b(?:out of|outside(?: of)?) (?:the )?plan\b"#,
        options: [.caseInsensitive])

    static func parseProgress(_ text: String, at t: Date) -> ProgressLine? {
        let ns = text as NSString
        var found: [(at: Int, line: ProgressLine)] = []
        for re in [progressRegex, progressRegexEn] {
            for m in re.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
                guard let i = Int(ns.substring(with: m.range(at: 1))), let n = Int(ns.substring(with: m.range(at: 2))), n > 0, i <= n else { continue }
                let r = m.range(at: 3).location != NSNotFound || m.numberOfRanges < 5 ? m.range(at: 3) : m.range(at: 4)
                let label = r.location == NSNotFound ? "" : ns.substring(with: r).trimmingCharacters(in: .whitespaces)
                let window = String(ns.substring(from: m.range.location).prefix(120))
                found.append((m.range.location, ProgressLine(index: i, total: n, label: label, offTrack: offTrack(window), time: t)))
            }
        }
        // A report says whether it is on course; a mention further down (`见第 2/9 步`, see step 2/9) does not, and must not replace it.
        let lines = found.sorted { $0.at < $1.at }.map(\.line)
        return lines.last { $0.offTrack != nil } ?? lines.last
    }

    /// What the words right after a progress number say: true off course, false on course, nil neither.
    static func offTrack(_ window: String) -> Bool? {
        if window.contains("没有跑偏") || window.contains("没跑偏") || window.contains("计划外：无") || window.contains("计划外:无") { return false }  // not UI text: recognises the Chinese progress lines the AI writes
        if window.contains("跑偏") || window.contains("计划外") { return true }  // not UI text: same as above
        let all = NSRange(location: 0, length: (window as NSString).length)
        if onTrackEn.firstMatch(in: window, range: all) != nil { return false }
        if offTrackEn.firstMatch(in: window, range: all) != nil { return true }
        return nil
    }

    // MARK: repos

    struct Found { let name: String; let path: String; let commonDir: String }

    static func discoverRepos() -> [Found] {
        var out: [Found] = []
        var seen = Set<String>()
        for d in ((try? FileManager.default.contentsOfDirectory(atPath: Paths.dev)) ?? []).sorted() where !d.hasPrefix(".") {
            let p = Paths.dev + "/" + d
            guard FileManager.default.fileExists(atPath: p + "/.git"), let common = GitFolder.common(of: p), seen.insert(common).inserted else { continue }
            let top = common.hasSuffix("/.git") ? (common as NSString).deletingLastPathComponent : p
            out.append(Found(name: Shell.repoName(commonDir: common), path: top, commonDir: common))
        }
        return out
    }

    private func install(_ found: [Found]) {
        repos = found.map { RepoState(name: $0.name, path: $0.path, commonDir: $0.commonDir) }
        for r in repos { r.loadVersion(); refresh(r) }
        watchers.append(FSWatcher(paths: repos.map(\.commonDir), latency: 0.3) { [weak self] p in self?.gitChanged(p) })
        watchers.append(FSWatcher(paths: repos.map { $0.path + "/docs" }.filter { FileManager.default.fileExists(atPath: $0) }) { [weak self] p in
            guard let self else { return }
            for r in self.repos where p.contains(r.path + "/docs/versions.json") { r.loadVersion() }
        })
    }

    private func gitChanged(_ paths: [String]) {
        for p in paths where p.contains("/logs/") || p.contains("/refs/") || p.hasSuffix("packed-refs") || p.hasSuffix("/HEAD") {
            guard let r = repos.first(where: { p.hasPrefix($0.commonDir) }) else { continue }
            pendingRepos.insert(r.id)
        }
        guard !pendingRepos.isEmpty else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in
            guard let self else { return }
            let ids = self.pendingRepos; self.pendingRepos = []
            for r in self.repos where ids.contains(r.id) { self.refresh(r) }
        }
    }

    private func refresh(_ r: RepoState) {
        let path = r.path
        feedQueue.addOperation {
            let (rows, outcome) = CommitFeed.read(path)
            guard let rows else {
                let missing = !DevTools.installed
                // The commits read before stay; another try in a minute, or at the next commit.
                DispatchQueue.main.async {
                    self.gitMissing = missing
                    r.error = missing ? L("提交没读到：这台电脑上没有 git，一分钟后再试") : L("提交没读到：") + outcome.trouble(L("git 命令")) + L("，一分钟后再试")
                    r.loaded = true
                    DispatchQueue.main.asyncAfter(deadline: .now() + 60) { if r.error != nil { self.refresh(r) } }
                }
                return
            }
            let commits = rows.map {
                Commit(id: $0.hash, time: Date(timeIntervalSince1970: $0.time), subject: $0.subject, cls: WorkClass(label: $0.cls),
                       files: $0.files, areas: $0.areas, code: $0.code)
            }.sorted { $0.time > $1.time }
            DispatchQueue.main.async {
                self.gitMissing = false
                let old = Set(r.commits.map(\.id))
                let fresh = Set(commits.map(\.id)).subtracting(old)
                withAnimation(.smooth) {
                    if r.loaded && !fresh.isEmpty {
                        r.flashIDs = fresh; r.flashUntil = Date().addingTimeInterval(6); self.lastEventAt = Date()
                    }
                    r.commits = commits
                    if !fresh.isEmpty { r.loadContract() }   // delivered counts come from git
                    r.error = nil
                    r.loaded = true
                }
            }
        }
    }

    // MARK: notifications (off by default; asks macOS for permission only when switched on)

    func setNotify(_ on: Bool) {
        notifyOn = on
        Notify.isOn = on
        if on { Notify.shared.ask() }
    }
}
