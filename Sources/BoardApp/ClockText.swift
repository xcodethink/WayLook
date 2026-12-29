import SwiftUI

/// Words that change with the clock (how long ago something happened).
///
/// A page body that reads `AppModel.tick` is worked out again at every clock move, and the page is then drawn again
/// whole, which on the usage, plan and structure pages costs a burst of memory each time. Only this small view reads
/// the clock, so a move works out these words again and nothing around them.
struct ClockText: View {
    @Environment(AppModel.self) private var m
    private let make: (Date) -> String
    init(_ make: @escaping (Date) -> String) { self.make = make }
    var body: some View { Text(make(m.tick)) }
}
