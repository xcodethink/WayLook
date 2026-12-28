import Foundation
import Observation

// The board in the nine languages of its website.
//
// Chinese is the source. A sentence's Chinese, with each interpolation written as %@ (whatever its type, so the key
// can be read off the source and never depends on a value), is its key in the word list
// Resources/Localizable.xcstrings; the other eight are translations, which may reorder the slots with %1$@, %2$@.
// In Chinese nothing is looked up: L() puts the pieces back together exactly as Swift's own interpolation did, so the
// Chinese pages cannot drift. In another language, a sentence it has no translation for shows in English, and one with
// no English either in Chinese, never blank.
//
// Instructions (what the board sends to an AI) exist in Chinese and English only: on Chinese pages they are Chinese,
// on every other page English. Their words go through LA(), and what an instruction is built from is built again in
// that language (Lang.writingInstructions), so no piece of the page's language ends up inside one. The exception is
// what the user typed, such as the words of an acceptance or the reason for reopening an item: it goes in as written.
//
// The word list is compiled into BoardApp_BoardApp.bundle. build-app.sh puts it in the app's
// Contents/Resources (the only place where the app's signature stays valid); a bare binary finds it next
// to itself in .build. Bundle.module is not used: when the bundle is missing it stops the program.

@Observable final class Lang {
    /// The stored value is the raw value: "system", "zh" for Simplified Chinese, and each other language's code.
    enum Choice: String, CaseIterable, Identifiable {
        case system, zh, zhHant = "zh-Hant", en, ja, ko, es, fr, hi, ar
        var id: String { rawValue }
        /// The language by its own name, the same on every page.
        var name: String {
            switch self {
            case .system: return ""
            case .zh: return "简体中文"           // not UI text: a language is called by its own name
            case .zhHant: return "繁體中文"       // not UI text: a language is called by its own name
            case .en: return "English"
            case .ja: return "日本語"             // not UI text: a language is called by its own name
            case .ko: return "한국어"
            case .es: return "Español"
            case .fr: return "Français"
            case .hi: return "हिन्दी"
            case .ar: return "العربية"
            }
        }
    }

    /// The languages someone has read against the Chinese, each with the day of the word list they read. A language that
    /// is not here is a machine translation nobody has checked. Settings › Language says which, next to each one.
    static let reviewed: [String: String] = [:]
    static let shared = Lang()
    nonisolated static let key = "ui.language"
    /// Posted when the pages' language has changed (not merely the choice: 「Use system setting」 on a Chinese Mac is still Chinese).
    /// The model then puts together again what it wrote in the old language (AppModel.relocalize).
    nonisolated static let changed = Notification.Name("board.language.changed")

    var choice: Choice {
        didSet {
            save()
            if Self.code(oldValue) != code { NotificationCenter.default.post(name: Self.changed, object: nil) }
        }
    }
    private func save() {
        UserDefaults.standard.set(choice.rawValue, forKey: Self.key)
        // The few words macOS draws itself (the app menu, the sidebar button) follow the app's language list,
        // which is read when the app opens.
        if choice == .system { UserDefaults.standard.removeObject(forKey: "AppleLanguages") }
        else { UserDefaults.standard.set([choice == .zh ? "zh-Hans" : choice.rawValue], forKey: "AppleLanguages") }
    }

    private init() {
        choice = Choice(rawValue: UserDefaults.standard.string(forKey: Self.key) ?? "") ?? .system
    }

    /// What the words are written in now: "zh", "zh-Hant", "en", "ja", "ko", "es", "fr", "hi" or "ar". The page's
    /// language, except while an instruction is being written (`writingInstructions`).
    var code: String { Self.writing ?? Self.code(choice) }
    static func code(_ c: Choice) -> String {
        switch c {
        case .system: return systemCode()
        default: return c.rawValue
        }
    }
    var isChinese: Bool { code == "zh" }
    var isEnglish: Bool { code == "en" }
    /// Arabic: the pages run from right to left.
    var isRightToLeft: Bool { code == "ar" }
    /// What dates, times and numbers on the pages are written in. Chinese pages use the Mac's own; the others the
    /// customs of their language whatever the Mac is set to (Arabic with Western digits, as the website writes them).
    var locale: Locale { Self.locale(code) }
    static func locale(_ code: String) -> Locale {
        switch code {
        case "zh": return .autoupdatingCurrent
        case "zh-Hant": return Locale(identifier: "zh_Hant_TW")
        case "ja": return Locale(identifier: "ja_JP")
        case "ko": return Locale(identifier: "ko_KR")
        case "es": return Locale(identifier: "es_ES")
        case "fr": return Locale(identifier: "fr_FR")
        case "hi": return Locale(identifier: "hi_IN")
        case "ar": return Locale(identifier: "ar-u-nu-latn")
        default: return Locale(identifier: "en_US")
        }
    }

    /// Following the Mac: Chinese of any kind reads the Chinese pages; any other language reads the English ones.
    /// The other seven are chosen in Settings.
    static func systemCode() -> String {
        Locale.preferredLanguages.first.map { $0.lowercased().hasPrefix("zh") } == true ? "zh" : "en"
    }

    /// The language instructions are written in: Chinese on Chinese pages, English on every other.
    var instructionCode: String { code == "zh" ? "zh" : "en" }
    /// Set only while `writingInstructions` runs, and only for the thread running it.
    @TaskLocal static var writing: String?
    /// Runs `make` with every word in the language instructions are written in.
    func writingInstructions<T>(_ make: () throws -> T) rethrows -> T {
        try Self.$writing.withValue(instructionCode, operation: make)
    }
    /// Whether an instruction built on these pages has to be built once more for its text (`instruction` in SendSheet.swift).
    var instructionsDiffer: Bool { instructionCode != code }
}

/// A sentence as written in the code: its key for the word list, and what was put into each slot.
struct Words: ExpressibleByStringInterpolation {
    var key: String
    var pieces: [String]           // the literal text between the slots, as written (pieces.count == args.count + 1)
    var args: [String]             // each slot as Swift's own interpolation writes it

    init(stringLiteral s: String) { key = Words.escape(s); pieces = [s]; args = [] }

    struct StringInterpolation: StringInterpolationProtocol {
        var key = "", pieces = [""], args: [String] = []
        init(literalCapacity: Int, interpolationCount: Int) {}
        mutating func appendLiteral(_ s: String) { key += Words.escape(s); pieces[pieces.count - 1] += s }
        mutating func appendInterpolation<T>(_ v: T) {
            var s = ""; Swift.print(v, terminator: "", to: &s)          // what "\(v)" writes, for any type
            key += "%@"; args.append(s); pieces.append("")
        }
    }
    init(stringInterpolation i: StringInterpolation) { key = i.key; pieces = i.pieces; args = i.args }

    static func escape(_ s: String) -> String { s.replacingOccurrences(of: "%", with: "%%") }

    /// Exactly what Swift's own interpolation gives: the Chinese.
    var chinese: String {
        var out = pieces[0]
        for (k, a) in args.enumerated() { out += a; out += pieces[k + 1] }
        return out
    }
}

enum WordList {
    static let bundle: Bundle? = {
        let name = "BoardApp_BoardApp.bundle"
        let places = [Bundle.main.resourceURL, Bundle.main.bundleURL, Bundle.main.executableURL?.deletingLastPathComponent()]
        for base in places.compactMap({ $0 }) {
            if let b = Bundle(url: base.appendingPathComponent(name)) { return b }
        }
        return nil
    }()
    /// Each translation's table, by language code (the word list's folders: en.lproj, zh-Hant.lproj, …). Read once.
    static let tables: [String: Bundle] = {
        var out: [String: Bundle] = [:]
        for c in Lang.Choice.allCases where c != .system && c != .zh {
            if let p = bundle?.path(forResource: c.rawValue, ofType: "lproj"), let b = Bundle(path: p) { out[c.rawValue] = b }
        }
        return out
    }()
    private static let none = "\u{1}missing\u{1}"

    /// A key in one language, or nil when the word list has none in it.
    static func text(_ key: String, in code: String) -> String? {
        guard let b = tables[code] else { return nil }
        let s = b.localizedString(forKey: key, value: none, table: nil)
        return s == none ? nil : s
    }
    static func english(_ key: String) -> String? { text(key, in: "en") }

    /// What a page in `code` shows for a key: its own translation, else the English, else nil (the Chinese).
    static func shown(_ key: String, in code: String) -> String? {
        guard code != "zh" else { return nil }
        return text(key, in: code) ?? (code == "en" ? nil : english(key))
    }
}

/// The words for the page in the language chosen now. Reading it inside a view's body follows the choice.
func L(_ w: Words) -> String {
    guard let format = WordList.shown(w.key, in: Lang.shared.code) else { return w.chinese }
    if w.args.isEmpty { return format.replacingOccurrences(of: "%%", with: "%") }
    return filled(format, w.args)
}

/// `format` with its %@ slots filled. From right to left, what goes into a slot (a path, a number, a name in Latin
/// letters) keeps its own direction and does not carry the punctuation around it along (first-strong isolate … pop
/// directional isolate). No locale is passed: the values are text already, and given one, Foundation puts isolates
/// around every value as soon as one of them is right-to-left, so an English instruction quoting Arabic would carry them.
func filled(_ format: String, _ args: [String]) -> String {
    let args = Lang.shared.isRightToLeft ? args.map { "\u{2068}" + $0 + "\u{2069}" } : args
    return String(format: format, arguments: args.map { $0 as NSString })
}

/// The words of an instruction to an AI: in the language instructions are written in (Lang.instructionCode), Chinese
/// or English, whatever the page. The word list needs only their English.
func LA(_ w: Words) -> String { Lang.shared.writingInstructions { L(w) } }

/// Words in the page's language that end up in a file (the user's own words, written into a plan as they read them):
/// as L() gives them, without the direction isolates it puts around the values on right-to-left pages, which only
/// help drawing.
func LW(_ w: Words) -> String {
    String(String.UnicodeScalarView(L(w).unicodeScalars.filter { !(0x2066...0x2069).contains($0.value) }))
}

/// A count as the pages write it: with the separators of the page's language (1,621; 1 621); in Chinese exactly
/// what "\(n)" gives. Only for counts a person reads; a line number or a port inside a file reference stays as it is.
func num(_ n: Int) -> String { Lang.shared.isChinese ? "\(n)" : n.formatted(.number.locale(Lang.shared.locale)) }

/// A day as the pages write it outside Chinese: 「Mar 5」 in English, each translation its own way (「5 mars」 in
/// French); nil in Chinese, where each caller keeps its own figures.
func englishDay(_ d: Date) -> String? { Lang.shared.isChinese ? nil : d.formatted(.dateTime.month(.abbreviated).day().locale(Lang.shared.locale)) }
