import Foundation
import SwiftUI
import Translation

/// Commit titles in Chinese.
///
/// Uses macOS's own translation with the languages already installed on this Mac, so the titles never
/// leave the machine. Each title is translated once and kept in cache/translate/zh-Hans.json in the board's data folder.
/// Until a translation arrives, or on a Mac without the language pack, the original is shown.
/// The original is always one hover away, and turning off the View menu item that translates English commit messages
/// turns translation off.
@MainActor @Observable
final class CommitZh {
    static let shared = CommitZh()
    nonisolated static let key = "commitTitlesInChinese"

    /// Original → Chinese. Read by views, so a new translation redraws the line that shows it.
    private(set) var zh: [String: String] = [:]
    @ObservationIgnored private var pending: [String] = []
    @ObservationIgnored private var queued = Set<String>()
    @ObservationIgnored private var running = false
    @ObservationIgnored private var unavailable = false
    @ObservationIgnored private var saveTask: Task<Void, Never>?

    nonisolated static let cacheFile = Paths.data + "/cache/translate/zh-Hans.json"

    private init() {
        if let d = FileManager.default.contents(atPath: Self.cacheFile),
           let j = try? JSONSerialization.jsonObject(with: d) as? [String: String] { zh = j }
    }

    /// Mostly English, long enough to be a sentence. Titles already in Chinese, or that are just a code, stay as they are.
    nonisolated static func wants(_ s: String) -> Bool {
        var cjk = 0, latin = 0
        for u in s.unicodeScalars {
            switch u.value {
            case 0x3400...0x4DBF, 0x4E00...0x9FFF: cjk += 1
            case 0x41...0x5A, 0x61...0x7A: latin += 1
            default: break
            }
        }
        return latin >= 8 && cjk * 4 < latin
    }

    /// What to show for `s`: its Chinese if there is one, otherwise `s` (and ask for a translation). Only Chinese pages
    /// translate; in the other languages the user reads the commit titles as written.
    func text(_ s: String) -> String {
        guard Lang.shared.isChinese, UserDefaults.standard.object(forKey: Self.key) as? Bool ?? true, Self.wants(s) else { return s }
        if let t = zh[s] { return t }
        ask(s)
        return s
    }

    private func ask(_ s: String) {
        guard !unavailable, !queued.contains(s) else { return }
        queued.insert(s)
        pending.append(s)
        guard !running else { return }
        running = true
        // Not during the view update that asked: translate on the next turn of the main loop.
        Task { @MainActor in await self.pump() }
    }

    private func pump() async {
        defer { running = false }
        guard #available(macOS 26.0, *) else { unavailable = true; return }
        let en = Locale.Language(identifier: "en"), target = Locale.Language(identifier: "zh-Hans")
        guard await LanguageAvailability().status(from: en, to: target) == .installed else { unavailable = true; return }
        let session = TranslationSession(installedSource: en, target: target)
        while !pending.isEmpty {
            let batch = Array(pending.prefix(20))
            pending.removeFirst(batch.count)
            let reqs = batch.enumerated().map { TranslationSession.Request(sourceText: $0.element, clientIdentifier: String($0.offset)) }
            guard let out = try? await session.translations(from: reqs) else { continue }
            var got = zh
            for r in out {
                guard let i = r.clientIdentifier.flatMap(Int.init), i < batch.count else { continue }
                let t = r.targetText.trimmingCharacters(in: .whitespacesAndNewlines)
                if !t.isEmpty { got[batch[i]] = t }
            }
            zh = got
            scheduleSave()
        }
    }

    private func scheduleSave() {
        saveTask?.cancel()
        let snapshot = zh
        saveTask = Task.detached(priority: .utility) {
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            guard !Task.isCancelled, let d = try? JSONSerialization.data(withJSONObject: snapshot, options: [.sortedKeys]) else { return }
            let url = URL(fileURLWithPath: CommitZh.cacheFile)
            try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? d.write(to: url, options: .atomic)
        }
    }
}

/// A commit title, in Chinese when it is in English; the original on hover.
struct CommitTitle: View {
    let subject: String
    var font: Font = T.small
    var lines = 1
    var body: some View {
        let shown = CommitZh.shared.text(subject)
        Text(shown).font(font).lineLimit(lines)
            .help(shown == subject ? "" : L("原文：") + subject)
    }
}

/// The View menu item that translates English commit messages (disabled outside the Chinese interface).
struct TranslateCommands: Commands {
    @AppStorage(CommitZh.key) private var chinese = true
    var body: some Commands {
        CommandGroup(after: .toolbar) {
            Toggle(L("英文提交说明翻成中文"), isOn: $chinese)
                .disabled(!Lang.shared.isChinese)   // outside Chinese nothing is translated, so the switch would do nothing
        }
    }
}
