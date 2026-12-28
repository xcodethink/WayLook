import SwiftUI
import AppKit

// The resident entry points: the menu bar icon and panel, and the Dock icon's menu
// for when macOS hides the menu bar icon. Same data as Now and Overview; clicking a row opens the main window there.

// MARK: - Opening the main window at a place

enum BoardWindow {
    /// SwiftUI's openWindow(id: "main"), captured from the menu bar label, which lives as long as the app.
    static var openAction: (() -> Void)?

    static func open() {
        NSApp.activate(ignoringOtherApps: true)
        if let open = openAction { open() }
        else { AppWindow.main?.makeKeyAndOrderFront(nil) }
    }
}

extension AppModel {
    /// The session's task card in Now.
    func show(session id: String) {
        page = .now
        BoardWindow.open()
        // RootView clears the selection when the page changes, so select on the next turn of the run loop.
        DispatchQueue.main.async { self.selectedSession = id }
    }

    /// Now showing one group only (the headline numbers in the menu bar panel).
    func show(only kind: NowFilter.Kind) {
        page = .now
        BoardWindow.open()
        DispatchQueue.main.async { NowFilter.shared.kind = kind }   // after RootView's page-change reset
    }

    /// A project's page, or Overview when the item is not about one project.
    func show(repo: RepoState?) {
        page = repo.map { .project($0.id) } ?? .overview
        BoardWindow.open()
    }

    /// Which part of the code a session is changing: the top block on the project's structure map when that map is
    /// loaded, else the folder rule the rest of the board uses. Nil until the session writes a file.
    func block(for s: LiveSession) -> String? {
        guard let p = s.actions.last(where: { $0.writes && $0.path != nil })?.path,
              let r = repos.filter({ p.hasPrefix($0.path + "/") }).max(by: { $0.path.count < $1.path.count }) else { return nil }
        let rel = String(p.dropFirst(r.path.count + 1))
        if let g = ArchStore.shared.graphs[r.id] {
            let chain = g.chain(g.nodeFor(rel: rel))
            if chain.count >= 2 { return chain[1].name }
        }
        return rel.contains("/") ? codeArea(rel) : L("根目录")
    }

    /// 「project › block」 for one line.
    func whereText(_ s: LiveSession) -> String {
        let c = card(for: s)
        let place = block(for: s) ?? c?.channel
        return (c?.project ?? s.repo) + ((place?.isEmpty == false) ? " › " + place! : "")
    }

    /// 「type · Step i/n」, or what is missing.
    func metaText(_ s: LiveSession) -> String {
        guard let c = card(for: s) else { return s.isCodex ? L("Codex · 不登记任务卡") : L("没有登记任务卡") }
        var parts = [c.type ?? L("类型没登记")]
        if let st = c.steps, !st.isEmpty { parts.append(L("第 \(c.currentStep?.index ?? st.count)/\(st.count) 步")) }
        return parts.joined(separator: " · ")
    }

    /// Items for the menus: the Overview list without the waiting sessions, which are listed on their own.
    var menuDecisions: [Decision] { Array(decisions.filter { !$0.id.hasPrefix("wait-") }.prefix(3)) }
}

// MARK: - Menu bar icon

/// One number only: how many sessions wait for you. Orange when someone waits; otherwise a dim mark drawn as a
/// template image so macOS tints it for a light or dark menu bar (filled = AI working, ring = nothing going on).
enum BarIcon {
    static let height: CGFloat = 16
    /// The waiting colour on each menu bar. The menu bar is light or dark with the system, unlike the app's windows.
    /// On a dark bar it is Color.wait; on a light bar that is too faint for a number, so a darker orange is used there.
    static let waitOnDark: UInt32 = 0xf08a4b, waitOnLight: UInt32 = 0xb8430c

    /// The same picture object for the same state: a new object each time the label is looked at again makes the system
    /// redraw the menu bar item each time.
    private static var made: [String: NSImage] = [:]

    static func image(waiting n: Int, busy: Int) -> NSImage {
        let key = "\(n)-\(busy > 0)-\(Lang.shared.code)"      // the language too: the picture carries what a screen reader says
        if let i = made[key] { return i }
        let i = draw(waiting: n, busy: busy)
        made[key] = i
        return i
    }

    private static func draw(waiting n: Int, busy: Int) -> NSImage {
        let text = n > 0 ? "\(n)" : ""
        let font = NSFont.monospacedDigitSystemFont(ofSize: 13, weight: .semibold)
        let ring: CGFloat = 10
        let tsize = (text as NSString).size(withAttributes: [.font: font])
        let width = ring + 3 + (text.isEmpty ? 0 : tsize.width + 3)
        let img = NSImage(size: NSSize(width: width, height: height), flipped: false) { _ in
            // Without a number the system colours the picture itself. A number is drawn in colour, so it has to follow
            // the menu bar here: this block runs once for each look the picture is drawn in, light and dark, so the
            // picture is kept and still right on either bar.
            let darkBar = NSAppearance.currentDrawing().bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            let color: NSColor = n > 0 ? NSColor(hex: darkBar ? waitOnDark : waitOnLight) : NSColor.black.withAlphaComponent(0.55)
            let box = NSRect(x: 1.5, y: (height - ring) / 2, width: ring, height: ring)
            if n == 0 && busy > 0 {
                color.setFill(); NSBezierPath(ovalIn: box.insetBy(dx: 1, dy: 1)).fill()
            } else {
                color.setStroke(); let p = NSBezierPath(ovalIn: box); p.lineWidth = 1.8; p.stroke()
            }
            if !text.isEmpty {
                (text as NSString).draw(in: NSRect(x: ring + 5, y: (height - tsize.height) / 2, width: tsize.width + 1, height: tsize.height),
                                        withAttributes: [.font: font, .foregroundColor: color])
            }
            return true
        }
        img.isTemplate = n == 0
        // What a screen reader calls the menu bar item: the view that shows a picture uses the picture's own description.
        img.accessibilityDescription = n > 0 ? L("WayLook，\(n) 个会话等你") : busy > 0 ? L("WayLook，有 AI 在干活，没有人等你") : L("WayLook，没有 AI 在干活")
        return img
    }
}

struct BarLabel: View {
    @Environment(AppModel.self) private var m
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        let n = m.waitingSessions.count, b = m.busySessions.count
        Image(nsImage: BarIcon.image(waiting: n, busy: b))
            .accessibilityLabel(n > 0 ? L("\(n) 个会话等你，\(b) 个在干活") : (b > 0 ? L("没有人等你，\(b) 个在干活") : L("没有 AI 在干活")))
            .onAppear { BoardWindow.openAction = { openWindow(id: "main") } }
    }
}

// The panel under the icon is in BarPanel.swift.

// MARK: - Dock icon menu (the way in when the menu bar icon is hidden)

final class BoardAppDelegate: NSObject, NSApplicationDelegate {
    func applicationDockMenu(_ sender: NSApplication) -> NSMenu? { DockMenu.build(AppModel.shared) }
    /// The usage count starts at launch so the Allowance page is ready when opened (the first full count takes a while).
    func applicationDidFinishLaunching(_ notification: Notification) {
        Notify.shared.start()
        UsageStore.shared.start()
        LoginItem.shared.applyDefault()
        Health.shared.start()
        ProcWatch.shared.start()
        Updates.shared.start()
    }
}

final class ClosureMenuItem: NSMenuItem {
    private var run: (() -> Void)?
    convenience init(_ title: String, _ run: @escaping () -> Void) {
        self.init(title: title, action: #selector(fire), keyEquivalent: "")
        self.run = run
        self.target = self
    }
    @objc private func fire() { run?() }
}

enum DockMenu {
    static func build(_ m: AppModel) -> NSMenu {
        let menu = NSMenu()
        menu.autoenablesItems = false
        func header(_ t: String) {
            let i = NSMenuItem(title: t, action: nil, keyEquivalent: ""); i.isEnabled = false; menu.addItem(i)
        }
        let w = m.waitingSessions, b = m.busySessions
        header(w.isEmpty ? L("没有人等你") : L("\(w.count) 个等你"))
        for s in w {
            menu.addItem(ClosureMenuItem(L("\(m.whereText(s))　停下 \(Int(s.waitingMinutes(at: Date()))) 分钟")) { m.show(session: s.id) })
        }
        if !b.isEmpty {
            header(L("\(b.count) 个在干活"))
            for s in b { menu.addItem(ClosureMenuItem(L("\(m.whereText(s))　\(m.metaText(s))")) { m.show(session: s.id) }) }
        }
        let ds = m.menuDecisions
        if !ds.isEmpty {
            menu.addItem(.separator())
            header(L("要你拍板"))
            for d in ds {
                let t = d.text.count > 60 ? String(d.text.prefix(59)) + "…" : d.text
                menu.addItem(ClosureMenuItem(t) { m.show(repo: d.repo) })
            }
        }
        menu.addItem(.separator())
        menu.addItem(ClosureMenuItem(L("打开 WayLook")) { BoardWindow.open() })
        return menu
    }
}
