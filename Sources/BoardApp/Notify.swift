import AppKit
import UserNotifications

// MARK: - 「Waiting for you for over 15 minutes」 as a system notification
//
// Apple's rules for notifications: one per thing, never repeated; a click shows what it is
// about, here the conversation itself; nothing private in it, so the title of the work and not the question's words.
// It goes away by itself once the user has answered. The switch survives a restart, and so does what was already
// sent: putting in a new version must not announce the same waits again.

final class Notify: NSObject, UNUserNotificationCenterDelegate {
    static let shared = Notify()
    static let after = 15.0         // minutes
    /// The switches (off until the user turns them on), and what went out: session → the wait it was announced for, and
    /// for the 80 % and 95 % of a Claude account's week the marks of this week, so a restart or a new version does not
    /// send it again.
    static let onKey = "notifyWaiting", sentKey = "notifySent"
    static let quotaOnKey = "notifyClaudeQuota", quotaSentKey = "notifyClaudeQuotaSent"
    static var isOn: Bool {
        get { UserDefaults.standard.bool(forKey: onKey) }
        set { UserDefaults.standard.set(newValue, forKey: onKey) }
    }
    static var sent: [String: String] {
        get { UserDefaults.standard.dictionary(forKey: sentKey) as? [String: String] ?? [:] }
        set { UserDefaults.standard.set(newValue, forKey: sentKey) }
    }
    static var quotaOn: Bool {
        get { UserDefaults.standard.bool(forKey: quotaOnKey) }
        set { UserDefaults.standard.set(newValue, forKey: quotaOnKey) }
    }
    static var quotaSent: [String] {
        get { UserDefaults.standard.stringArray(forKey: quotaSentKey) ?? [] }
        set { UserDefaults.standard.set(newValue, forKey: quotaSentKey) }
    }

    struct Wait { let session: String; let since: Date }

    /// What to send and what to take away, from who waits now and what was sent before.
    static func step(_ waiting: [Wait], sent: [String: String]) -> (add: [Wait], remove: [String], sent: [String: String]) {
        // The current time, not the page clock: that one stands still while no window can be seen.
        let now = Date()
        var keep: [String: String] = [:], add: [Wait] = []
        for w in waiting {
            let k = key(w)
            if sent[w.session] == k { keep[w.session] = k }
            else if now.timeIntervalSince(w.since) > after * 60 { keep[w.session] = k; add.append(w) }
        }
        return (add, sent.filter { keep[$0.key] != $0.value }.map(\.value).sorted(), keep)
    }

    static func key(_ w: Wait) -> String { "\(w.session)@\(Int(w.since.timeIntervalSince1970))" }

    private var center: UNUserNotificationCenter? { Bundle.main.bundleIdentifier == nil ? nil : .current() }

    /// Before the app has finished launching, or a click that started the app is lost.
    func start() { center?.delegate = self; if Notify.isOn || Notify.quotaOn { look() } }

    func ask() { center?.requestAuthorization(options: [.alert, .sound]) { _, _ in self.look() } }

    /// Whether the system lets the board notify at all, so the switch does not show 「on」 while nothing can arrive.
    func look() {
        center?.getNotificationSettings { s in
            DispatchQueue.main.async { AppModel.shared.notifyDenied = s.authorizationStatus == .denied }
        }
    }
    static func openSystemSettings() {
        if let u = URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension") { NSWorkspace.shared.open(u) }
    }

    func check(_ m: AppModel) {
        guard m.notifyOn, let center else { return }
        let waiting = m.waitingSessions
        let r = Self.step(waiting.map { Wait(session: $0.id, since: $0.statusSince) }, sent: Self.sent)
        guard !r.add.isEmpty || !r.remove.isEmpty else { return }
        Self.sent = r.sent
        center.removeDeliveredNotifications(withIdentifiers: r.remove)
        for w in r.add {
            guard let s = waiting.first(where: { $0.id == w.session }) else { continue }
            let c = UNMutableNotificationContent()
            c.title = L("\(SessionUse.shown(s.repo)) 等你 \(Int(Self.after)) 分钟了")
            c.body = m.card(for: s)?.title ?? s.shownTitle
            c.userInfo = ["session": s.id]
            center.add(UNNotificationRequest(identifier: Self.key(w), content: c, trigger: nil))
        }
    }

    /// The Claude accounts nearing their weekly limit. Called at each look, whether or not a window can be seen:
    /// this is what tells the user while the board is out of sight. `pace` is the 「照现在的速度」 words of each account.
    func quota(_ qs: [ClaudeQuota], resets: [ClaudeQuota.Resets], pace: [String?]) {
        guard Self.quotaOn, let center else { return }
        let r = ClaudePace.due(qs, resets: resets, sent: Self.quotaSent)
        if r.sent != Self.quotaSent { Self.quotaSent = r.sent }
        for d in r.add {
            guard let w = ClaudePace.words(qs[d.index], pace: d.index < pace.count ? pace[d.index] : nil) else { continue }
            let c = UNMutableNotificationContent()
            c.title = w.title
            c.body = w.body
            c.userInfo = ["page": "usage"]
            center.add(UNNotificationRequest(identifier: d.key, content: c, trigger: nil))
        }
    }

    /// A conversation that keeps starting processes (ProcWatch.swift). Once per run of it; a click opens the conversation.
    func runaway(_ s: LiveSession, alarm a: ProcWatch.Alarm) {
        guard let center else { return }
        let c = UNMutableNotificationContent()
        c.title = L("\(SessionUse.shown(s.repo)) 的对话一直在开进程：现在 \(num(a.count)) 个")
        c.body = AppModel.shared.card(for: s)?.title ?? s.shownTitle
        c.userInfo = ["session": s.id]
        center.add(UNNotificationRequest(identifier: "runaway-\(s.id)-\(Int(a.since.timeIntervalSince1970))", content: c, trigger: nil))  // not UI text: an identifier
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive r: UNNotificationResponse, withCompletionHandler done: @escaping () -> Void) {
        let info = r.notification.request.content.userInfo
        if let id = info["session"] as? String { DispatchQueue.main.async { Self.open(id) } }
        if info["page"] as? String == "usage" { DispatchQueue.main.async { AppModel.shared.page = .usage; BoardWindow.open() } }
        done()
    }

    /// The conversation itself; when its window cannot be reached, its card on the board.
    static func open(_ id: String) {
        let m = AppModel.shared
        guard let s = m.sessions.first(where: { $0.id == id }), BarJump.reachable(s) else { m.show(session: id); return }
        BarJump.open(s) { if $0 != nil { m.show(session: id) } }
    }
}
