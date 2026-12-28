import Foundation

// The board decides things: who waits for you, who is off course, which commit is
// planned, how far an AI says it got. None of that may be read back from a word the board shows, because the shown
// words are translated and a decision that compared them would flip with the language. The decisions keep fixed
// codes, defined here and next to the data they come from; the words are made from the codes where they are shown.

/// What one AI step did, decided from the tool's name. Never from the word shown for it (Read, Edit, Write, Run …).
enum Act: Equatable {
    case read, edit, write, delete, command, other

    /// A Claude Code tool call, by the tool's name.
    init(claudeTool name: String) {
        switch name {
        case "Read": self = .read
        case "Edit", "MultiEdit", "NotebookEdit": self = .edit
        case "Write": self = .write
        case "Bash": self = .command
        default: self = .other
        }
    }
}

/// One sign that a session is off course. The board acts on `kind`; `text` is only shown.
struct Drift: Hashable {
    enum Kind: String { case offPlan, planItem, outOfScope, cardBehind }
    let kind: Kind
    let text: String
    /// outOfScope: the name of the file it changed.
    var file = ""
}
