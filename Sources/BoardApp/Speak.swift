import SwiftUI
import AppKit

// MARK: - A line said to someone who uses a screen reader
//
// On screen, a send that failed only changes a line of orange words beside the button, and an AI stopping to wait
// only turns the menu bar icon orange; both are also said. Nothing is said when no screen reader is on.

enum Speak {
    static func say(_ text: String) {
        guard NSWorkspace.shared.isVoiceOverEnabled, !text.isEmpty else { return }
        AccessibilityNotification.Announcement(text).post()
    }

    private static var stopped: [String] = []
    private static var due = false

    /// A conversation stopped and waits for the user. Several within three seconds are said as one line.
    static func waiting(_ project: String) {
        guard NSWorkspace.shared.isVoiceOverEnabled else { return }
        stopped.append(project)
        guard !due else { return }
        due = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) {
            let names = stopped; stopped = []; due = false
            say(names.count == 1 ? L("\(names[0]) 的 AI 停下来等你了") : L("\(names.count) 个 AI 停下来等你了"))
        }
    }
}
