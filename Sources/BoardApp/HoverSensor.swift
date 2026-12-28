import SwiftUI
import AppKit

// MARK: - Told when the pointer comes in and when it leaves, nothing in between
//
// Used in place of SwiftUI's `.onHover` everywhere in the board. With a single `.onHover` on a page SwiftUI asks the
// system for every movement of the pointer, and on each one goes through the page to find what is under it, every
// piece of text included, which costs more the more text there is. Without any `.onHover` SwiftUI does not ask for
// movements at all. Here the system tells a small view behind the card or row when the pointer crosses its edge, the
// way the word explanations work. So no view in the board uses `.onHover`.

extension View {
    /// `act(true)` when the pointer comes over this view, `act(false)` when it leaves.
    func hovering(_ act: @escaping (Bool) -> Void) -> some View { background(HoverSensor(act: act)) }
}

private struct HoverSensor: NSViewRepresentable {
    let act: (Bool) -> Void
    func makeNSView(context: Context) -> HoverSensorView { let v = HoverSensorView(); v.act = act; return v }
    func updateNSView(_ v: HoverSensorView, context: Context) { v.act = act }
    static func dismantleNSView(_ v: HoverSensorView, coordinator: ()) { v.set(false) }
}

/// As large as the card or row it sits behind; it never takes part in clicks.
class HoverSensorView: NSView {
    var act: ((Bool) -> Void)?
    private var inside = false
    private var area: NSTrackingArea?
    private var check: Timer?

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if area == nil {
            // In the visible part only, so a row scrolled out of sight is not under the pointer; in any window of the
            // board, in front or not, because the menu bar panel is not the front window while it is open.
            let a = NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self, userInfo: nil)
            addTrackingArea(a); area = a
        }
        // The page moved under a pointer that stood still (scrolling, rows changing place): the system sends nothing
        // then, so look once where the pointer is. Only in the window the user is working in.
        if let w = window, w.isKeyWindow { set(pointerIsOver()) }
    }

    override func mouseEntered(with event: NSEvent) { set(true) }
    override func mouseExited(with event: NSEvent) { set(false) }
    override func viewWillMove(toWindow w: NSWindow?) { if w == nil { set(false) } }

    /// Where the pointer is, in the window's coordinates; nil while the window cannot be seen (hidden, closed, covered).
    func pointer(in w: NSWindow) -> NSPoint? {
        guard w.isVisible, w.occlusionState.contains(.visible) else { return nil }
        return w.mouseLocationOutsideOfEventStream
    }

    // Within its own bounds as well: a view does not clip to its bounds by default (macOS 14 on), and its visibleRect
    // then reaches past them, as far as its parent can be seen.
    private func pointerIsOver() -> Bool {
        guard let w = window, let p = pointer(in: w) else { return false }
        return visibleRect.intersection(bounds).contains(convert(p, from: nil))
    }

    func set(_ now: Bool) {
        guard now != inside else { return }
        inside = now
        check?.invalidate(); check = nil
        if now { watch() }
        act?(now)
    }

    // While lit, look every 0.4 s whether the pointer is still over it, and go dark when it is not. The system only
    // says the pointer left a view if it had said the pointer came in. A view lit by the look in updateTrackingAreas,
    // or one that moved away from a pointer standing still, gets no "came in" from the system, and would stay lit
    // until the pointer crossed it. Only the one or two lit views look; the others cost nothing.
    private func watch() {
        let t = Timer(timeInterval: 0.4, repeats: true) { [weak self] t in
            MainActor.assumeIsolated {
                guard let self else { t.invalidate(); return }
                if !self.pointerIsOver() { self.set(false) }
            }
        }
        t.tolerance = 0.1
        RunLoop.main.add(t, forMode: .common)    // also while a scroll is being tracked
        check = t
    }
}
