import SwiftUI

/// Now's session cards. Three to a row, filling it and growing and shrinking with the window; two when a card would get narrower than 260 pt,
/// one below that. A row that is not full (the last one, or a group with fewer cards) shares the whole row among the
/// cards it has, so the right side is never left empty. The project page keeps its own grid (SessionCollection).
struct NowCollection: View {
    let sessions: [LiveSession]
    let width: CGFloat           // from the page's scroll view (NowView), not measured in here
    @AppStorage(SessionLayout.key) private var layout = SessionLayout.cards.rawValue

    static let minCard: CGFloat = 260
    static let gap: CGFloat = 16
    static func columns(for w: CGFloat) -> Int {
        w >= 3 * minCard + 2 * gap ? 3 : (w >= 2 * minCard + gap ? 2 : 1)
    }

    /// Cards in reading order, n to a row; the last row holds what is left.
    static func rows(_ ss: [LiveSession], _ n: Int) -> [[LiveSession]] {
        stride(from: 0, to: ss.count, by: max(n, 1)).map { Array(ss[$0..<min($0 + max(n, 1), ss.count)]) }
    }

    var body: some View {
        Group {
            if layout == SessionLayout.list.rawValue {
                SessionList(sessions: sessions)
            } else {
                let n = Self.columns(for: width)
                VStack(alignment: .leading, spacing: Self.gap) {
                    // A row is its place, not its first card: keyed by the card, a first card leaving for the other group
                    // would make every row after it new, rebuilt, and the keyboard's place in it lost.
                    ForEach(Array(Self.rows(sessions, n).enumerated()), id: \.offset) { _, row in
                        let w = ((width - Self.gap * CGFloat(row.count - 1)) / CGFloat(row.count)).rounded(.down)
                        HStack(alignment: .top, spacing: Self.gap) {
                            ForEach(row) { s in
                                WorkCard(s: s).frame(width: max(w, 0), alignment: .top)
                                    .transition(.opacity.combined(with: .scale(scale: 0.98)))
                            }
                        }
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .animation(Motion.move, value: sessions.map(\.id))
    }
}
