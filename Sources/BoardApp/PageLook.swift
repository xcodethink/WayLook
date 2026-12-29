import SwiftUI
import AppKit

// MARK: - Light, layers and thin bars
//
// One light along the top edge of a page, big thin numbers, and thin bars that glow in their own colour. Long sentences
// stay out of the way: a line shows its numbers and at most one short phrase, and the rest is in a card that shows when
// the pointer rests on it (the same panel as the glossary words, Explain.swift).
//
// Nothing here animates and nothing here reads the clock: each piece is drawn again only when its numbers change.

/// One line of the quota panel: whose quota, how much is used, one short phrase, and the sentences for the hover card.
struct QuotaLine: Equatable {
    /// The letter in the badge.
    let mark: String
    /// The account's colour (sRGB hex).
    let tint: UInt32
    let title: String
    let value: String
    /// Under the bar: when the window resets. Nothing when there is no share to show.
    let short: String?
    /// 0–100; nil when there is no share to draw (reset, or not read).
    let used: Double?
    /// The share itself, not the rounded one shown, has reached 100 %: the bar turns red and glows. The pace line calls
    /// the same share used up.
    let full: Bool
    /// The hover card: what the line leaves out (where the numbers came from, when, the pace, what to do).
    let notes: [String]
}

/// The words and numbers of each quota line, built from ClaudeQuotaText, CodexQuotaText and GrokQuotaText.
enum QuotaLook {
    static let red: UInt32 = 0xff5d5d
    static let codexTint: UInt32 = 0x3fd0c0
    static let grokTint: UInt32 = 0x9b8cff
    private static let more: [UInt32] = [0xe2709f, 0x8a93a3, 0x7fb7ff, 0xd9a0ff, 0xc4d36a, 0x6fd39a, 0xf3b35c]

    /// Each Claude account keeps its colour wherever it is drawn: the default one its own, every other one a colour
    /// picked by its folder name.
    static func tint(claude account: String) -> UInt32 {
        account == "default" ? 0xee8a62 : more[account.unicodeScalars.reduce(0) { $0 + Int($1.value) } % more.count]
    }

    /// Whose a line is: the product's name in front, then the account or the window length.
    private static func named(_ product: String, _ title: String) -> String { title == product ? product : product + " · " + title }

    static func claude(_ q: ClaudeQuota, resets: ClaudeQuota.Resets, pace: String?) -> QuotaLine {
        let r = ClaudeQuotaText.row(q, resets: resets)
        let w = r.dim ? nil : q.week
        let reset = w.map { L("\(CodexQuotaText.when($0.resetsAt)) 重置") }
        // Numbers more than an hour old say when they were fetched, as the menu bar does.
        let short = reset.map { s in resets.old ? q.at.map { L("\(CodexQuotaText.when($0)) 的数 · \(s)") } ?? s : s }
        // The hover card's first line starts with what the line shows, then adds what the line leaves out.
        let first = r.note == reset ? nil
            : reset.flatMap { s in r.note.hasPrefix(s) ? (short ?? s) + String(r.note.dropFirst(s.count)) : nil } ?? r.note
        let notes = [first, pace, ClaudeQuotaText.source(q)].compactMap { $0 }
        return QuotaLine(mark: q.account == "default" ? "C" : String(q.account.prefix(1)), tint: tint(claude: q.account),
                         title: named("Claude", r.title), value: r.value, short: short, used: w?.used, full: (w?.used ?? 0) >= 100, notes: notes)
    }

    static func codex(_ q: CodexQuota, reset: [Bool], name: String?) -> [QuotaLine] {
        let source = CodexQuotaText.source(q, name: name)
        return CodexQuotaText.rows(q, reset: reset).enumerated().map { i, r in
            let w = q.kind == .found && !r.dim && i < q.windows.count ? q.windows[i] : nil
            return QuotaLine(mark: "X", tint: codexTint, title: named("Codex", r.title), value: r.value, short: w == nil ? nil : r.note,
                             used: w?.used, full: w.map { $0.used >= 100 } ?? false,
                             notes: [r.dim ? r.note : nil, source].compactMap { $0 })
        }
    }

    static func grok(_ q: GrokQuota, reset: Bool, stale: Bool) -> QuotaLine {
        let r = GrokQuotaText.row(q, reset: reset)
        let found = q.kind == .found && !r.dim
        return QuotaLine(mark: "G", tint: grokTint, title: named("Grok", r.title), value: r.value, short: found && !r.note.isEmpty ? r.note : nil,
                         used: found ? q.used : nil, full: found && q.used >= 100,
                         notes: [r.dim ? r.note : nil, GrokQuotaText.source(q, stale: stale)].compactMap { $0 })
    }
}

/// The thin bar under a quota line: the used share in the account's colour, glowing softly, with a bright tip; red and
/// glowing harder when used up; a dashed line when there is no share to show.
struct QuotaBar: View {
    let used: Double?
    let tint: Color
    var full = false
    var body: some View {
        GeometryReader { g in
            if let used {
                let x = max(4, g.size.width * min(1, max(0, used / 100)))
                let c = full ? Color(nsColor: NSColor(hex: QuotaLook.red)) : tint
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.primary.opacity(0.09))
                    Capsule().fill(LinearGradient(colors: [c.opacity(0.5), c], startPoint: .leading, endPoint: .trailing))
                        .frame(width: x)
                        .shadow(color: c.opacity(full ? 0.95 : 0.6), radius: full ? 6 : 3.5)
                    Circle().fill(Color.white.opacity(0.92)).frame(width: 5, height: 5)
                        .shadow(color: c, radius: 4)
                        .offset(x: x - 4.5)
                }
            } else {
                Path { p in p.move(to: CGPoint(x: 1, y: 2)); p.addLine(to: CGPoint(x: g.size.width - 1, y: 2)) }
                    .stroke(Color.primary.opacity(0.24), style: StrokeStyle(lineWidth: 1.5, lineCap: .round, dash: [2, 4]))
            }
        }
        .frame(height: 4)
        .accessibilityHidden(true)
    }
}

/// One coloured part of a whole.
struct SplitPart: Identifiable {
    let id: Int
    let value: Double
    let tint: UInt32
}

/// A bar split into coloured parts by size, each part its own capsule with a soft glow. A part too small to see keeps a
/// short stub, so every part that is there can be found.
struct SplitBar: View {
    let parts: [SplitPart]
    static let gap: CGFloat = 4, stub: CGFloat = 10

    /// The width of each part, given the bar's width.
    static func widths(_ parts: [SplitPart], in w: CGFloat) -> [CGFloat] {
        let shown = parts.filter { $0.value > 0 }
        guard !shown.isEmpty else { return parts.map { _ in 0 } }
        let free = max(0, w - gap * CGFloat(shown.count - 1))
        let total = shown.reduce(0) { $0 + $1.value }
        let raw = parts.map { $0.value > 0 ? free * CGFloat($0.value / total) : 0 }
        let small = zip(parts, raw).filter { $0.0.value > 0 && $0.1 < stub }
        guard !small.isEmpty, small.count < shown.count else { return raw }
        let bigTotal = zip(parts, raw).filter { $0.0.value > 0 && $0.1 >= stub }.reduce(0) { $0 + $1.0.value }
        let rest = max(0, free - stub * CGFloat(small.count))
        return zip(parts, raw).map { p, r in p.value <= 0 ? 0 : r < stub ? stub : rest * CGFloat(p.value / bigTotal) }
    }

    var body: some View {
        GeometryReader { g in
            let ws = Self.widths(parts, in: g.size.width)
            HStack(spacing: Self.gap) {
                ForEach(parts) { p in
                    if p.value > 0 {
                        let c = Color(nsColor: NSColor(hex: p.tint))
                        Capsule().fill(c).frame(width: ws[p.id])
                            .shadow(color: c.opacity(0.55), radius: 4)
                    }
                }
            }
        }
        .frame(height: 6)
        .accessibilityHidden(true)
    }
}

/// A headline number: big and thin, with digits of one width so it does not jitter as it changes; lit from above.
struct BigNumber: View {
    let text: String
    var size: CGFloat = 56
    var body: some View {
        Text(text).font(Self.font(size)).modifier(BigNumberInk()).lineLimit(1).fixedSize()
    }
    /// The face of every headline number on every page.
    static func font(_ size: CGFloat) -> Font { .system(size: size, weight: .thin).monospacedDigit() }
}

/// The ink of a headline number, lit from above: white fading to a pale blue-grey, or its own colour fading a little
/// when it has one (a number that warns).
struct BigNumberInk: ViewModifier {
    var tone: Color? = nil
    func body(content: Content) -> some View {
        let colors = tone.map { [$0, $0.opacity(0.78)] } ?? [.white, Color(nsColor: NSColor(hex: 0xb3c0d6))]
        content.foregroundStyle(LinearGradient(colors: colors, startPoint: .top, endPoint: .bottom))
    }
}

/// The light along the top edge of a page: a hairline brightest a little right of the middle, and a soft
/// glow falling from it. It sits behind the page and does not scroll; it neither moves nor takes clicks.
struct EdgeLight: View {
    static let blue: UInt32 = 0x4f91ff
    var body: some View {
        let blue = Color(nsColor: NSColor(hex: Self.blue))
        let rim = Color(nsColor: NSColor(hex: 0xcfe0ff))
        ZStack(alignment: .top) {
            EllipticalGradient(stops: [.init(color: blue.opacity(0.42), location: 0), .init(color: blue.opacity(0.15), location: 0.45),
                                       .init(color: .clear, location: 1)],
                               center: UnitPoint(x: 0.62, y: 0), startRadiusFraction: 0, endRadiusFraction: 0.6)
                .frame(height: 180)
            LinearGradient(stops: [.init(color: .clear, location: 0.04), .init(color: blue.opacity(0.7), location: 0.35),
                                   .init(color: rim, location: 0.62), .init(color: blue.opacity(0.6), location: 0.85),
                                   .init(color: .clear, location: 0.99)], startPoint: .leading, endPoint: .trailing)
                .frame(height: 1)
                .shadow(color: blue, radius: 3)
        }
        .frame(maxWidth: .infinity, alignment: .top)
        .drawingGroup()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// The card that shows when the pointer rests on a line: its name, then the sentences the line leaves out.
/// An opaque dark card (no blur behind it), with a hairline and a lit top edge.
struct FloatNote: View {
    let title: String
    let lines: [String]
    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.system(size: 13, weight: .semibold))
            ForEach(Array(lines.enumerated()), id: \.offset) { _, s in
                Text(s).font(T.small).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(14).frame(width: 290, alignment: .leading)
        .background {
            shape.fill(Color(nsColor: NSColor(hex: 0x10141b)))
            shape.fill(LinearGradient(colors: [Color.white.opacity(0.06), .clear], startPoint: .top, endPoint: .center))
        }
        .overlay(shape.strokeBorder(Color.primary.opacity(0.14)))
        .overlay(alignment: .top) {
            LinearGradient(colors: [.clear, Color(nsColor: NSColor(hex: 0xcfe0ff)).opacity(0.75), .clear], startPoint: .leading, endPoint: .trailing)
                .frame(height: 1).padding(.horizontal, 14)
        }
    }
}

extension View {
    /// The sentences behind a short line: in a card 0.35 s after the pointer rests on it, as a glossary bubble does
    /// (one at a time, it takes no clicks), and read out by VoiceOver as the line's hint.
    @ViewBuilder func floatNote(_ title: String, _ lines: [String]) -> some View {
        if lines.isEmpty { self } else {
            background(NoteAnchor(title: title, lines: lines)).accessibilityHint(lines.joined(separator: "\n"))
        }
    }
}

private struct NoteAnchor: NSViewRepresentable {
    let title: String
    let lines: [String]
    func makeNSView(context: Context) -> ExplainAnchorView { ExplainAnchorView() }
    func updateNSView(_ v: ExplainAnchorView, context: Context) { v.note = AnyView(FloatNote(title: title, lines: lines)) }
    static func dismantleNSView(_ v: ExplainAnchorView, coordinator: ()) { v.leave() }
}
