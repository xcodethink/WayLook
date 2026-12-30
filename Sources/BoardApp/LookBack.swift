import Foundation

// MARK: - What lies before the part of a record that is read first
//
// A conversation's record is read from near its end, and a busy one can grow past that part. The files it wrote within
// `ArchSeen.recent` are therefore looked up in the lines before it, off the main thread, each time the record is read
// from its end. Without them, two conversations writing in one folder would show no warning until each writes again
// (Clash.swift).

enum LookBack {
    /// The lines of a file before `place` (nil: its end), a megabyte at a time, the last piece first; within a piece the
    /// lines keep their order. Goes on while `more` says so, 48 MB at most.
    static func pieces(of path: String, before place: UInt64? = nil, _ more: ([Data]) -> Bool) {
        guard let h = FileHandle(forReadingAtPath: path) else { return }
        defer { try? h.close() }
        let from = Int(place ?? ((try? h.seekToEnd()) ?? 0)), chunk = 1 << 20, most = 48 << 20
        var end = from, cut = Data(), on = true
        while on && end > 0 && from - end < most {
            // Each megabyte is given back before the next is read: on a background queue nothing is released until the
            // whole look back is over.
            autoreleasepool {
                let start = max(0, end - chunk)
                try? h.seek(toOffset: UInt64(start))
                var data = (try? h.read(upToCount: end - start)) ?? Data()
                data.append(cut)
                var lines = data.split(separator: 0x0A, omittingEmptySubsequences: false)
                // The first line may have begun before this piece; it is finished with the next one.
                cut = start > 0 && !lines.isEmpty ? Data(lines.removeFirst()) : Data()
                end = start
                on = more(lines)
            }
        }
    }

    // MARK: Claude

    /// The tools whose call is a write (`Act`), as a record spells them.
    private static let writeMarks = ["Edit", "MultiEdit", "Write", "NotebookEdit"].map { Data("\"name\":\"\($0)\"".utf8) }

    /// The files a Claude conversation wrote within `ArchSeen.recent`, from the lines before `place`, oldest first.
    static func claudeWrites(in path: String, before place: UInt64, now: Date) -> [Action] {
        var out: [Action] = []
        pieces(of: path, before: place) { lines in
            out = lines.flatMap { line -> [Action] in
                guard writeMarks.contains(where: { line.range(of: $0) != nil }), let r = object(line), r["type"] as? String == "assistant",
                      (r["isSidechain"] as? Bool) != true, let t = time(r),
                      let content = (r["message"] as? [String: Any])?["content"] as? [[String: Any]] else { return [] }
                return content.enumerated().compactMap { i, c in
                    c["type"] as? String == "tool_use" ? AppModel.action(c, id: (c["id"] as? String) ?? "\(r["uuid"] as? String ?? "")-\(i)", at: t) : nil
                }
            } + out
            return isRecent(lines, now, object)
        }
        return writes(out, now)
    }

    // MARK: Codex

    private static let patchMark = Data("apply_patch".utf8), turnMark = Data(#""type":"turn_context""#.utf8)

    /// The same for a Codex conversation. A patch can name a file from the folder its turn works in; `cwd` stands in where
    /// the lines read do not reach back to the start of the turn.
    static func codexWrites(in path: String, before place: UInt64, session: String, cwd: String, now: Date) -> [Action] {
        var kept: [[String: Any]] = []
        pieces(of: path, before: place) { lines in
            kept = lines.compactMap { line in
                guard !Codex.isMeta(line), line.range(of: patchMark) != nil || line.range(of: turnMark) != nil, let r = object(line) else { return nil }
                return r["type"] as? String == "turn_context" || AppModel.codexCall(r) != nil ? r : nil
            } + kept
            return isRecent(lines, now, codexObject)
        }
        var folder = cwd, out: [Action] = []
        for (i, r) in kept.enumerated() {
            if let call = AppModel.codexCall(r) {
                if let t = time(r) { out += AppModel.codexActions(call, id: AppModel.codexRowID(session, r, i, t), cwd: folder, at: t) }
            } else if let c = (r["payload"] as? [String: Any])?["cwd"] as? String, !c.isEmpty { folder = c }
        }
        return writes(out, now)
    }

    // MARK: Shared

    private static func object(_ line: Data) -> [String: Any]? { try? JSONSerialization.jsonObject(with: line) as? [String: Any] }
    /// session_meta is never parsed (Codex.isMeta).
    private static func codexObject(_ line: Data) -> [String: Any]? { Codex.isMeta(line) ? nil : object(line) }
    private static func time(_ r: [String: Any]) -> Date? { (r["timestamp"] as? String).flatMap { AppModel.iso.date(from: $0) } }

    private static func writes(_ all: [Action], _ now: Date) -> [Action] {
        all.filter { $0.writes && $0.path != nil && now.timeIntervalSince($0.time) < ArchSeen.recent }
    }

    /// Whether the earliest of these lines is recent, so the ones before them can be too. Yes when none carries a time.
    private static func isRecent(_ lines: [Data], _ now: Date, _ read: (Data) -> [String: Any]?) -> Bool {
        for line in lines { if let t = read(line).flatMap(time) { return now.timeIntervalSince(t) < ArchSeen.recent } }
        return true
    }
}
