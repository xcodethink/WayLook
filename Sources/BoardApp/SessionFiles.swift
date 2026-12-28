import SwiftUI
import AppKit

// MARK: - Files a session changed, over its whole life (name and folder, in the inspector)
//
// The live tail keeps only the last 40 actions, so this reads the whole Claude Code transcript once, off the main
// thread, and then only what was appended. Subagent records (<session>/subagents/*.jsonl, and older inline
// sidechain records) count: they are the session's own helpers. A write that failed or was refused (its tool
// result has is_error) does not count. Edits made through the shell (sed, cat >) are not visible here.
//
// Lines are found by searching the raw bytes for the tool names and only those lines are parsed: a transcript can
// be very large. Codex rollouts are not read here (Codex.swift is the only code that opens them); a Codex
// session shows the writes in the part of its record already read.

struct FileTouch: Identifiable, Equatable {
    let path: String
    var edits: Int
    var first: Date
    var last: Date
    var wrote: Bool            // at least once written whole (Write)
    var bySubagentOnly: Bool
    var id: String { path }
}

@Observable final class SessionFileLog {
    static let shared = SessionFileLog()

    /// By main transcript path; newest change first.
    private(set) var files: [String: [FileTouch]] = [:]
    private(set) var loading: Set<String> = []

    @ObservationIgnored private let queue = DispatchQueue(label: "board.session-files", qos: .utility)
    @ObservationIgnored private var states: [String: ScanState] = [:]   // touched only on `queue`

    func refresh(_ transcript: String) {
        if files[transcript] == nil { loading.insert(transcript) }
        queue.async {
            let st = self.states[transcript] ?? ScanState(transcript: transcript)
            self.states[transcript] = st
            st.readNew()
            let out = st.touches()
            DispatchQueue.main.async {
                if self.files[transcript] != out { self.files[transcript] = out }
                self.loading.remove(transcript)
            }
        }
    }
}

/// Everything read so far from one session's records.
final class ScanState {
    struct Event { let path: String; let time: Date; let wrote: Bool; let sub: Bool }

    let transcript: String
    private var offsets: [String: UInt64] = [:]
    private var carry: [String: Data] = [:]
    private var events: [String: Event] = [:]     // tool_use id -> event
    private var order: [String] = []
    private var failed: Set<String> = []

    init(transcript: String) { self.transcript = transcript }

    static let tools: Set<String> = ["Write", "Edit", "MultiEdit", "NotebookEdit"]
    static let markers: [[UInt8]] = ["\"name\":\"Write\"", "\"name\":\"Edit\"", "\"name\":\"MultiEdit\"",
                                     "\"name\":\"NotebookEdit\"", "\"is_error\":true"].map { Array($0.utf8) }

    var subagentDir: String {
        ((transcript as NSString).deletingPathExtension as String) + "/subagents"
    }

    func readNew() {
        read(transcript, sub: false)
        let dir = subagentDir
        for f in ((try? FileManager.default.contentsOfDirectory(atPath: dir)) ?? []).sorted() where f.hasSuffix(".jsonl") {
            read(dir + "/" + f, sub: true)
        }
    }

    private func read(_ path: String, sub: Bool) {
        guard let h = FileHandle(forReadingAtPath: path) else { return }
        defer { try? h.close() }
        let size = (try? h.seekToEnd()) ?? 0
        var off = offsets[path] ?? 0
        if size < off { off = 0; carry[path] = nil }          // rewritten from the start
        guard size > off else { return }
        try? h.seek(toOffset: off)
        let chunk = 8 << 20
        var more = true
        while more && off < size {
          // Each piece is given back before the next is read: what the file handle returns is otherwise kept until
          // the whole record has been read, and the board's memory would grow by the size of the record.
          autoreleasepool {
            let n = Int(min(UInt64(chunk), size - off))
            guard let data = try? h.read(upToCount: n), !data.isEmpty else { more = false; return }
            off += UInt64(data.count)
            var buf = carry[path] ?? Data()
            buf.append(data)
            if let nl = buf.lastIndex(of: 0x0A) {
                scan(buf[buf.startIndex...nl], sub: sub)
                carry[path] = Data(buf[buf.index(after: nl)...])
            } else {
                carry[path] = buf                                  // no full line yet
            }
          }
        }
        offsets[path] = off
    }

    /// Finds the marker bytes, then parses only the lines that hold them.
    private func scan(_ block: Data, sub: Bool) {
        let bytes = [UInt8](block)
        var lineStarts: [Int] = [0]
        bytes.withUnsafeBufferPointer { b in
            var i = 0
            while i < b.count, let p = memchr(b.baseAddress! + i, 0x0A, b.count - i) {
                let at = UnsafeRawPointer(b.baseAddress!).distance(to: UnsafeRawPointer(p))
                lineStarts.append(at + 1)
                i = at + 1
            }
        }
        var hit = Set<Int>()
        bytes.withUnsafeBufferPointer { b in
            for m in Self.markers {
                var i = 0
                while i < b.count, let p = m.withUnsafeBufferPointer({ memmem(b.baseAddress! + i, b.count - i, $0.baseAddress!, m.count) }) {
                    let at = UnsafeRawPointer(b.baseAddress!).distance(to: UnsafeRawPointer(p))
                    // The line holding `at`: the last line start not after it.
                    var lo = 0, hi = lineStarts.count - 1
                    while lo < hi { let mid = (lo + hi + 1) / 2; if lineStarts[mid] <= at { lo = mid } else { hi = mid - 1 } }
                    hit.insert(lo)
                    i = at + m.count
                }
            }
        }
        for li in hit.sorted() {
            let s = lineStarts[li], e = li + 1 < lineStarts.count ? lineStarts[li + 1] - 1 : bytes.count
            guard e > s else { continue }
            parse(Data(bytes[s..<e]), sub: sub)
        }
    }

    private func parse(_ line: Data, sub: Bool) {
        guard let o = try? JSONSerialization.jsonObject(with: line) as? [String: Any],
              let msg = o["message"] as? [String: Any], let content = msg["content"] as? [[String: Any]] else { return }
        let side = sub || (o["isSidechain"] as? Bool) == true
        let time = CardGrowth.date(o["timestamp"] as? String) ?? Date()
        switch o["type"] as? String {
        case "assistant":
            for c in content where (c["type"] as? String) == "tool_use" {
                guard let name = c["name"] as? String, Self.tools.contains(name), let id = c["id"] as? String,
                      let input = c["input"] as? [String: Any],
                      let p = (input["file_path"] ?? input["notebook_path"]) as? String, p.hasPrefix("/") else { continue }
                if events[id] == nil { order.append(id) }
                events[id] = Event(path: p, time: time, wrote: name == "Write", sub: side)
            }
        case "user":
            for c in content where (c["type"] as? String) == "tool_result" && (c["is_error"] as? Bool) == true {
                if let id = c["tool_use_id"] as? String { failed.insert(id) }
            }
        default: break
        }
    }

    func touches() -> [FileTouch] {
        var by: [String: FileTouch] = [:]
        for id in order where !failed.contains(id) {
            guard let e = events[id] else { continue }
            if var t = by[e.path] {
                t.edits += 1; t.first = min(t.first, e.time); t.last = max(t.last, e.time)
                t.wrote = t.wrote || e.wrote; t.bySubagentOnly = t.bySubagentOnly && e.sub
                by[e.path] = t
            } else {
                by[e.path] = FileTouch(path: e.path, edits: 1, first: e.time, last: e.time, wrote: e.wrote, bySubagentOnly: e.sub)
            }
        }
        return by.values.sorted { $0.last != $1.last ? $0.last > $1.last : $0.path < $1.path }
    }
}

/// For a Codex session: the writes in the part of its record already read.
func codexTouches(_ s: LiveSession) -> [FileTouch] {
    var by: [String: FileTouch] = [:]
    for a in s.actions where a.writes || a.act == .delete {
        guard let p = a.path else { continue }
        if var t = by[p] { t.edits += 1; t.last = max(t.last, a.time); by[p] = t }
        else { by[p] = FileTouch(path: p, edits: 1, first: a.time, last: a.time, wrote: a.act == .write, bySubagentOnly: false) }
    }
    return by.values.sorted { $0.last > $1.last }
}

// MARK: - Where a file sits, in the board's words

struct FilePlace {
    let project: String?    // repo or a folder in the projects folder; nil outside them
    let dir: String         // folder inside it, or a ~-path
    let temp: Bool

    static let tempRoots = ["/private/tmp/", "/tmp/", "/private/var/folders/", "/var/folders/"]

    static func of(_ path: String, repos: [RepoState]) -> FilePlace {
        let parent = (path as NSString).deletingLastPathComponent
        if tempRoots.contains(where: { path.hasPrefix($0) }) { return FilePlace(project: nil, dir: L("临时目录"), temp: true) }
        if let r = repos.filter({ path.hasPrefix($0.path + "/") }).max(by: { $0.path.count < $1.path.count }) {
            let rel = parent == r.path ? "" : String(parent.dropFirst(r.path.count + 1))
            return FilePlace(project: r.name, dir: rel.isEmpty ? L("根目录") : rel, temp: false)
        }
        if path.hasPrefix(Paths.dev + "/") {
            let rest = parent.count > Paths.dev.count ? String(parent.dropFirst(Paths.dev.count + 1)) : ""
            let first = rest.split(separator: "/").first.map(String.init) ?? ""
            let inner = String(rest.dropFirst(first.count)).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            return FilePlace(project: Paths.inData(path) ? SessionUse.dataFolder : (first.isEmpty ? nil : first),
                             dir: inner.isEmpty ? L("根目录") : inner, temp: false)
        }
        if parent.hasPrefix(Paths.home) { return FilePlace(project: nil, dir: "~" + parent.dropFirst(Paths.home.count), temp: false) }
        return FilePlace(project: nil, dir: parent, temp: false)
    }
}

/// Opens a file to read it: in VS Code when installed, else shown in Finder. Never with the file's default app,
/// which could run a script.
func revealFile(_ path: String, edit: Bool) {
    let url = URL(fileURLWithPath: path)
    if edit, PlanStart.hasVSCode, FileManager.default.fileExists(atPath: path) {
        NSWorkspace.shared.open([url], withApplicationAt: PlanStart.vscode, configuration: NSWorkspace.OpenConfiguration())
    } else if FileManager.default.fileExists(atPath: path) {
        NSWorkspace.shared.activateFileViewerSelecting([url])
    } else {
        NSWorkspace.shared.activateFileViewerSelecting([url.deletingLastPathComponent()])
    }
}

// MARK: - The inspector field

struct SessionFilesField: View {
    let s: LiveSession
    let scope: [String]?
    @Environment(AppModel.self) private var m
    @State private var showAll = false
    @State private var showTemp = false
    private let log = SessionFileLog.shared

    var body: some View {
        let transcript = s.isCodex ? nil : s.tail?.path
        let all = s.isCodex ? codexTouches(s) : (transcript.flatMap { log.files[$0] } ?? [])
        let places = Dictionary(uniqueKeysWithValues: all.map { ($0.path, FilePlace.of($0.path, repos: m.repos)) })
        let main = all.filter { places[$0.path]?.temp != true }
        let temp = all.filter { places[$0.path]?.temp == true }
        let loading = transcript.map { log.loading.contains($0) } ?? false
        let shown = showAll ? main : Array(main.prefix(12))

        Field(L("改过的文件"), source: loading ? L("正在读整个会话记录…") : all.isEmpty ? nil : (s.isCodex ? L("\(main.count) 个 · 最近一段") : L("\(main.count) 个 · 整个会话"))) {
            VStack(alignment: .leading, spacing: 2) {
                if all.isEmpty && !loading {
                    Text(s.isCodex ? L("最近一段记录里还没有改过文件") : L("这个会话还没有改过文件")).foregroundStyle(.faintInk)
                }
                ForEach(shown) { f in FileRow(f: f, place: places[f.path]!, outOfScope: outOfScope(f.path)) }
                if main.count > 12 {
                    Button { withAnimation(.smooth) { showAll.toggle() } } label: { Text(showAll ? L("收起") : L("显示全部 \(main.count) 个")).roomy() }
                        .buttonStyle(.link).font(T.small).padding(.top, 4)
                }
                if !temp.isEmpty {
                    DisclosureGroup(isExpanded: $showTemp) {
                        VStack(alignment: .leading, spacing: 2) {
                            ForEach(temp) { f in FileRow(f: f, place: places[f.path]!, outOfScope: false) }
                        }
                    } label: {
                        Text(L("临时文件 \(temp.count) 个（系统会清掉）")).font(T.small).foregroundStyle(.secondaryInk).roomy()
                    }
                    .padding(.top, 4)
                }
                Text(s.isCodex ? L("Codex 会话只列出看板已经读到的那一段记录里改过的文件。")
                               : L("按会话记录里写文件、改文件的工具算，含子代理；失败或被拒的不算，在命令行里用 sed、cat 之类改的看不到。"))
                    .font(T.meta).foregroundStyle(.faintInk).padding(.top, 6).fixedSize(horizontal: false, vertical: true)
            }
        }
        .task(id: s.actions.last?.id) { if let t = transcript { log.refresh(t) } }
    }

    private func outOfScope(_ path: String) -> Bool {
        guard let scope, !scope.isEmpty else { return false }
        return !scope.contains { AppModel.matches(path, $0) }
    }
}

struct FileRow: View {
    let f: FileTouch
    let place: FilePlace
    let outOfScope: Bool
    @State private var hover = false

    var body: some View {
        let name = (f.path as NSString).lastPathComponent
        let gone = !FileManager.default.fileExists(atPath: f.path)
        Button { revealFile(f.path, edit: true) } label: {
            HStack(alignment: .top, spacing: 8) {
                Image(systemName: f.wrote ? "doc.badge.plus" : "doc.text")
                    .font(.system(size: 12)).foregroundStyle(.secondaryInk).frame(width: 16).padding(.top, 1)
                VStack(alignment: .leading, spacing: 1) {
                    HStack(spacing: 6) {
                        Text(name).font(T.body.weight(.medium)).lineLimit(1).truncationMode(.middle)
                            .strikethrough(gone).foregroundStyle(gone ? AnyShapeStyle(FaintInk()) : AnyShapeStyle(.primary))
                        if outOfScope { Text(L("范围外")).font(T.meta.weight(.semibold)).foregroundStyle(Color.wait) }
                        if gone { Text(L("已不在")).font(T.meta).foregroundStyle(.faintInk) }
                    }
                    Text([place.project.map(SessionUse.shown), place.dir].compactMap { $0 }.joined(separator: " · "))
                        .font(.system(size: 11)).foregroundStyle(.secondaryInk).lineLimit(1).truncationMode(.head)
                }
                Spacer(minLength: 6)
                VStack(alignment: .trailing, spacing: 1) {
                    Text(f.edits == 1 ? (f.wrote ? L("写 1 次") : L("改 1 次")) : L("改 \(f.edits) 次")).font(T.meta).foregroundStyle(.secondaryInk)
                    Text(Calendar.current.isDateInToday(f.last) ? f.last.formatted(Date.FormatStyle(date: .omitted, time: .shortened, locale: Lang.shared.locale))
                                                                : f.last.formatted(.dateTime.month(.defaultDigits).day().hour().minute().locale(Lang.shared.locale)))
                        .font(T.num(10, .regular)).foregroundStyle(.faintInk)
                }
            }
            .padding(.vertical, 4).padding(.horizontal, 6)
            .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(.primary.opacity(hover ? 0.06 : 0)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .hovering { hover = $0 }
        .help(f.path + (f.bySubagentOnly ? L("\n只有子代理改过") : "") + (PlanStart.hasVSCode ? L("\n点一下在 VS Code 里打开") : L("\n点一下在访达里显示")))
        .contextMenu {
            Button(L("在访达中显示")) { revealFile(f.path, edit: false) }
            Button(L("复制路径")) { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(f.path, forType: .string) }
        }
        .accessibilityLabel(L("\(name)，在 \([place.project.map(SessionUse.shown), place.dir].compactMap { $0 }.joined(separator: " ")) ，改了 \(f.edits) 次"))
    }
}
