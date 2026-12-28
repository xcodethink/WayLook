import SwiftUI
import AppKit
import QuartzCore

// MARK: - Light running along the working links (structure page)
//
// Adapted from token-monitor by Javis (MIT); see THIRD_PARTY_NOTICES.md.
// Light flowing along a link shows that it is working:
// - one shared clock of 2.9 s for everything, so the page breathes as one;
// - on every working link a packet of light leaves at the same moment and reaches the far end in 22 % of the
//   cycle (eased: quick start, soft landing), the port it reaches flares, the working block's edge lights up as the
//   light arrives, then the light leaves along the block's own outgoing links (a hop-by-hop relay);
// - the rest of the cycle is dark, so the light reads as a heartbeat, not as noise.
//
// Cost: Core Animation draws the light in the system compositor, so the app itself does not redraw, and nothing runs
// between waves: each cycle is started once by a timer as a one-shot animation that ends when the light goes out, capped
// at 30 frames a second.

enum FlowClock {
    static let period: CFTimeInterval = 2.9
    /// Fraction of the period a packet takes from one end to the other.
    static let travel = 0.22
    /// Outgoing links start when the block lights up.
    static let relay = 0.24

    static var ease: CAMediaTimingFunction { CAMediaTimingFunction(controlPoints: 0.32, 0.04, 0.22, 1) }
    static let frameRate = CAFrameRateRange(minimum: 15, maximum: 30, preferred: 30)
}

/// A view that lights up once per cycle.
class FlowHostView: NSView {
    let host = CALayer()

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.addSublayer(host)
    }
    required init?(coder: NSCoder) { fatalError() }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window != nil { FlowPulse.shared.add(self); needsLayout = true } else { FlowPulse.shared.remove(self) }
    }

    override func layout() {
        super.layout()
        CATransaction.begin(); CATransaction.setDisableActions(true)
        host.frame = bounds
        CATransaction.commit()
    }

    /// Start this cycle's light, one wave. `start` is the cycle's start on the media clock.
    func fire(start: CFTimeInterval) {}
    /// The beat came while this view could not be seen. The light needs nothing (each wave ends by itself); something
    /// that runs until stopped stops here.
    func rest() {}
}

/// The shared beat. Fires once per cycle for every flow view that can be seen; between the waves nothing animates.
/// A view whose window is covered, minimised, closed or behind a locked screen gets no light: it would be drawn for
/// nobody, and the system keeps compositing a running animation.
@MainActor final class FlowPulse {
    static let shared = FlowPulse()
    private let views = NSHashTable<FlowHostView>.weakObjects()
    private var timer: Timer?

    /// Whether a window can be seen right now.
    static func canSee(_ w: NSWindow?) -> Bool {
        guard let w else { return false }
        return w.isVisible && w.occlusionState.contains(.visible)
    }

    func add(_ v: FlowHostView) {
        views.add(v)
        guard timer == nil else { return }
        let P = FlowClock.period, now = CACurrentMediaTime()
        let next = (floor(now / P) + 1) * P
        let t = Timer(timeInterval: P, repeats: true) { _ in MainActor.assumeIsolated { FlowPulse.shared.beat() } }
        t.fireDate = Date(timeIntervalSinceNow: next - now - 0.05)
        t.tolerance = 0.02
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    func remove(_ v: FlowHostView) {
        views.remove(v)
        if views.allObjects.isEmpty { timer?.invalidate(); timer = nil }
    }

    private func beat() {
        let all = views.allObjects
        if all.isEmpty { timer?.invalidate(); timer = nil; return }
        let P = FlowClock.period, t0 = CACurrentMediaTime()
        let start = (t0 / P).rounded() * P
        for v in all {
            if Self.canSee(v.window) { v.fire(start: start) } else { v.rest() }
        }
    }
}

/// Builds one animation group from keyframes given in seconds from the group's start.
private enum FlowAnim {
    static func group(_ anims: [CAAnimation], begin: CFTimeInterval, active: CFTimeInterval) -> CAAnimationGroup {
        let g = CAAnimationGroup()
        g.animations = anims
        g.duration = active
        g.beginTime = begin
        g.preferredFrameRateRange = FlowClock.frameRate
        return g
    }

    static func keys(_ path: String, _ pts: [(CFTimeInterval, Double)], total: CFTimeInterval) -> CAKeyframeAnimation {
        let a = CAKeyframeAnimation(keyPath: path)
        a.values = pts.map { $0.1 }
        a.keyTimes = pts.map { NSNumber(value: min(1, max(0, $0.0 / total))) }
        a.duration = total
        return a
    }

    static func move(_ path: String, from: Double, to: Double, at: CFTimeInterval, for d: CFTimeInterval,
                     ease: CAMediaTimingFunction? = nil) -> CABasicAnimation {
        let a = CABasicAnimation(keyPath: path)
        a.fromValue = from; a.toValue = to
        a.beginTime = at; a.duration = d
        a.timingFunction = ease
        // Forwards only: a later animation on the same key must not hold its start value before it begins.
        a.fillMode = .forwards
        return a
    }
}

/// One working link: its line (SwiftUI coordinates, origin top-left), length in points, colour, and when it fires.
struct FlowLink: Equatable {
    let id: String
    let path: Path
    let length: CGFloat
    let color: NSColor
    /// In cycles: 0 for links into a working block, `FlowClock.relay` for links leaving one.
    let delay: Double
    /// Brightness, 0…1. Links that share one trunk (a block's calls to outside services) are dimmed so the shared
    /// stretch does not add up to a neon tube.
    let weight: Double

    static func == (a: FlowLink, b: FlowLink) -> Bool {
        a.id == b.id && a.length == b.length && a.delay == b.delay && a.weight == b.weight && a.color == b.color
            && a.path.boundingRect == b.path.boundingRect
    }
}

/// The packets of light for all working links of one map. Sits over the static lines, under the blocks.
struct FlowLightLayer: NSViewRepresentable {
    let links: [FlowLink]

    func makeNSView(context: Context) -> V { V() }
    func updateNSView(_ v: V, context: Context) {
        if v.links != links { v.links = links; v.needsLayout = true }
    }

    final class V: FlowHostView {
        var links: [FlowLink] = []
        private var built: (links: [FlowLink], size: CGSize)? = nil
        /// Per link: the three strokes of the packet and the port that flares.
        private var parts: [(link: FlowLink, span: Double, strokes: [(CAShapeLayer, Double)], port: CAShapeLayer?)] = []

        override func layout() {
            super.layout()
            if let b = built, b.links == links, b.size == bounds.size { return }
            built = (links, bounds.size)
            host.sublayers?.forEach { $0.removeFromSuperlayer() }
            parts = []
            guard bounds.height > 0 else { return }
            // SwiftUI draws from the top-left; this layer's origin is bottom-left.
            var flip = CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: 0, ty: bounds.height)
            for l in links {
                guard let p = l.path.cgPath.copy(using: &flip), l.length > 4 else { continue }
                // A short packet: a coloured halo with a near-white core at its front.
                let span = min(1, max(40, min(120, l.length * 0.35)) / l.length)
                let white = l.color.blended(withFraction: 0.72, of: .white) ?? .white
                var strokes: [(CAShapeLayer, Double)] = []
                for (w, c, a, s) in [(6.0, l.color, 0.40 * l.weight, span), (2.0, white, min(1, 0.95 * l.weight + 0.15), span * 0.45)] {
                    let sl = CAShapeLayer()
                    sl.path = p; sl.fillColor = nil
                    sl.strokeColor = c.withAlphaComponent(a).cgColor
                    sl.lineWidth = w; sl.lineCap = .round; sl.lineJoin = .round
                    sl.strokeStart = 0; sl.strokeEnd = 0; sl.opacity = 0
                    host.addSublayer(sl)
                    strokes.append((sl, s))
                }
                // The port it reaches flares as the light lands.
                var port: CAShapeLayer? = nil
                if !p.isEmpty {
                    let end = p.currentPoint
                    let dot = CAShapeLayer()
                    dot.path = CGPath(ellipseIn: CGRect(x: end.x - 5, y: end.y - 5, width: 10, height: 10), transform: nil)
                    dot.fillColor = l.color.withAlphaComponent(0.5 * l.weight).cgColor
                    dot.opacity = 0
                    host.addSublayer(dot)
                    port = dot
                }
                parts.append((l, span, strokes, port))
            }
        }

        override func fire(start: CFTimeInterval) {
            let P = FlowClock.period, t = FlowClock.travel * P
            for part in parts {
                let begin = start + part.link.delay * P
                let active = t + 0.08 * P
                for (sl, s) in part.strokes {
                    let g = FlowAnim.group([
                        FlowAnim.move("strokeEnd", from: 0, to: 1, at: 0, for: t, ease: FlowClock.ease),
                        FlowAnim.move("strokeStart", from: -s, to: 1 - s, at: 0, for: t, ease: FlowClock.ease),
                        // After landing, the tail glides in while the light fades (a small overshoot).
                        FlowAnim.move("strokeStart", from: 1 - s, to: 1, at: t, for: 0.07 * P),
                        FlowAnim.keys("opacity", [(0, 0), (0.025 * P, 1), (t, 1), (t + 0.05 * P, 0), (active, 0)], total: active),
                    ], begin: begin, active: active)
                    sl.add(g, forKey: "flow")
                }
                if let dot = part.port {
                    let pActive = t + 0.17 * P
                    let g = FlowAnim.group([FlowAnim.keys("opacity", [(0, 0), (t - 0.03 * P, 0), (t + 0.01 * P, 1), (t + 0.16 * P, 0), (pActive, 0)], total: pActive)],
                                           begin: begin, active: pActive)
                    dot.add(g, forKey: "port")
                }
            }
        }
    }
}

/// The edge of a working block lights up as the light arrives: the border alone brightens quickly with a soft glow and
/// fades out over about a second, then rests until the next cycle.
struct FlowBlockEdge: NSViewRepresentable {
    let cornerRadius: CGFloat
    let color: NSColor

    func makeNSView(context: Context) -> V { V() }
    func updateNSView(_ v: V, context: Context) {
        if v.r != cornerRadius || v.color != color { v.r = cornerRadius; v.color = color; v.built = nil; v.needsLayout = true }
    }

    final class V: FlowHostView {
        var r: CGFloat = 8
        var color: NSColor = .systemGreen
        var built: CGSize? = nil
        private let glow = CAShapeLayer()
        private let edge = CAShapeLayer()

        override func layout() {
            super.layout()
            guard built != bounds.size else { return }
            built = bounds.size
            host.sublayers?.forEach { $0.removeFromSuperlayer() }
            guard bounds.width > 4, bounds.height > 4 else { return }
            let rect = bounds.insetBy(dx: 0.8, dy: 0.8)
            let path = CGPath(roundedRect: rect, cornerWidth: min(r, rect.width / 2), cornerHeight: min(r, rect.height / 2), transform: nil)
            glow.path = path; glow.fillColor = nil
            glow.strokeColor = color.withAlphaComponent(0.30).cgColor
            glow.lineWidth = 8; glow.opacity = 0
            edge.path = path; edge.fillColor = nil
            edge.strokeColor = (color.blended(withFraction: 0.35, of: .white) ?? color).cgColor
            edge.lineWidth = 1.6; edge.opacity = 0
            host.addSublayer(glow)
            host.addSublayer(edge)
        }

        override func fire(start: CFTimeInterval) {
            guard host.sublayers?.isEmpty == false else { return }
            let P = FlowClock.period, t = FlowClock.travel * P
            // Up in about 120 ms as the light lands, down over about 900 ms.
            let up = t + 0.12, down = up + 0.9
            for (l, peak) in [(glow, 1.0), (edge, 0.9)] {
                l.add(FlowAnim.group([FlowAnim.keys("opacity", [(0, 0), (t, 0), (up, peak), (down, 0)], total: down)],
                                     begin: start, active: down), forKey: "arrive")
            }
        }
    }
}
