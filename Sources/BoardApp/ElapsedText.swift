import SwiftUI

/// Running "how long" labels ("4:07", "1:02:33"), all driven by one clock.
///
/// Not `Text(date, style: .timer)`: each of those ticks on its own fractional second and every tick re-lays out the
/// whole window, once per session on screen. One shared clock moves once a second, so all labels change in the same
/// pass. Same text, font and colour as `.timer`: callers keep their `.font` / `.foregroundStyle`.
///
/// A text that changes is measured again together with everything around it, so even one pass a second is costly
/// with the window open and idle. The layout only sees a hidden text of zeros as wide as the time, which changes when
/// the time grows a digit; the running text is drawn on top of it and measured alone.
struct ElapsedText: View {
    let since: Date
    @State private var slot: String?

    var body: some View {
        Text(slot ?? Self.zeros(Self.format(Date().timeIntervalSince(since)))).lineLimit(1).hidden()
            .overlay(alignment: .trailing) { Running(since: since, slot: $slot) }
    }

    private struct Running: View {
        let since: Date
        @Binding var slot: String?
        var body: some View {
            let text = ElapsedText.format(SecondClock.shared.now.timeIntervalSince(since))
            Text(text).lineLimit(1).fixedSize().onChange(of: ElapsedText.zeros(text), initial: true) { slot = $1 }
        }
    }

    /// "4:07" → "0:00". All callers use digits of one width, so this is exactly as wide.
    static func zeros(_ s: String) -> String { String(s.map { $0 == ":" ? ":" : "0" }) }

    /// The same shape `.timer` shows: m:ss under an hour, h:mm:ss after.
    static func format(_ t: TimeInterval) -> String {
        let s = max(0, Int(t)), h = s / 3600, m = s % 3600 / 60, sec = s % 60
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, sec) : String(format: "%d:%02d", m, sec)
    }
}

/// Moves on each whole second. Only `ElapsedText` reads it, so a tick redraws those labels and nothing else;
/// while no window can be seen it stands still, so nothing is laid out that nobody reads; it is right again within a
/// second of coming back into view.
@MainActor @Observable final class SecondClock {
    static let shared = SecondClock()
    private(set) var now = Date()
    @ObservationIgnored private var timer: Timer?

    private init() {
        let t = Timer(fire: Date(timeIntervalSince1970: (Date().timeIntervalSince1970).rounded(.up)), interval: 1, repeats: true) { _ in
            MainActor.assumeIsolated { if AppModel.shared.gate.seen { SecondClock.shared.now = Date() } }
        }
        t.tolerance = 0.05
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }
}
