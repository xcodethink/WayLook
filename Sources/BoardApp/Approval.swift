import Foundation

// MARK: - Waiting for approval: an AI stopped at a permission prompt
//
// While that question is on screen, Claude Code's status file (~/.claude/sessions/<pid>.json) goes from
//     "status": "busy"   to   "status": "waiting", "waitingFor": "permission prompt"
// after the call, and back to "busy" when the user answers. Busy-or-not alone would count the conversation under the
// waiting group but show the last thing the AI had said, not that it is asking for a yes.
//
// The board reads those two fields. A conversation that waits for a permission gets an open question like an AI's
// multiple-choice question: a line saying it waits for approval, with what it wants to run (the call the transcript
// has shown and no result has come back for), and the answer button brings its window forward. The answer is still
// given in that window.
// The board has no yes or no of its own, installs nothing into Claude Code, and changes no settings.
//
// Unlike AskUserQuestion, a permission question does not leave the status at "busy".

enum Approval {
    /// What Claude writes into 「waitingFor」 while a permission question is on screen.
    static let permission = "permission prompt"

    /// A tool call the transcript has shown and no result has come back for.
    struct Call { let id: String; let message: String; let name: String; let text: String }

    /// The id of the question when the transcript has not shown the call yet (the status file can come first).
    static let unnamed = "approval"

    static func words(for c: Call?) -> String {
        guard let c else { return L("等你批准：一个操作") }
        // The call that waits is a sub-agent's own; this conversation's record only has the sub-agent.
        if c.name == "Agent" || c.name == "Task" { return L("等你批准：子代理里的一步操作") }
        return L("等你批准：") + c.text
    }

    /// Brings the open question in line with what Claude's status file says. true when something changed.
    /// Called when the status file was read, and after transcript records came in.
    @discardableResult
    static func settle(_ s: LiveSession) -> Bool {
        guard s.fileWaitingFor == permission else {
            guard let id = s.asking else { return false }
            if s.question?.id == id { s.question = nil }
            s.asking = nil
            // What it said before it had to ask comes back, so the last-said line does not keep the question for ever.
            if let before = s.saidBeforeAsking, s.unshown.said == nil || s.unshown.said == s.approvalNote { s.unshown.said = before }
            s.saidBeforeAsking = nil; s.approvalNote = nil
            return true
        }
        // The transcript has already shown the answer to this very wait (a result came in); the status file follows.
        if s.answeredWait == s.fileSince { return false }
        // Another kind of question is open (AskUserQuestion, a plan): that one stays.
        if s.question != nil && s.asking == nil { return false }
        let call = s.calls.first, id = call?.id ?? unnamed
        if s.asking == id && s.question?.id == id { return false }
        if s.saidBeforeAsking == nil { s.saidBeforeAsking = s.unshown.said ?? s.lastSaid }
        let q = OpenQuestion(id: id, message: call?.message ?? "", text: words(for: call), at: s.fileSince)
        s.question = q; s.asking = id
        s.unshown.said = q.text; s.approvalNote = q.text
        return true
    }
}
