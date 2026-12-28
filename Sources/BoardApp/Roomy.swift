import SwiftUI

// What can be clicked is at least 24 × 24 points (WCAG 2.2, 2.5.8).
// Text rows and small symbols are drawn smaller than that, so the click area grows past the drawing.

extension View {
    /// For the label of a plain button: the click area reaches `v` points further up and down and `h` to each side.
    /// Nothing moves; the layout still counts the drawing's own size.
    func roomy(_ v: CGFloat = 5, _ h: CGFloat = 0) -> some View {
        padding(.vertical, v).padding(.horizontal, h).contentShape(Rectangle()).padding(.vertical, -v).padding(.horizontal, -h)
    }

    /// For cards and rows that react to a click but are not buttons, because they hold buttons themselves: with the
    /// system's keyboard navigation on, Tab reaches them, Return or Space does what a click does. A click does not take the focus.
    func byKeyboard(_ act: @escaping () -> Void) -> some View {
        // Only the press itself: a key held down repeats, and most of these open on one press and close on the next.
        focusable(true, interactions: .activate).onKeyPress(keys: [.return, .space], phases: .down) { _ in act(); return .handled }
    }
}

/// A plain button that is only words.
struct WordButton: View {
    let text: String
    let act: () -> Void
    init(_ text: String, act: @escaping () -> Void) { self.text = text; self.act = act }
    var body: some View { Button(action: act) { Text(text).roomy(6, 3) }.buttonStyle(.plain) }
}
