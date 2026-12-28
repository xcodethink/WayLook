import SwiftUI

/// The lines that ask Claude Code to keep its task card on the board up to date (bin/board-card), added at the end of
/// the instructions file Claude Code reads in every conversation (CLAUDE.md in each account's folder) once the user
/// agrees, and taken out again on request. Both work on the file's bytes: what was there before, and anything written
/// after the lines were added, stays exactly as it is.
@MainActor @Observable final class Teach {
    static let shared = Teach()

    /// The first and last lines of what is added. The same in every language, so the lines are found whatever the
    /// page's language was when they were added.
    nonisolated static let first = "<!-- waylook:progress -->", last = "<!-- /waylook:progress -->"

    struct Target: Identifiable, Equatable {
        /// As the page shows it (~/.claude/CLAUDE.md).
        let shown: String
        /// The file written: the target of a symbolic link, so the link stays a link.
        let real: String
        var added: Bool
        /// The file names board-card outside the added lines: rules of the same kind may be there already.
        var namesCard: Bool
        var id: String { real }
    }
    private(set) var targets: [Target] = []
    private(set) var problem: String?

    func refresh() {
        targets = Self.files().map { f in
            let d = FileManager.default.contents(atPath: f.real) ?? Data()
            return Target(shown: f.shown, real: f.real, added: Self.span(in: d) != nil, namesCard: Self.namesCard(d))
        }
    }

    func add() {
        problem = nil
        let block = Self.block()
        for t in targets where !t.added {
            do { try Self.add(block, to: t.real) } catch { problem = L("没加上：") + t.shown + " · " + Self.reason(error) }
        }
        refresh()
    }

    func remove() {
        problem = nil
        for t in targets where t.added {
            do { try Self.remove(from: t.real) } catch { problem = L("没移除：") + t.shown + " · " + Self.reason(error) }
        }
        refresh()
    }

    // MARK: The files

    /// Each account's CLAUDE.md: the one in ~/.claude and the one in the .claude folder of each account under the
    /// profiles folder, for the folders that are there. One entry per file, however many accounts share it.
    nonisolated static func files() -> [(shown: String, real: String)] {
        let fm = FileManager.default
        let root = Paths.profiles
        var dirs = [Paths.home + "/.claude"]
        if let root, let names = try? fm.contentsOfDirectory(atPath: root) {
            dirs += names.sorted().filter { !$0.hasPrefix(".") }.map { root + "/\($0)/.claude" }
        }
        var seen = Set<String>(), out: [(String, String)] = []
        var isDir: ObjCBool = false
        for d in dirs where fm.fileExists(atPath: d, isDirectory: &isDir) && isDir.boolValue {
            let f = d + "/CLAUDE.md"
            let real = fm.fileExists(atPath: f) ? realPath(f) : realPath(d) + "/CLAUDE.md"
            if seen.insert(real).inserted { out.append((Paths.shown(f), real)) }
        }
        return out
    }

    /// The task-card command as a shell reads it: ~/… when the path needs no quoting, else the whole path quoted.
    nonisolated static var tool: String {
        let full = Paths.appDir + "/bin/board-card"
        if full.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || "/._-".contains($0)) }) { return Paths.shown(full) }
        return "'" + full.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }
    nonisolated static var toolThere: Bool { FileManager.default.isExecutableFile(atPath: Paths.appDir + "/bin/board-card") }

    /// What is added, in the language instructions are written in.
    nonisolated static func block() -> String {
        let t = tool
        return first + "\n" + LA("""
        ## 在 WayLook 上报进度（要去掉，在 WayLook 的设置里点「移除」）
        做三步以上的任务时，开工先登记任务卡，之后每做完一步更新一次。WayLook 会在这个对话的卡片上显示做到第几步、在不在计划内。
        - 开工：先跑 \(t) template 看格式，填好后用 \(t) set < 卡片.json 登记。项目有 docs/versions.json 时，plan.item 写对应的条目编号。
        - 每做完一步：\(t) step <第几步> done；满足一条验收标准：\(t) check <第几条>。
        - 计划变了：\(t) plan in <条目编号>，或 \(t) plan off "<原因>"。
        - 做完了：\(t) clear。
        小任务不用登记。
        """) + "\n" + last + "\n"
    }

    // MARK: Adding and taking out, on the bytes

    /// Where the board writes down what it added to each file (the line break put before the lines, and whether the
    /// file was made for them), so taking them out gives back the file as it was.
    nonisolated static var recordFile: String { Paths.data + "/claude-md-lines.json" }

    struct Unreadable: Error {}

    nonisolated static func add(_ block: String, to file: String) throws {
        let fm = FileManager.default
        let had = fm.fileExists(atPath: file)
        guard let old = had ? fm.contents(atPath: file) : Data() else { throw Unreadable() }
        if span(in: old) != nil { return }
        let sep = old.isEmpty ? "" : old.last == 0x0A ? "\n" : "\n\n"
        try write(old + Data((sep + block).utf8), to: file)
        var r = records()
        r[file] = ["sep": sep, "block": block, "made": !had]
        try saveRecords(r)
    }

    nonisolated static func remove(from file: String) throws {
        guard let now = FileManager.default.contents(atPath: file) else { throw Unreadable() }
        var r = records()
        let rec = r[file]
        let sep = Data(((rec?["sep"] as? String) ?? "").utf8)
        var out: Data
        if let block = rec?["block"] as? String, let at = now.range(of: sep + Data(block.utf8), options: .backwards) {
            out = now; out.removeSubrange(at)
        } else if let at = span(in: now) {
            // The lines were changed after they were added: everything from the first line to the last goes, and the
            // line break the board put before them.
            var start = at.lowerBound
            if !sep.isEmpty, start >= sep.count, now.subdata(in: (start - sep.count)..<start) == sep { start -= sep.count }
            out = now; out.removeSubrange(start..<at.upperBound)
        } else {
            r[file] = nil; try saveRecords(r); return
        }
        if out.isEmpty, rec?["made"] as? Bool == true { try FileManager.default.removeItem(atPath: file) }
        else { try write(out, to: file) }
        r[file] = nil
        try saveRecords(r)
    }

    /// From the start of the first line to the end of the last line (with its line break), the last pair in the file.
    nonisolated static func span(in d: Data) -> Range<Int>? {
        let a = Data(first.utf8), b = Data(last.utf8)
        guard let e = d.range(of: b, options: .backwards), let s = d.range(of: a, options: .backwards, in: 0..<e.lowerBound),
              s.lowerBound == 0 || d[s.lowerBound - 1] == 0x0A else { return nil }
        let end = e.upperBound < d.count && d[e.upperBound] == 0x0A ? e.upperBound + 1 : e.upperBound
        return s.lowerBound..<end
    }

    nonisolated static func namesCard(_ d: Data) -> Bool {
        var rest = d
        if let s = span(in: d) { rest.removeSubrange(s) }
        return rest.range(of: Data("board-card".utf8)) != nil
    }

    /// Writes all at once, keeping the file's permissions.
    nonisolated static func write(_ d: Data, to file: String) throws {
        let perms = (try? FileManager.default.attributesOfItem(atPath: file))?[.posixPermissions]
        try d.write(to: URL(fileURLWithPath: file), options: .atomic)
        if let perms { try? FileManager.default.setAttributes([.posixPermissions: perms], ofItemAtPath: file) }
    }

    nonisolated static func records() -> [String: [String: Any]] {
        guard let d = FileManager.default.contents(atPath: recordFile),
              let o = try? JSONSerialization.jsonObject(with: d) as? [String: [String: Any]] else { return [:] }
        return o
    }
    nonisolated static func saveRecords(_ r: [String: [String: Any]]) throws {
        try FileManager.default.createDirectory(atPath: (recordFile as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        try JSONSerialization.data(withJSONObject: r, options: [.prettyPrinted, .sortedKeys]).write(to: URL(fileURLWithPath: recordFile), options: .atomic)
    }

    nonisolated static func reason(_ e: Error) -> String {
        e is Unreadable ? L("读不了这个文件") : (e as NSError).localizedDescription
    }
}

/// Settings: the lines Teach adds, shown in full before the user agrees, with the files they go into.
struct TeachSettings: View {
    @State private var t = Teach.shared
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(L("让 Claude Code 自己报进度"))
            Text(L("同意后，看板在 Claude Code 每个对话都会读的说明文件末尾加下面这几句，请它开工时登记任务卡、每做完一步更新一次，它的卡片上就能看到做到第几步、在不在计划内。原来的内容不动，点「移除」就恢复原样。"))
                .font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            if t.targets.isEmpty {
                Text(L("这台电脑上还没有 Claude Code 的设置文件夹（~/.claude）。用过一次 Claude Code 以后再来。"))
                    .font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            } else if !Teach.toolThere {
                Text(L("找不到任务卡命令 bin/board-card：应用里缺了自带的脚本，重新装一次 WayLook 就能用这一项。"))
                    .font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            } else {
                ForEach(t.targets) { x in
                    HStack(alignment: .firstTextBaseline) {
                        Text(verbatim: x.shown).font(.system(size: 11, design: .monospaced)).textSelection(.enabled)
                        Spacer()
                        Text(x.added ? L("已加上") : L("没加")).font(.system(size: 11)).foregroundStyle(.secondary)
                    }
                    if x.namesCard && !x.added {
                        Text(L("这个文件里已经提到 board-card，可能已经有同类的规则，先看一眼再决定。"))
                            .font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                }
                ScrollView {
                    Text(verbatim: Teach.block()).font(.system(size: 11, design: .monospaced)).textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading).padding(6)
                        .environment(\.layoutDirection, .leftToRight)   // the lines are Chinese or English, whatever the page
                }
                .frame(maxHeight: 150)
                .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 6))
                .accessibilityLabel(L("要加的几句话"))
                HStack {
                    if t.targets.contains(where: { !$0.added }) { Button(L("同意，加上")) { t.add() } }
                    if t.targets.contains(where: { $0.added }) { Button(L("移除")) { t.remove() } }
                }
            }
            if let p = t.problem {
                Text(p).font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
        .onAppear { t.refresh() }
    }
}
