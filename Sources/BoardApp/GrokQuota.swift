import Foundation

// MARK: - How much of this week's Grok quota is used, and when it resets (the Grok card on the Allowance page)
//
// Read-only. The Grok app keeps the weekly usage it last read in a small cache file of its own, in
// ~/Library/Application Support/Grok Bot/sand-client-persistence. Every file there is named by the base32 of its key
// plus 「.blob」; the one read here is the key ending in 「.weekly-usage.cache」 (one per account the app kept it for). Only the
// folder's names are listed: no other file in it is opened (the others hold the app's conversations and sign-in
// state). The key also carries the account's id; it is used only to pick the file and is not kept.
//
// From that file only schemaVersion, value.kind, value.expiresAtMs, value.reading.readAtMs and, inside
// value.reading.usage, percentUsed and nextResetMs are taken. The same object holds the balance and the plan's name
// as well; nothing here takes them, so they cannot reach the page.
//
// The numbers are only as new as the last time the Grok app read them. The app marks them out of date a day after it
// read them (expiresAtMs); from then on the card says these are the numbers from when the app was last open.

struct GrokQuota: Equatable {
    enum Kind: Equatable {
        /// The numbers were read.
        case found
        /// No folder of the Grok app on this Mac: not installed, or installed and never opened.
        case noApp
        /// The app's folder is there but it has kept no weekly usage.
        case noCache
        /// A weekly usage file is there but not in a shape this code knows.
        case unrecognized
    }
    var kind: Kind
    /// 0–100, as the app wrote it.
    var used = 0.0
    var resetsAt: Date?
    /// When the app read these numbers, and when it counts them as out of date.
    var readAt: Date?
    var expiresAt: Date?

    /// Whether the week has reset: then the used share no longer holds until the app reads again.
    var reset: Bool {
        kind == .found && resetsAt.map { $0 <= Date() } ?? false
    }

    /// Whether the app counts these numbers as out of date (a day after it read them when it gave no time).
    var stale: Bool {
        guard kind == .found, let r = readAt else { return false }
        return Date() >= (expiresAt ?? r.addingTimeInterval(86400))
    }
}

enum GrokQuotaReader {
    static let root = Paths.home + "/Library/Application Support/Grok Bot/sand-client-persistence"
    static let key = ".weekly-usage.cache"
    static let schema = 3
    /// The file holds a few numbers; anything bigger than this is not the file this code knows.
    static let maxSize = 64 << 10

    static func read() -> GrokQuota {
        let fm = FileManager.default
        var dir: ObjCBool = false
        guard fm.fileExists(atPath: root, isDirectory: &dir), dir.boolValue,
              let names = try? fm.contentsOfDirectory(atPath: root) else { return GrokQuota(kind: .noApp) }
        var best: GrokQuota?, seen = false
        for n in names where isWeekly(n) {
            seen = true
            guard let q = autoreleasepool(invoking: { one(root + "/" + n) }) else { continue }
            if best == nil || (q.readAt ?? .distantPast) > (best?.readAt ?? .distantPast) { best = q }
        }
        if let b = best { return b }
        return GrokQuota(kind: seen ? .unrecognized : .noCache)
    }

    /// 「<base32 of the key>.blob」 whose key ends in 「.weekly-usage.cache」.
    static func isWeekly(_ name: String) -> Bool {
        guard name.hasSuffix(".blob"), let k = base32(String(name.dropLast(5))) else { return false }
        return String(decoding: k, as: UTF8.self).hasSuffix(key)
    }

    /// The numbers in one weekly usage file, or nil when it is not in the shape this code knows.
    static func one(_ path: String) -> GrokQuota? {
        guard let size = (try? FileManager.default.attributesOfItem(atPath: path))?[.size] as? NSNumber,
              size.intValue <= maxSize,
              let data = FileManager.default.contents(atPath: path),
              let o = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              (o["schemaVersion"] as? NSNumber)?.intValue == schema,
              let v = o["value"] as? [String: Any], v["kind"] as? String == "present",
              let r = v["reading"] as? [String: Any], let read = ms(r["readAtMs"]),
              let u = r["usage"] as? [String: Any],
              let used = (u["percentUsed"] as? NSNumber)?.doubleValue, used >= 0, used.isFinite,
              let reset = ms(u["nextResetMs"]) else { return nil }
        return GrokQuota(kind: .found, used: used, resetsAt: reset, readAt: read, expiresAt: ms(v["expiresAtMs"]))
    }

    private static func ms(_ x: Any?) -> Date? {
        guard let n = (x as? NSNumber)?.doubleValue, n > 0 else { return nil }
        return Date(timeIntervalSince1970: n / 1000)
    }

    /// RFC 4648 base32, either case, no padding. Nil when a character is not in the alphabet.
    static func base32(_ s: String) -> [UInt8]? {
        var out: [UInt8] = [], buf = 0, bits = 0
        for c in s.uppercased().utf8 {
            let v: Int
            switch c {
            case 65...90: v = Int(c) - 65       // A–Z
            case 50...55: v = Int(c) - 50 + 26  // 2–7
            case 61: continue                   // =
            default: return nil
            }
            buf = (buf << 5) | v
            bits += 5
            if bits >= 8 {
                bits -= 8
                out.append(UInt8((buf >> bits) & 0xFF))
                buf &= (1 << bits) - 1
            }
        }
        return out
    }
}

/// The words of the Grok card. Worked out from what the last look found (whether the week had reset and whether the
/// numbers were out of date by then included), so the page never reads the clock for them.
enum GrokQuotaText {
    static func row(_ q: GrokQuota, reset: Bool) -> CodexQuotaText.Row {
        switch q.kind {
        case .noApp:
            return .init(title: L("本周"), value: L("没读到"), note: L("没找到 Grok 应用的数据：没装，或者装了还没打开过"), dim: true)
        case .noCache:
            return .init(title: L("本周"), value: L("没读到"), note: L("没找到 Grok 应用存这周用量的文件"), dim: true)
        case .unrecognized:
            return .init(title: L("本周"), value: L("没读到"), note: L("Grok 应用存的用量认不出来，可能是应用升级改了格式"), dim: true)
        case .found:
            return .init(title: L("本周"),
                         value: reset ? L("已重置") : L("已用 \("\(Int(q.used.rounded()))")%"),
                         note: reset ? L("新数字要等 Grok 应用下次打开") : q.resetsAt.map { L("\(CodexQuotaText.when($0)) 重置") } ?? "",
                         dim: reset)
        }
    }

    /// When the app read the numbers, and whether they are the ones from when it was last open.
    static func source(_ q: GrokQuota, stale: Bool) -> String? {
        guard q.kind == .found, let at = q.readAt else { return nil }
        let w = CodexQuotaText.when(at)
        return stale ? L("这是 Grok 应用上次打开时的数，\(w) 读的") : L("Grok 应用 \(w) 读的数")
    }
}
