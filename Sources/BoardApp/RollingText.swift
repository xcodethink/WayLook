import SwiftUI
import AppKit
import QuartzCore

// MARK: - A line of words that rolls to the next line without SwiftUI animating
//
// The card's signature: what the AI is doing right now rolls in from below, the last two steps move down under it.
// As a SwiftUI transition it would have SwiftUI work through the window on every frame of the move, for every action of
// every AI. Here the words are drawn once and Core Animation moves the two layers in the system compositor, like the
// spinner: SwiftUI sees one plain update per action.

struct RollingText: NSViewRepresentable {
    enum Ink { case primary, secondary, faint }
    enum From { case below, above }
    struct Part: Equatable { let text: String; let ink: Ink }

    /// A new id rolls; the same id with other words just changes them.
    let id: String
    let parts: [Part]
    var size: CGFloat = 14
    var weight: NSFont.Weight = .medium
    var from: From = .below
    let animate: Bool

    func makeNSView(context: Context) -> RollingLine { let v = RollingLine(); v.set(self, roll: false); return v }
    func updateNSView(_ v: RollingLine, context: Context) { v.set(self, roll: animate) }

    /// One line, as wide as its words or as the room there is, like `Text` with `lineLimit(1)`.
    func sizeThatFits(_ p: ProposedViewSize, nsView v: RollingLine, context: Context) -> CGSize? {
        CGSize(width: min(v.natural.width, p.width ?? v.natural.width), height: v.natural.height)
    }
}

final class RollingLine: NSView {
    private(set) var natural = CGSize.zero
    private var shown: (id: String, parts: [RollingText.Part], size: CGFloat, weight: NSFont.Weight)?
    private var line: Words?
    private var leaving: Words?
    static let duration: CFTimeInterval = 0.35

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.masksToBounds = true
        setAccessibilityElement(true)
        setAccessibilityRole(.staticText)
    }
    required init?(coder: NSCoder) { fatalError() }
    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }      // a click goes to the card underneath

    override func layout() {
        super.layout()
        line?.frame = bounds
    }

    func set(_ t: RollingText, roll: Bool) {
        if let s = shown, s.id == t.id, s.parts == t.parts, s.size == t.size, s.weight == t.weight { return }
        let font = NSFont.systemFont(ofSize: t.size, weight: t.weight)
        let para = NSMutableParagraphStyle(); para.lineBreakMode = .byTruncatingTail
        let words = NSMutableAttributedString()
        for p in t.parts where !p.text.isEmpty {
            words.append(NSAttributedString(string: p.text, attributes: [.font: font, .paragraphStyle: para, .foregroundColor: Self.colour(p.ink)]))
        }
        let box = words.boundingRect(with: NSSize(width: CGFloat.greatestFiniteMagnitude, height: 100), options: [.usesLineFragmentOrigin])
        let size = CGSize(width: ceil(box.width), height: ceil(NSLayoutManager().defaultLineHeight(for: font)))
        if size != natural { natural = size; invalidateIntrinsicContentSize() }
        setAccessibilityValue(words.string)

        let sameLine = shown?.id == t.id
        shown = (t.id, t.parts, t.size, t.weight)
        if sameLine, let line { line.words = words; return }
        let old = line, new = Words(words)
        new.frame = bounds
        addSubview(new); line = new
        leaving?.removeFromSuperview(); leaving = nil
        guard let old else { return }
        // 「Reduce motion」 is looked at here as well, so a caller that forgets to pass it cannot bring the roll back.
        guard roll, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion, window != nil, let a = new.layer, let b = old.layer else { old.removeFromSuperview(); return }
        // In from one edge while the line before leaves by the other, both fading: the same as `.push`.
        let step = (t.from == .below ? 1 : -1) * max(bounds.height, size.height)
        leaving = old
        CATransaction.begin()
        CATransaction.setCompletionBlock { [weak self, weak old] in
            old?.removeFromSuperview()
            if self?.leaving === old { self?.leaving = nil }
        }
        move(a, from: step, to: 0, fade: (0, 1))
        move(b, from: 0, to: -step, fade: (1, 0))
        b.opacity = 0
        CATransaction.commit()
    }

    private func move(_ l: CALayer, from: CGFloat, to: CGFloat, fade: (Float, Float)) {
        let g = CAAnimationGroup()
        let y = CABasicAnimation(keyPath: "transform.translation.y"); y.fromValue = from; y.toValue = to
        let o = CABasicAnimation(keyPath: "opacity"); o.fromValue = fade.0; o.toValue = fade.1
        g.animations = [y, o]
        g.duration = Self.duration
        g.timingFunction = CAMediaTimingFunction(controlPoints: 0.3, 0.75, 0.3, 1)      // quick start, soft landing, like `.snappy`
        g.preferredFrameRateRange = CAFrameRateRange(minimum: 30, maximum: 60, preferred: 60)
        l.add(g, forKey: "roll")
    }

    static func colour(_ ink: RollingText.Ink) -> NSColor {
        switch ink {
        case .primary: return .labelColor
        // The system's own second ink.
        case .secondary: return .secondaryLabelColor
        case .faint: return NSColor(Color.faint)
        }
    }

    /// One drawn line. Drawn again only when its words, its width or the system's look (Increase Contrast, say) change.
    final class Words: NSView {
        var words: NSAttributedString { didSet { needsDisplay = true } }
        init(_ w: NSAttributedString) {
            words = w
            super.init(frame: .zero)
            wantsLayer = true
            layerContentsRedrawPolicy = .onSetNeedsDisplay
            autoresizingMask = [.width]
        }
        required init?(coder: NSCoder) { fatalError() }
        override var isFlipped: Bool { true }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
        override func setFrameSize(_ s: NSSize) { let was = frame.size; super.setFrameSize(s); if s != was { needsDisplay = true } }
        override func viewDidChangeEffectiveAppearance() { needsDisplay = true }
        override func draw(_ dirty: NSRect) {
            words.draw(with: bounds, options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
        }
    }
}
