import SwiftUI
import AppKit

// When the page is redrawn.
//
// Records are read the moment they are written, but a page redraw lays out the whole window, and a few working AIs
// write several records a second. Redrawing on each one costs CPU even with the screen locked, and far more
// on screen, nearly all of it layout and animation. So what the records add is collected per
// session and put on the page in one go, every 3 s while a window can be seen. While none can, it waits until one
// comes into view: a page nobody can see would still be laid out and drawn again, and a drawing of the whole window
// takes a lot of memory for a moment. Anything that changes who is working and who is waiting for the user does not
// wait: it shows at once, and the menu bar numbers with it.

/// What a session's records have added since the page last showed them. While no window can be seen this waits for
/// as long as that lasts, hours perhaps, so it keeps only what the page would keep: the last 40 steps and the last 40
/// folders, and the file writes before those (the structure page goes by the writes of the last 20 minutes, however
/// many steps came after them).
struct Unshown {
    static let keep = 40, keepWrites = 200
    private(set) var actions: [Action]
    /// File writes older than the last `keep` steps.
    private(set) var earlierWrites: [Action]
    var current: Action?
    var said: String?
    var ask: (String, Date)?
    var progress: ProgressLine?
    var cwd: String?
    private(set) var tops: [String]

    init(actions: [Action] = [], current: Action? = nil, said: String? = nil, ask: (String, Date)? = nil,
         progress: ProgressLine? = nil, cwd: String? = nil, tops: [String] = []) {
        self.actions = Array(actions.suffix(Self.keep))
        earlierWrites = Array(actions.dropLast(Self.keep).filter { $0.writes && $0.path != nil }.suffix(Self.keepWrites))
        self.current = current; self.said = said; self.ask = ask; self.progress = progress; self.cwd = cwd
        self.tops = Array(tops.suffix(Self.keep))
    }

    /// Where reading the next records carries on from.
    var parts: ([Action], Action?, String?, (String, Date)?, ProgressLine?, String?, [String]) {
        (earlierWrites + actions, current, said, ask, progress, cwd, tops)
    }
}

/// Decides when the collected changes go on the page.
final class RefreshGate {
    static let seenGap: TimeInterval = 3
    var waiting: Set<String> = []
    private(set) var shownAt = Date.distantPast
    private var scheduled = false

    var seen: Bool { Self.anySeen }
    /// Whether any of the board's windows can be seen right now (not covered, minimised, or behind a locked screen).
    /// The menu bar item itself does not count: it shows only the two numbers.
    static var anySeen: Bool {
        guard let app = NSApp else { return false }
        return app.windows.contains { $0.isVisible && $0.frame.height > 60 && $0.occlusionState.contains(.visible) }
    }
    /// Whether the main window, which shows the page, can be seen. The menu bar panel and the settings are narrower
    /// (what `AppWindow.main` goes by).
    static var pageSeen: Bool {
        guard let app = NSApp else { return false }
        return app.windows.contains { isPage($0) && $0.occlusionState.contains(.visible) }
    }
    static func isPage(_ w: NSWindow) -> Bool { w.isVisible && w.frame.width > 600 }

    /// Calls `flush` now if the last one is long enough ago, otherwise once when the gap is over.
    func request(_ flush: @escaping () -> Void) {
        guard !scheduled else { return }
        let due = shownAt.addingTimeInterval(Self.seenGap).timeIntervalSinceNow
        if due <= 0 { flush(); return }
        scheduled = true
        DispatchQueue.main.asyncAfter(deadline: .now() + due) { [weak self] in
            guard let self, self.scheduled else { return }
            self.scheduled = false; flush()
        }
    }
    /// The page is up to date as of now.
    func done() { waiting = []; shownAt = Date(); scheduled = false }
}

enum Motion {
    /// A conversation changing group, cards coming and going. While this runs the cards change width and their words
    /// wrap again on every frame. A quarter of a second is still seen as a move and costs about half of the default
    /// half second.
    /// No bounce, here and in every other animation of the app. When a change made inside an animation also changes
    /// the window's size, a spring that overshoots leaves the content asking for a few points more than the window;
    /// the window grows again on every pass and never settles.
    static let move = Animation.smooth(duration: 0.25)
}

/// Moving a row to its new place animates for about half a second, and every frame of that lays out the whole window,
/// each time a session starts or stops working. With several AIs busy that happens a few times a minute and
/// is most of what the board uses while it stands open beside other work. So the page only moves while the
/// user is in it; beside another app a change simply appears. The spinner and the light on the structure page are
/// drawn by the system and keep running.
/// The same with the system's 「Reduce motion」 on, for every move and fade at once.
struct StillBesideOtherApps: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var reduce
    func body(content: Content) -> some View {
        content.transaction { t in
            if reduce || !NSApp.isActive { t.animation = nil; t.disablesAnimations = true }
        }
    }
}

extension AppModel {
    /// Puts a session's collected changes on the page: at once when they cannot wait, else with the next batch, which
    /// waits for a window to come into view (`watchVisibility`, and the timer in case one did so without saying).
    func post(_ s: LiveSession, now: Bool) {
        if now { show(s); return }
        gate.waiting.insert(s.id)
        if gate.seen { gate.request { [weak self] in self?.showAll() } }
    }

    func showAll() {
        let ids = gate.waiting
        gate.done()
        for s in sessions where ids.contains(s.id) { show(s) }
    }

    func show(_ s: LiveSession) {
        let p = s.unshown
        s.unshown = Unshown(current: p.current)
        gate.waiting.remove(s.id)
        var seen = Set(s.actions.map(\.id))
        let fresh = p.actions.filter { seen.insert($0.id).inserted }
        if !fresh.isEmpty { s.actions = Array((s.actions + fresh).suffix(Unshown.keep)); lastEventAt = Date() }
        let wrote = p.earlierWrites + fresh
        if wrote.contains(where: { $0.writes && $0.path != nil }) { s.wrote = ArchSeen.remember(s.wrote, wrote, now: Date()) }
        let current = s.busy ? p.current : nil
        if s.current?.id != current?.id { s.current = current }
        if let said = p.said, said != s.lastSaid { s.lastSaid = said }
        if let ask = p.ask { s.lastAsk = ask.0; s.lastAskAt = ask.1 }
        if let progress = p.progress, progress != s.progress { s.progress = progress }
        if !p.tops.isEmpty { s.recentTops = Array((s.recentTops + p.tops).suffix(40)) }
        if let cwd = p.cwd, cwd != s.liveCwd { s.liveCwd = cwd; if s.isCodex, s.cwd.isEmpty { s.cwd = cwd } }
        let name = s.isCodex && (s.liveCwd ?? s.cwd).hasPrefix(Codex.scratchRoot) ? codexScratchProject(s) : projectName(for: s)
        if s.repo != name { s.repo = name }
    }

    /// Working or waiting, and since when. Animated, because the row moves between the two lists.
    @discardableResult
    func setState(_ s: LiveSession, busy: Bool, since: Date) -> Bool {
        guard s.busy != busy || abs(s.statusSince.timeIntervalSince(since)) > 0.5 else { return false }
        if s.busy && !busy { Speak.waiting(SessionUse.shown(s.repo)) }
        withAnimation(Motion.move) {
            s.busy = busy; s.statusSince = since
            if !busy { s.current = nil }
        }
        lastEventAt = Date()
        return true
    }

    /// The clock on the page moves every 10 s while a window can be seen. While none can it stands still: what reads
    /// it would be laid out and drawn again for nobody. Notices and the Dock menu go by the current time instead.
    static let clockGap: TimeInterval = 10

    /// A window that comes into view is brought up to date before anyone can read an old number; the main window is
    /// drawn again if it rested.
    func watchVisibility() {
        NotificationCenter.default.addObserver(forName: NSWindow.didChangeOcclusionStateNotification, object: nil, queue: .main) { [weak self] n in
            guard let self, let w = n.object as? NSWindow, w.frame.height > 60, w.occlusionState.contains(.visible) else { return }
            self.showAll(); self.tick = Date(); UsageStore.shared.catchUp()
            if RefreshGate.isPage(w) { self.wake() }
        }
        // The system is short of memory: let go of what can be had again, now, whatever is in view.
        let p = DispatchSource.makeMemoryPressureSource(eventMask: [.warning, .critical], queue: .main)
        p.setEventHandler { [weak self] in self?.letGo("pressure") }
        p.resume(); memoryPressure = p
    }

    // MARK: Resting

    /// `restAfter`: no window has shown the page for this long, so it is let go. `settleAfter`: after letting go, the
    /// memory is handed back once more this much later, and the figure after read 2 s after that. The redraw that took
    /// the page away gives its memory back over these seconds; handed back too early, most of it stays with the board.
    static let restAfter: TimeInterval = 600
    static let settleAfter: TimeInterval = 30

    /// Every two seconds: rests once no window has shown the page for `restAfter`, wakes when one does.
    func restOrWake(_ now: Date) {
        if RefreshGate.pageSeen { wake(); return }
        let since = pageHiddenSince ?? now
        pageHiddenSince = since
        if !resting, now.timeIntervalSince(since) >= Self.restAfter { letGo("hidden") }
    }

    func wake() {
        pageHiddenSince = nil
        if resting { resting = false }
    }

    /// Lets go of what can be had again: the main window's page while no window shows it, the structure maps but the
    /// one on the page in view (each is read again from its saved copy when next shown), and the memory freed by that,
    /// handed back to the system. One line in the run record says why and how much.
    func letGo(_ why: String) {
        let before = MainActor.assumeIsolated { Health.memoryNow }
        let pageSeen = RefreshGate.pageSeen
        if !pageSeen && !resting { resting = true }
        var keep: String?
        if pageSeen, case .project(let id) = page, ArchStore.shared.tab == .structure { keep = id }
        let maps = ArchStore.shared.graphs
        if maps.keys.contains(where: { $0 != keep }) { ArchStore.shared.graphs = maps.filter { $0.key == keep } }
        // Taking the page away draws the window once more, which takes as much for a moment as any redraw. The freed
        // memory is handed back once that has passed, again once the redraw has given its own back, and the figure
        // after is read when that has settled.
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) {
            malloc_zone_pressure_relief(nil, 0)
            DispatchQueue.main.asyncAfter(deadline: .now() + max(0, Self.settleAfter - 3)) {
                malloc_zone_pressure_relief(nil, 0)
                DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
                    MainActor.assumeIsolated { Health.shared.trimmed(why: why, before: before) }
                }
            }
        }
    }
}
