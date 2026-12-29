import Foundation

// MARK: - Where each conversation was opened
//
// Claude Code writes the place a conversation was opened from into its record lines ("entrypoint": claude-vscode,
// claude-desktop, sdk-cli, …). The board takes the first one in the top `ClaudeSources.head` bytes of each main record,
// found as bytes (no line is parsed), and keeps only 「session id → one of four codes」 in a small index of its own, so a
// record is not read for it again once its source is known. A record shorter than `head` with none in it yet is looked
// at again when it grows, and after a restart. A subagent's record is not looked at: its tokens count in the
// conversation it belongs to, under that conversation's source. Codex says where a session came from in its first line
// (CodexOrigin, CodexUsage.swift). The Claude desktop app's own folders are not opened: its chats and Cowork are not in
// Claude Code's records.

enum ClaudeOrigin: String, Codable, CaseIterable {
    case vscode, desktop, sdk, other

    /// The entry point's value as raw bytes right after `"entrypoint":"`, up to its closing quote; anything unknown is
    /// `other`.
    static func of(_ b: UnsafeRawPointer, _ s: Int, _ e: Int) -> ClaudeOrigin {
        let n = min(e - s, 64)
        guard n > 0, let q = memchr(b + s, 0x22, n) else { return .other }
        let len = b.distance(to: UnsafeRawPointer(q)) - s
        return of(String(decoding: UnsafeRawBufferPointer(start: b + s, count: len), as: UTF8.self))
    }

    static func of(_ v: String) -> ClaudeOrigin {
        switch v {
        case "claude-vscode": return .vscode
        case "sdk-cli", "sdk-ts", "sdk-py": return .sdk
        default: return v == "claude-desktop" || v.hasPrefix("claude-desktop-") ? .desktop : .other
        }
    }
}

/// One place conversations are opened in, Claude's or Codex's: a part of the day bars split by source, a line of the
/// total's card, and the mark under a conversation on the map.
enum UsageSource: String, CaseIterable, Identifiable {
    case claudeVSCode = "claude.vscode", claudeDesktop = "claude.desktop", claudeAuto = "claude.sdk", claudeOther = "claude.other"
    case codexDesktop = "codex.desktop", codexVSCode = "codex.vscode", codexAuto = "codex.exec", codexWork = "codex.work", codexOther = "codex.other"

    var id: String { rawValue }

    /// A Claude conversation's source; nil (none found in its record yet, or its record is gone) is `claudeOther`.
    init(_ o: ClaudeOrigin?) {
        switch o {
        case .vscode: self = .claudeVSCode
        case .desktop: self = .claudeDesktop
        case .sdk: self = .claudeAuto
        case .other, nil: self = .claudeOther
        }
    }

    init(_ o: CodexOrigin) {
        switch o {
        case .desktop: self = .codexDesktop
        case .vscode: self = .codexVSCode
        case .exec: self = .codexAuto
        case .work: self = .codexWork
        case .other: self = .codexOther
        }
    }

    var title: String {
        switch self {
        case .claudeVSCode: return L("Claude Code（VS Code）")
        case .claudeDesktop: return L("Claude 桌面版")
        case .claudeAuto: return L("Claude Code（自动任务）")
        case .claudeOther: return L("Claude Code（其他）")
        case .codexDesktop: return L("Codex 桌面版")
        case .codexVSCode: return L("Codex（VS Code）")
        case .codexAuto: return L("Codex 自动任务")
        case .codexWork: return "Codex Work"  // not UI text: a product name, the same in every language
        case .codexOther: return L("Codex（其他）")
        }
    }

    /// Under a conversation on the map, after its project; nothing for `claudeOther` and `codexOther`.
    var short: String? {
        switch self {
        case .claudeVSCode, .codexVSCode: return "VS Code"  // not UI text: a product name, the same in every language
        case .claudeDesktop, .codexDesktop: return L("桌面版")
        case .claudeAuto, .codexAuto: return L("自动任务")
        case .codexWork: return "Codex Work"  // not UI text: a product name, the same in every language
        case .claudeOther, .codexOther: return nil
        }
    }

    var hint: String {
        switch self {
        case .claudeVSCode: return L("在 VS Code 里开的 Claude Code 会话。")
        case .claudeDesktop: return L("在 Claude 桌面版里开的 Claude Code 会话。桌面版的聊天和 Cowork 不在 Claude Code 的会话记录里，没算进来。")
        case .claudeAuto: return L("不开窗口、由程序自动跑的 Claude Code（记录里写的入口是 sdk-cli、sdk-ts 或 sdk-py）。")
        case .claudeOther: return L("记录里写的入口不是上面几种（比如在终端里直接对话的 Claude Code），或者没写；看板记下来源以前、记录就被删掉的会话也算在这里。")
        case .codexDesktop: return L("在 Codex 桌面版里开的会话。")
        case .codexVSCode: return L("在 VS Code 的 Codex 扩展里开的会话。")
        case .codexAuto: return L("命令行里自动跑的 Codex（codex exec）。")
        case .codexWork: return L("在 Codex Work 里开的会话。")
        case .codexOther: return L("记录里写的来源不是上面几种（比如在终端里直接对话的 Codex 命令行）。")
        }
    }

    /// Claude's sources in warm colours and Codex's in cool ones. Each is at least 60 (the three channels' differences
    /// added up) from every other source, from the five kinds' colours, and from the accounts', Codex's,
    /// Grok's and the used-up red, so a colour means one thing whichever way the bars are split.
    var tint: UInt32 {
        switch self {
        case .claudeVSCode: return 0xfa6e2e
        case .claudeDesktop: return 0xffd84d
        case .claudeAuto: return 0xc65bd6
        case .claudeOther: return 0xa8846a
        case .codexDesktop: return 0x2ee6d6
        case .codexVSCode: return 0x5b6cff
        case .codexAuto: return 0x9be15d
        case .codexWork: return 0x56c8f5
        case .codexOther: return 0x4f8f7a
        }
    }
}

/// The index of where each Claude conversation was opened. Used on the usage queue only.
final class ClaudeSources {
    static let current = 1
    /// How far into a main record the entry point is looked for. Past it with none, the conversation is `claudeOther`.
    static let head = 1 << 20
    static let entry = UsageScanner.Pat("\"entrypoint\":\"", anchor: "y")
    /// One folder per index version, beside the usage cache.
    private let cacheDir = Paths.data + "/cache/claude-sources-\(ClaudeSources.current)"

    private struct Stored: Codable { var version: Int; var sources: [String: ClaudeOrigin] }

    /// Session id → where it was opened, for every conversation whose source is known.
    private(set) var codes: [String: ClaudeOrigin] = [:]
    /// Records with no entry point in them yet, by path, with their size when looked at: looked at again once they grow.
    private var looked: [String: UInt64] = [:]

    init() { load() }

    private func load() {
        guard let d = FileManager.default.contents(atPath: cacheDir + "/sources.json"),
              let s = try? JSONDecoder().decode(Stored.self, from: d), s.version == Self.current else { return }
        codes = s.sources
    }

    private func save() {
        guard let d = try? JSONEncoder().encode(Stored(version: Self.current, sources: codes)) else { return }
        try? FileManager.default.createDirectory(atPath: cacheDir, withIntermediateDirectories: true)
        try? d.write(to: URL(fileURLWithPath: cacheDir + "/sources.json"), options: .atomic)
    }

    /// Looks at the main records (`recs`, no subagents) of conversations with no source yet. True when one was found;
    /// the index is then written down.
    func update(_ recs: [UsageScanner.Rec]) -> Bool {
        var changed = false
        for r in recs where codes[r.sid] == nil {
            if let s = looked[r.path], s >= r.size { continue }
            let o = autoreleasepool { Self.origin(r.path) }      // the file's mapping goes with it
            if let o {
                codes[r.sid] = o
            } else if r.size >= UInt64(Self.head) {
                codes[r.sid] = .other
            } else {
                looked[r.path] = r.size
                continue
            }
            looked[r.path] = nil
            changed = true
        }
        if changed { save() }
        return changed
    }

    /// The first entry point in the top `head` bytes of a record; nil when there is none there. The file is mapped,
    /// so only the pages up to the first one are read.
    static func origin(_ path: String) -> ClaudeOrigin? {
        guard let d = try? Data(contentsOf: URL(fileURLWithPath: path), options: .alwaysMapped) else { return nil }
        return d.withUnsafeBytes { raw -> ClaudeOrigin? in
            guard let b = raw.baseAddress else { return nil }
            let e = min(raw.count, head)
            guard let at = entry.find(b, 0, e) else { return nil }
            return ClaudeOrigin.of(b, at + entry.count, raw.count)
        }
    }
}
