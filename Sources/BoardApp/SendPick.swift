import Foundation

// MARK: - Where an instruction goes by default
//
//  1. A new conversation opens in the user's VS Code, not in another environment. The environment of whichever AI
//     conversation changed state last says where an AI is busy, not where the user is.
//  2. When the project has a conversation open, the instruction goes to it by default (copied, its window comes
//     forward, the user pastes), and a new conversation opens only when there is none.
//
// These are defaults: every choice is still listed in the confirmation window, and nothing leaves before the user sends it.
//
// The user may talk to several AIs in several VS Codes, so the one a new conversation opens in is decided by where the
// project itself is or was open (SendRooms); `rooms` below only breaks ties there and orders the ones not offered first.

enum SendPick {
    /// What the choice needs to know about one conversation.
    struct Talk {
        let id: String
        let repo: String
        let item: String?               // the plan item on its task card
        let inPlan: Bool                // its task card says it works inside the plan
        let busy: Bool
        let asked: Date?                // the user's latest instruction to it
        let since: Date                 // when its state last changed
        let codex: Bool
    }

    private static func sorted(_ all: [Talk], by key: (Talk) -> [Double]) -> [String] {
        all.map { ($0.id, key($0)) }.sorted { a, b in
            for (x, y) in zip(a.1, b.1) where x != y { return x < y }
            return a.0 < b.0
        }.map(\.0)
    }

    private static func newest(_ d: Date?) -> Double { -(d ?? .distantPast).timeIntervalSince1970 }

    /// The project's open conversations, the one to continue with first: the one the instruction was asked from; then
    /// Claude before Codex (the instructions are written for Claude Code); then the one whose task card is on the same
    /// plan item; then the ones working inside the plan; then the one the user spoke to last; then one that is waiting.
    static func toContinue(_ all: [Talk], named: String?, item: String?) -> [String] {
        let it = (item ?? "").isEmpty ? nil : item
        return sorted(all) { t in
            [t.id == named ? 0 : 1, t.codex ? 1 : 0, it != nil && t.item == it ? 0 : 1, t.inPlan ? 0 : 1, newest(t.asked), t.busy ? 1 : 0, newest(t.since)]
        }
    }

    /// The conversation an instruction goes to when the user changes nothing. A Codex conversation is never the default.
    static func defaultTalk(_ all: [Talk], named: String?, item: String?) -> String? {
        let claude = all.filter { !$0.codex || $0.id == named }
        return toContinue(claude, named: named, item: item).first
    }

    /// The conversations whose VS Code a new conversation opens in, best first: where this project already has
    /// conversations, then where the user spoke last.
    static func rooms(_ all: [Talk], repo: String) -> [String] {
        sorted(all.filter { !$0.codex }) { t in [t.repo == repo ? 0 : 1, newest(t.asked), newest(t.since)] }
    }

    /// 「plan|<repo>|<version>|<item>|<action>」 → the item, when the instruction is about one.
    static func item(ofKey key: String?) -> String? {
        guard let p = key?.components(separatedBy: "|"), p.count == 5, p[0] == "plan", !p[3].isEmpty else { return nil }
        return p[3]
    }
}
