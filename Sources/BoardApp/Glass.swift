import SwiftUI
import AppKit

// MARK: - The whole-window look
//
// Follows Apple's HIG (Materials, Sidebars, Adopting Liquid Glass):
// - "Liquid Glass forms a distinct functional layer for controls and navigation elements — like tab bars and sidebars."
//   The system draws it: the binary records the real SDK (build-app.sh), so the sidebar, toolbar, segmented tabs,
//   buttons and inspector are Liquid Glass. Nothing here re-draws them, and nothing paints behind them
//   ("Prefer to remove custom effects and let the system determine the background appearance").
// - "Don't use Liquid Glass in the content layer ... use standard materials for elements in the content layer,
//   such as app backgrounds." So the window background is a standard material blending behind the window (the
//   desktop shows through), and cards are standard materials too.
// - "Help ensure legibility by using vibrant colors on top of materials": text uses the semantic styles
//   (.primary / .secondary), which SwiftUI renders vibrant on materials. The third level is `Color.faint`
//   (`.tertiary` is too faint for small text on the near-black base; see below).
// - No light bands, spots or several coloured glows. The one exception is the single key light described at the end
//   of this note.
// - The page under the content is the same material under a deep tint: panels then sit lighter than the page, as
//   things nearer the reader should, and small text keeps its contrast. The sidebar and toolbar stay untouched
//   system glass.
// - Glass over a flat colour looks flat, so panels are frosted glass over a light. Inside the window only ONE edge on
//   the screen is bright: even, all-over light reads as a tint, and the same highlight on every panel reads as fake.
//   So: near-black page, one light source past the top-right corner (KeyLight), and each panel's top edge catches that
//   light by how close it is to it (the nearest one or two bright, the rest faint). No light bands, no glow around
//   panels.

/// The desktop seen through the window, blurred by the system (`.underWindowBackground` is the material AppKit names for
/// this place).
struct BehindWindowGlass: NSViewRepresentable {
    func makeNSView(context: Context) -> NSVisualEffectView {
        let v = NSVisualEffectView()
        v.blendingMode = .behindWindow
        v.state = .active
        v.material = .underWindowBackground
        return v
    }
    func updateNSView(_ v: NSVisualEffectView, context: Context) {}
}

/// Window background for every page: a standard material blending behind the window under a deep tone, with the key light
/// on top.
struct WindowBackdrop: View {
    /// How much of the deep tone covers the material (90 % of #07080B, near black).
    static let darkTint = 0.90
    static let darkTone = NSColor(hex: 0x07080b)
    var body: some View {
        ZStack {
            BehindWindowGlass()
            Color(nsColor: Self.darkTone).opacity(Self.darkTint)
            KeyLight()
        }
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { LightField.shared.page = $0 }
        .allowsHitTesting(false)
    }
}

/// Where the page is in the window, so panels know how far they are from the light.
@MainActor @Observable final class LightField {
    static let shared = LightField()
    var page: CGRect = .zero
    /// The light source: just past the page's top-right corner.
    var source: CGPoint { CGPoint(x: page.maxX, y: page.minY - page.height * 0.10) }
    /// How much light a panel's top edge catches, 0 (far) … 1 (nearest). Measured at 70 % along its top edge,
    /// the side that faces the light.
    func catchLight(_ f: CGRect) -> Double {
        guard page.width > 0 else { return 0 }
        let L = max(page.width, page.height)
        let p = CGPoint(x: f.minX + f.width * 0.7, y: f.minY)
        let d = hypot(p.x - source.x, p.y - source.y)
        let near = L * 0.30, far = L * 0.75
        let k = max(0, min(1, (far - d) / (far - near)))
        return k * k
    }
}

/// One light just past the top-right corner of the page, fading out across it. Drawn once.
struct KeyLight: View {
    var body: some View {
        GeometryReader { g in
            let L = max(g.size.width, g.size.height)
            RadialGradient(stops: [.init(color: Color(nsColor: NSColor(hex: 0x4f91ff)).opacity(0.56), location: 0),
                                   .init(color: Color(nsColor: NSColor(hex: 0x4f91ff)).opacity(0.20), location: 0.45),
                                   .init(color: .clear, location: 1)],
                           center: UnitPoint(x: 1.0, y: -0.10), startRadius: 0, endRadius: L * 0.70)
        }
        .drawingGroup()
    }
}

/// A content panel: frosted glass (the thinnest standard material under a deep tone, which keeps text
/// readable over the light) with a faint top-down sheen, a hairline, and a top edge that catches
/// the key light by how close the panel is to it (`LightField`): .70 for the nearest, .14 for the far ones,
/// brightest 70 % along the top (the side facing the light), gone by 40 % of the height (at most 160 pt).
struct ContentPanel: ViewModifier {
    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: T.glassRadius, style: .continuous)
        content
            .background {
                ZStack {
                    shape.fill(.ultraThinMaterial)
                    PanelVeil(shape: shape)
                    shape.fill(LinearGradient(colors: [Color.white.opacity(0.060), Color.white.opacity(0.018)], startPoint: .top, endPoint: .bottom))
                }
            }
            .overlay(shape.strokeBorder(Color.white.opacity(0.12), lineWidth: 1).allowsHitTesting(false))
            .overlay(LitEdge(shape: shape).allowsHitTesting(false))
    }
}

/// The deep tone over a dark panel's frosted glass: 55 % far from the key light, up to 90 % for the panel nearest
/// to it, where the light behind would otherwise wash out small grey text.
private struct PanelVeil: View {
    let shape: RoundedRectangle
    var body: some View {
        GeometryReader { g in
            shape.fill(Color(nsColor: NSColor(hex: 0x0b0d12)).opacity(0.55 + 0.35 * LightField.shared.catchLight(g.frame(in: .global))))
        }
    }
}

/// The top edge of a dark panel, lit by the key light.
private struct LitEdge: View {
    let shape: RoundedRectangle
    var body: some View {
        GeometryReader { g in
            let f = g.frame(in: .global)
            let peak = 0.14 + 0.56 * LightField.shared.catchLight(f)
            let fade = min(0.4, 160 / max(1, f.height))
            let rim = Color(nsColor: NSColor(hex: 0xe4eeff))
            shape.strokeBorder(LinearGradient(stops: [.init(color: rim.opacity(peak), location: 0),
                                                      .init(color: rim.opacity(peak * 0.35), location: fade * 0.4),
                                                      .init(color: .clear, location: fade)],
                                              startPoint: .top, endPoint: .bottom), lineWidth: 1)
                .mask(LinearGradient(stops: [.init(color: .white.opacity(0.25), location: 0), .init(color: .white, location: 0.7),
                                             .init(color: .white.opacity(0.45), location: 1)], startPoint: .leading, endPoint: .trailing))
        }
    }
}

/// Second-level text that stays readable on the system glass of the right-hand inspector.
/// In the main window it is the system `.secondary`, which the system brightens on our tinted panels. On the
/// inspector's Liquid Glass it is not brightened and would be fainter than `Color.faint`, the level below it, so there
/// it is a fixed grey: white 68 %, as bright as `.secondary` in the main window.
struct SecondaryInk: ShapeStyle {
    func resolve(in env: EnvironmentValues) -> some ShapeStyle {
        env.onSystemGlass ? AnyShapeStyle(Color(white: 0.68)) : AnyShapeStyle(.secondary)
    }
}

extension ShapeStyle where Self == SecondaryInk {
    static var secondaryInk: SecondaryInk { SecondaryInk() }
}

/// `Color.faint` for words drawn straight on system glass (the right-hand inspector). The glass takes on what is behind
/// the window; 66 % white keeps 4.5 : 1 over a lighter window too, and stays a step below `SecondaryInk`'s 68 %.
struct FaintInk: ShapeStyle {
    func resolve(in env: EnvironmentValues) -> some ShapeStyle {
        env.onSystemGlass ? AnyShapeStyle(Color(white: 0.66)) : AnyShapeStyle(Color.faint)
    }
}

extension ShapeStyle where Self == FaintInk {
    static var faintInk: FaintInk { FaintInk() }
}

private struct OnSystemGlassKey: EnvironmentKey { static let defaultValue = false }

extension EnvironmentValues {
    /// True inside views drawn straight on system glass (the right-hand inspector).
    var onSystemGlass: Bool {
        get { self[OnSystemGlassKey.self] }
        set { self[OnSystemGlassKey.self] = newValue }
    }
}

extension Color {
    /// The faintest text (notes, sources, times, "—"), in place of the system's `.tertiary`, which is too faint on dark
    /// panels. White 60 %, one step below `.secondary`: at least 4.5 : 1 on the page, on the panels and on a card under
    /// the pointer, whose ground is a little lighter.
    static let faint = Color(nsColor: NSColor(white: 0.60, alpha: 1))
}

extension View {
    /// A content panel on a standard material (not Liquid Glass, which HIG reserves for controls and navigation).
    /// `fill` is only used to show hover; `selected` draws the accent outline.
    func glassCard(fill: Color = .tile, selected: Bool = false) -> some View {
        modifier(GlassCard(hover: fill == .tileHover, selected: selected))
    }
}

private struct GlassCard: ViewModifier {
    let hover: Bool
    let selected: Bool
    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: T.glassRadius, style: .continuous)
        content
            .modifier(ContentPanel())
            .overlay { if hover { shape.fill(.primary.opacity(0.04)).allowsHitTesting(false) } }
            .overlay { if selected { shape.strokeBorder(Color.accentColor, lineWidth: 2) } }
    }
}

/// A headline number in the face and ink of every page's headline numbers (BigNumber), with a small grey label under it.
struct HeroStat: View {
    let value: String
    let label: String
    var tone: Color? = nil
    var note: String? = nil
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(value).font(BigNumber.font(40)).modifier(BigNumberInk(tone: tone))
                .lineLimit(1).minimumScaleFactor(0.6)
            Text(label).font(.system(size: 11, weight: .semibold)).tracking(0.5).foregroundStyle(.secondary)
            // As many lines as it takes: a tile is narrow with the details column open, and a cut note loses its figure or
            // its last part.
            if let note { Text(note).font(.system(size: 11)).foregroundStyle(Color.faint).fixedSize(horizontal: false, vertical: true) }
        }
        .padding(.horizontal, 18).padding(.vertical, 14)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .glassCard()
    }
}

/// A status dot that glows when something is happening.
struct GlowDot: View {
    let color: Color
    let filled: Bool
    let size: CGFloat
    var body: some View {
        Circle().fill(filled ? color : .clear)
            .overlay(Circle().stroke(color, lineWidth: filled ? 0 : 1.3))
            .frame(width: size, height: size)
            .shadow(color: filled ? color.opacity(0.85) : .clear, radius: 3)
    }
}
