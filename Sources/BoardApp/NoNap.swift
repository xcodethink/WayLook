import Foundation

/// Keeps the system from slowing the board down while there is a conversation to watch.
///
/// An app none of whose windows can be seen is put into App Nap, and a napping app runs at the lowest priority. With the
/// machine busy (builds and tests: just when AIs are at work) the board's main thread can stand still for many seconds
/// at a time. The numbers in the menu bar, the 「waiting for you N min」 notice and the first click after a while all
/// wait on that thread.
///
/// With no conversation open there is nothing to be late for, and the system may slow the board as it likes. The Mac
/// goes to sleep as before either way: the activity asked for is the kind that allows it.
enum NoNap {
    private static var token: NSObjectProtocol?

    /// On the main thread, whenever the list of conversations has been read.
    static func watching(_ any: Bool) {
        if any, token == nil {
            token = ProcessInfo.processInfo.beginActivity(options: .userInitiatedAllowingIdleSystemSleep, reason: "有 AI 对话要盯着")  // not UI text: shows up only in the system's power log
        } else if !any, let t = token {
            ProcessInfo.processInfo.endActivity(t); token = nil
        }
    }
}
