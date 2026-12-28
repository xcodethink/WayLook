import SwiftUI

/// Hands the page language to SwiftUI: right to left for Arabic, and the locale that SwiftUI's own dates, numbers and
/// lists format with. Every window root applies it once; sheets and popovers inherit it from the view that opens them.
/// Text of several lines that is Chinese or English whatever the page (an instruction, the lines added to a file) sets
/// `.leftToRight` on itself, so it starts at the left. A one-line path or name takes its direction from its own letters.
struct PageLanguage: ViewModifier {
    @State private var lang = Lang.shared
    func body(content: Content) -> some View {
        content
            .environment(\.layoutDirection, lang.isRightToLeft ? .rightToLeft : .leftToRight)
            .environment(\.locale, lang.locale)
    }
}

extension View {
    func pageLanguage() -> some View { modifier(PageLanguage()) }
}
