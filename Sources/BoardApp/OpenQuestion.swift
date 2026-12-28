import Foundation

/// A question the AI put to the user that has no answer yet (Claude's AskUserQuestion, or a plan waiting for a yes).
/// Claude's status file keeps saying "busy" the whole time the question is on screen, so on its own it counts a
/// session that is waiting for the user as one that is working. In the session record the question
/// is on disk before its answer, the answer comes as a tool_result with the same id, and the AI does not start
/// another message in between.
struct OpenQuestion: Equatable {
    let id: String          // tool_use id
    let message: String     // id of the assistant message that asked
    let text: String
    let at: Date

    /// The question in a tool call, or nil when the tool does not wait for the user.
    static func asked(tool: String, input: [String: Any], id: String, message: String, at: Date) -> OpenQuestion? {
        switch tool {
        case "AskUserQuestion":
            let qs = input["questions"] as? [[String: Any]] ?? []
            let first = (qs.first?["question"] as? String) ?? (input["question"] as? String) ?? ""
            let more = qs.count > 1 ? L("（一共 \(qs.count) 个问题）") : ""
            return OpenQuestion(id: id, message: message, text: (first.isEmpty ? L("在等你回答一个问题") : oneLine(plainText(first), 200)) + more, at: at)
        case "ExitPlanMode":
            return OpenQuestion(id: id, message: message, text: L("写好了一份计划，等你看过再动手"), at: at)
        default: return nil
        }
    }

    /// Whether this transcript record shows the question is over: answered, dismissed, or the AI has moved on.
    func isOver(after r: [String: Any]) -> Bool {
        guard let type = r["type"] as? String, type == "user" || type == "assistant", let msg = r["message"] as? [String: Any] else { return false }
        if type == "assistant" { return (msg["id"] as? String ?? "") != message }
        guard let content = msg["content"] as? [[String: Any]] else { return true }
        let results = content.filter { ($0["type"] as? String) == "tool_result" }
        // A result for another tool called in the same message says nothing about the question.
        return results.isEmpty || results.contains { ($0["tool_use_id"] as? String) == id }
    }
}

extension LiveSession {
    /// Working or waiting, and since when: the status file's answer, corrected by an open question.
    var settled: (busy: Bool, since: Date) {
        if fileBusy, let q = question { return (false, q.at) }
        return (fileBusy, fileSince)
    }
}
