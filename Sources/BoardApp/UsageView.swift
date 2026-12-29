import SwiftUI
import Charts

// MARK: - Allowance page. Numbers come from UsageStore; see Usage.swift for how they are counted.

/// Axis ticks, with no trailing zeros. Chinese pages count in `万` (ten thousand) and `亿` (hundred million), the others in
/// K, M and B, so the steps differ.
func axisTok(_ n: Int) -> String {
    let d = Double(n)
    let trim = { (x: Double) in String(format: "%.2f", x).replacingOccurrences(of: #"\.?0+$"#, with: "", options: .regularExpression) }
    if !Lang.shared.isChinese {    // every translation writes K, M, B: a token count reads the same in all of them
        if n >= 1_000_000_000 { return trim(d / 1e9) + "B" }
        if n >= 1_000_000 { return trim(d / 1e6) + "M" }
        if n >= 1_000 { return trim(d / 1e3) + "K" }
        return "\(n)"
    }
    if n >= 100_000_000 { return trim(d / 1e8) + " 亿" }  // not UI text: number units for Chinese pages; other pages use the B, M, K above
    if n >= 10_000 { return trim(d / 1e4) + " 万" }  // not UI text: same as above
    return "\(n)"
}

func tokText(_ n: Int) -> String {
    let d = Double(n)
    if !Lang.shared.isChinese {    // as in axisTok
        if n >= 1_000_000_000 { return String(format: "%.2fB", d / 1e9) }
        if n >= 10_000_000 { return String(format: "%.0fM", d / 1e6) }
        if n >= 1_000_000 { return String(format: "%.1fM", d / 1e6) }
        if n >= 10_000 { return String(format: "%.0fK", d / 1e3) }
        return "\(n)"
    }
    if n >= 100_000_000 { return String(format: "%.2f 亿", d / 1e8) }  // not UI text: number units for Chinese pages; other pages use the B, M, K above
    if n >= 1_000_000 { return String(format: "%.0f 万", d / 1e4) }  // not UI text: same as above
    if n >= 10_000 { return String(format: "%.1f 万", d / 1e4) }  // not UI text: same as above
    return "\(n)"
}

private func pct(_ a: Int, _ b: Int) -> String { b > 0 ? shareText(Double(a) / Double(b)) : "—" }

/// A share as the Usage page writes it everywhere: a whole percent, and 「<1%」 for anything above nothing and under 1%.
func shareText(_ share: Double) -> String { share > 0 && share < 0.01 ? "<1%" : "\(Int((share * 100).rounded()))%" }

enum UsageRange: String, CaseIterable, Identifiable {
    case today = "今天", yesterday = "昨天", thisWeek = "本周", lastWeek = "上周", week = "近 7 天", month = "近 30 天", thisMonth = "本月", all = "全部"  // not UI text: used only as the id; shown through title
    var id: String { rawValue }
    var title: String {
        switch self {
        case .today: return L("今天")
        case .yesterday: return L("昨天")
        case .thisWeek: return L("本周")
        case .lastWeek: return L("上周")
        case .week: return L("近 7 天")
        case .month: return L("近 30 天")
        case .thisMonth: return L("本月")
        case .all: return L("全部")
        }
    }
    /// Ranges with many bars: one short date under each, and only some of them labelled.
    var many: Bool { [.month, .thisMonth, .all].contains(self) }

    static var cal: Calendar {
        var c = Calendar(identifier: .gregorian); c.firstWeekday = 2; c.timeZone = .current; return c
    }

    /// The calendar days of this range. `first`: the earliest day any record has, for `.all`.
    func days(_ now: Date, first: Date?) -> [Date] {
        let cal = Self.cal
        let today = cal.startOfDay(for: now)
        let weekStart = cal.dateInterval(of: .weekOfYear, for: now)?.start ?? today
        func back(_ n: Int) -> [Date] { (0..<n).reversed().compactMap { cal.date(byAdding: .day, value: -$0, to: today) } }
        switch self {
        case .today: return [today]
        case .yesterday: return cal.date(byAdding: .day, value: -1, to: today).map { [$0] } ?? []
        case .thisWeek: return (0..<7).compactMap { cal.date(byAdding: .day, value: $0, to: weekStart) }
        case .lastWeek: return (-7..<0).compactMap { cal.date(byAdding: .day, value: $0, to: weekStart) }
        case .week: return back(7)
        case .month: return back(30)
        case .thisMonth:
            let start = cal.dateInterval(of: .month, for: now)?.start ?? today
            let n = cal.range(of: .day, in: .month, for: now)?.count ?? 30
            return (0..<n).compactMap { cal.date(byAdding: .day, value: $0, to: start) }
        case .all:
            let start = min(cal.startOfDay(for: first ?? today), today)
            let n = cal.dateComponents([.day], from: start, to: today).day ?? 0
            return (0...max(0, n)).compactMap { cal.date(byAdding: .day, value: $0, to: start) }
        }
    }
}

/// The two ways to look at the Allowance page: the numbers of one range, or how use moves from day to day.
enum UsageLook: String, CaseIterable, Identifiable {
    case detail = "用量", trend = "趋势"  // not UI text: used only as the id; shown through title
    var id: String { rawValue }
    var title: String { self == .detail ? L("用量") : L("趋势") }
}

/// What each day's bar in the daily-use chart is split by: the kind of work, the account, or where each conversation was
/// opened (UsageSources.swift). Kept between launches.
enum DaySplit: String, CaseIterable, Identifiable {
    case kind, account, source
    var id: String { rawValue }
    var title: String {
        switch self {
        case .kind: return L("按类别")
        case .account: return L("按账号")
        case .source: return L("按来源")
        }
    }
    /// The name of the chart's series, for a screen reader.
    var series: String {
        switch self {
        case .kind: return L("类别")
        case .account: return L("账号")
        case .source: return L("来源")
        }
    }
    static let key = "usage.daySplit"
    static var saved: DaySplit { DaySplit(rawValue: UserDefaults.standard.string(forKey: key) ?? "") ?? .kind }
}

/// What the Allowance page shows for one range, worked out in one place, apart from the view. Claude's numbers and
/// Codex's are kept apart, as their counts are (Codex's records do not say what kind of files it changed); the page
/// shows them together.
struct UsageSlice {
    var days: [UsageDay] = []
    /// Claude's use in the range, and its conversations with what each used in it.
    var all = DayUse()
    var sessions: [(SessionUse, DayUse)] = []
    /// Codex's use in the range, and its sessions with what each used in it.
    var codexAll = CodexDay()
    var codex: [(CodexSessionUse, CodexDay)] = []
    /// Whether Codex's count was taken in at all (it may have no use in the range).
    var withCodex = false
    /// Every project with Claude's and Codex's use in it, biggest first; `n` counts both's conversations.
    var projects: [(name: String, use: DayUse, codex: Tok, n: Int)] = []
    /// Claude's models and Codex's, biggest first.
    var models: [(id: String, tok: Tok)] = []
    /// Minutes in the range in which some conversation was replying, Claude's or Codex's (see `UsageState.active`).
    var activeMinutes = 0
    /// Every place conversations were opened in with use in the range, in one fixed order (Claude's, then Codex's), with
    /// its use and its conversations.
    var sources: [(src: UsageSource, tok: Int, n: Int)] = []

    var tok: Tok { all.tok + codexAll.t }
    var total: Int { tok.total }
    /// Conversations that used any in the range, Claude's and Codex's.
    var count: Int { sessions.count + codex.count }

    /// Of what was read into conversations (new and from the cache), the part read from the cache; nil when nothing was read.
    var cacheShare: Double? {
        let t = tok
        let read = t.i + t.c + t.r
        return read > 0 ? Double(t.r) / Double(read) : nil
    }

    /// The total's card on hover: each source's use, share and conversations, then what is not counted at all.
    var sourceLines: [String] {
        guard !sources.isEmpty else { return [] }
        return sources.map { L("\($0.src.title)：\(tokText($0.tok)) · \(pct($0.tok, total)) · \(num($0.n)) 个会话") }
            + [L("没算进来的：Grok 应用只有本周额度，在额度卡里；Claude 桌面版的聊天和 Cowork 不在 Claude Code 的会话记录里。")]
    }

    /// Each day's use is also kept by whose a conversation is (SessionAccounts; unknown when the board never saw it open),
    /// and by where a Claude conversation was opened (nil when not known). `codex`: Codex's count, nil where it is not
    /// counted.
    static func make(_ s: UsageSnapshot, range: UsageRange, now: Date, codex c: CodexUsageSnapshot?) -> UsageSlice {
        let sources = UsageStore.shared.claudeSources
        let cal = UsageRange.cal
        let today = key(cal.startOfDay(for: now))
        var out = UsageSlice()
        out.withCodex = c != nil
        out.days = range.days(now, first: range == .all ? firstDay(s, codex: c) : nil).map { d in
            let k = key(d)
            return UsageDay(key: k, label: UsageView.label(d, short: range.many), isToday: k == today, isFuture: k > today,
                            longLabel: UsageView.longLabel(d))
        }
        var at: [String: Int] = [:]
        for (i, d) in out.days.enumerated() { at[d.key] = i }
        var from: [String: UsageSource] = [:]    // looked up once, and only for a conversation with use in the range
        for ss in s.sessions {
            var who: String?
            for (k, x) in ss.days {
                guard let i = at[k] else { continue }
                out.days[i].use = out.days[i].use + x
                let a = who ?? SessionAccounts.shared.account(ss.id) ?? DayPart.unknown
                who = a
                out.days[i].accts[a, default: 0] += x.total
                let o = from[ss.id] ?? UsageSource(sources[ss.id])
                from[ss.id] = o
                out.days[i].srcs[o.rawValue, default: 0] += x.total
            }
        }
        // Codex's sessions: one series of their own when split by account, one part when split by kind.
        for cs in c?.sessions ?? [] {
            var u = CodexDay()
            let o = UsageSource(cs.origin).rawValue
            for (k, x) in cs.days {
                guard let i = at[k] else { continue }
                out.days[i].codex = out.days[i].codex + x
                out.days[i].accts[FlowGraph.codex, default: 0] += x.t.total
                out.days[i].srcs[o, default: 0] += x.t.total
                u = u + x
            }
            if u.t.total > 0 { out.codex.append((cs, u)) }
        }
        out.all = out.days.reduce(DayUse()) { $0 + $1.use }
        out.codexAll = out.days.reduce(CodexDay()) { $0 + $1.codex }
        let keys = Set(at.keys)
        out.sessions = s.sessions.map { ($0, $0.use(in: keys)) }.filter { $0.1.total > 0 }
        var bySrc: [UsageSource: (tok: Int, n: Int)] = [:]
        for (ss, u) in out.sessions {
            let k = from[ss.id] ?? UsageSource(sources[ss.id]), e = bySrc[k] ?? (0, 0)
            bySrc[k] = (e.tok + u.total, e.n + 1)
        }
        for (cs, u) in out.codex { let k = UsageSource(cs.origin), e = bySrc[k] ?? (0, 0); bySrc[k] = (e.tok + u.t.total, e.n + 1) }
        out.sources = UsageSource.allCases.compactMap { s in bySrc[s].map { (src: s, tok: $0.tok, n: $0.n) } }
        var by: [String: (use: DayUse, codex: Tok, n: Int)] = [:]
        for (ss, u) in out.sessions { let e = by[ss.project] ?? (DayUse(), Tok(), 0); by[ss.project] = (e.use + u, e.codex, e.n + 1) }
        for (cs, u) in out.codex { let e = by[cs.project] ?? (DayUse(), Tok(), 0); by[cs.project] = (e.use, e.codex + u.t, e.n + 1) }
        out.projects = by.map { (name: $0.key, use: $0.value.use, codex: $0.value.codex, n: $0.value.n) }
            .sorted { a, b in
                let x = a.use.total + a.codex.total, y = b.use.total + b.codex.total
                return x != y ? x > y : a.name < b.name
            }
        var models = out.all.models
        for (k, v) in out.codexAll.models { models[k, default: Tok()] += v }
        out.models = models.filter { $0.value.total > 0 }.map { (id: $0.key, tok: $0.value) }
            .sorted { $0.tok.total != $1.tok.total ? $0.tok.total > $1.tok.total : $0.id < $1.id }
        // A minute in which both were replying counts once.
        out.activeMinutes = out.days.reduce(0) { n, d in
            let a = s.active[d.key] ?? [], b = c?.active[d.key] ?? []
            return n + (0..<max(a.count, b.count)).reduce(0) { m, i in
                m + ((i < a.count ? a[i] : 0) | (i < b.count ? b[i] : 0)).nonzeroBitCount
            }
        }
        return out
    }

    static func key(_ d: Date) -> String { UsageScanner.dayKey(d.timeIntervalSince1970 + 3600) }

    /// The earliest day any record has tokens on, Claude's or Codex's.
    static func firstDay(_ s: UsageSnapshot, codex c: CodexUsageSnapshot?) -> Date? {
        var first: String?
        func see(_ k: String, _ t: Int) { if k != "unknown" && t > 0 && k < (first ?? "9") { first = k } }
        for ss in s.sessions { for (k, u) in ss.days { see(k, u.total) } }
        for cs in c?.sessions ?? [] { for (k, u) in cs.days { see(k, u.t.total) } }
        return first.flatMap(date)
    }

    static func date(_ key: String) -> Date? {
        let p = key.split(separator: "-").compactMap { Int($0) }
        guard p.count == 3 else { return nil }
        return UsageRange.cal.date(from: DateComponents(year: p[0], month: p[1], day: p[2]))
    }

    /// A model id the way people say it: claude-opus-4-5-20251101 → Opus 4.5, claude-3-5-sonnet-20241022 → Sonnet 3.5,
    /// claude-sonnet-4-5 → Sonnet 4.5. An id that is not shaped like that is shown as it is.
    static func modelName(_ id: String) -> String {
        if id.isEmpty { return L("没写模型") }
        if id == "<synthetic>" { return L("本机生成") }
        var parts = id.split(separator: "-").map(String.init)
        guard parts.first == "claude", parts.count > 1 else { return id }
        parts.removeFirst()
        if let l = parts.last, l.count == 8, Int(l) != nil { parts.removeLast() }
        let names = parts.filter { Int($0) == nil }, nums = parts.filter { Int($0) != nil }
        guard names.count == 1, let n = names.first, !n.isEmpty else { return id }
        return n.prefix(1).uppercased() + n.dropFirst() + (nums.isEmpty ? "" : " " + nums.joined(separator: "."))
    }
}

/// How use moves from day to day: the last 30 days with a 7-day average, the last 8 weeks, and whether the last
/// 7 full days used more or less than the 7 before them.
struct UsageTrend {
    struct Day: Identifiable { let key: String; let date: Date; let total: Int; var avg: Double?; var longLabel: String; var id: String { key } }
    struct Week: Identifiable { let start: Date; let total: Int; let partial: Bool; var label: String; var id: Date { start } }
    enum Way: String { case up, down, flat, none }

    var days: [Day] = []
    var weeks: [Week] = []
    var last7 = 0, prev7 = 0
    var change: Double?
    var way = Way.none
    var twoWeeks = false        // the records go back at least 14 days, so a missing way means the 7 days before were empty
    var top: [Day] = []

    static func make(_ s: UsageSnapshot, now: Date, codex c: CodexUsageSnapshot?) -> UsageTrend {
        let cal = UsageRange.cal
        let today = cal.startOfDay(for: now)
        var byDay: [String: Int] = [:]
        for ss in s.sessions { for (k, u) in ss.days { byDay[k, default: 0] += u.total } }
        for cs in c?.sessions ?? [] { for (k, u) in cs.days { byDay[k, default: 0] += u.t.total } }
        let first = UsageSlice.firstDay(s, codex: c)
        func day(_ offset: Int) -> Date { cal.date(byAdding: .day, value: offset, to: today) ?? today }
        func total(_ d: Date) -> Int { byDay[UsageSlice.key(d)] ?? 0 }
        func counted(_ d: Date) -> Bool { first.map { d >= $0 } ?? false }
        var t = UsageTrend()
        for o in (0..<30).reversed() {
            let d = day(-o)
            let window = (0..<7).map { day(-o - $0) }.filter(counted)
            let avg = window.isEmpty ? nil : Double(window.reduce(0) { $0 + total($1) }) / Double(window.count)
            t.days.append(Day(key: UsageSlice.key(d), date: d, total: total(d), avg: counted(d) ? avg : nil, longLabel: UsageView.longLabel(d)))
        }
        t.last7 = (1...7).reduce(0) { $0 + total(day(-$1)) }
        t.prev7 = (8...14).reduce(0) { $0 + total(day(-$1)) }
        // Two full weeks of records are needed before `way` can be up or down.
        t.twoWeeks = first.map { $0 <= day(-14) } ?? false
        if t.twoWeeks, t.prev7 > 0 {
            let c = Double(t.last7) / Double(t.prev7) - 1
            t.change = c
            t.way = c >= 0.1 ? .up : c <= -0.1 ? .down : .flat
        }
        t.top = Array(t.days.filter { $0.total > 0 }.sorted { $0.total != $1.total ? $0.total > $1.total : $0.key > $1.key }.prefix(3))
        let thisWeek = cal.dateInterval(of: .weekOfYear, for: now)?.start ?? today
        for w in (0..<8).reversed() {
            guard let start = cal.date(byAdding: .day, value: -7 * w, to: thisWeek) else { continue }
            let span = (0..<7).compactMap { cal.date(byAdding: .day, value: $0, to: start) }.filter { $0 <= today }
            if let f = first, let last = span.last, last < f { continue }
            let md = "\(cal.component(.month, from: start))/\(cal.component(.day, from: start))"
            t.weeks.append(Week(start: start, total: span.reduce(0) { $0 + total($1) }, partial: w == 0, label: w == 0 ? L("本周") : md))
        }
        return t
    }
}

struct UsageDay: Identifiable {
    let key: String          // YYYY-MM-DD
    let label: String        // weekday and day, in the page's language
    let isToday: Bool
    let isFuture: Bool
    let longLabel: String       // weekday and day on one line, in the page's language
    /// Claude's use that day, split by the kind of work.
    var use = DayUse()
    /// Codex's use that day: not split by kind.
    var codex = CodexDay()
    /// That day's tokens by account (`DayPart.unknown` for conversations the board never saw open), Codex's under
    /// `FlowGraph.codex`: every conversation lands in exactly one, so these add up to `total`.
    var accts: [String: Int] = [:]
    /// That day's tokens by where each conversation was opened (`UsageSource` ids); these add up to `total` too.
    var srcs: [String: Int] = [:]
    var total: Int { use.total + codex.t.total }
    var replies: Int { use.replies + codex.n }
    var id: String { key }
}

/// One coloured part of every day's bar in the daily-use chart: a kind of work, an account, or a source.
struct DayPart: Identifiable {
    let id: String
    let title: String
    let color: Color
    let hint: String?
    /// The kind's place in `DayUse.cat`; nil for an account or a source.
    let kind: Int?
    /// A source (`UsageDay.srcs`) rather than an account.
    var source = false

    func value(_ d: UsageDay) -> Int { kind.map { d.use.cat[$0].total } ?? (source ? d.srcs[id] : d.accts[id]) ?? 0 }

    /// The account of the conversations the board never saw open.
    static let unknown = "?"

    /// The parts of the bars for one split.
    static func parts(_ split: DaySplit, _ days: [UsageDay]) -> [DayPart] {
        switch split {
        case .kind: return kinds + codex(days)
        case .account: return accounts(days)
        case .source: return sources(days)
        }
    }

    /// The sources with use on these days, in one fixed order: Claude's, then Codex's.
    static func sources(_ days: [UsageDay]) -> [DayPart] {
        var used = Set<String>()
        for d in days { for (k, v) in d.srcs where v > 0 { used.insert(k) } }
        return UsageSource.allCases.filter { used.contains($0.rawValue) }.map { s in
            DayPart(id: s.rawValue, title: s.title, color: Color(nsColor: NSColor(hex: s.tint)), hint: s.hint, kind: nil, source: true)
        }
    }

    static var kinds: [DayPart] {
        UsageCat.allCases.map { DayPart(id: "kind." + String($0.rawValue), title: $0.label, color: $0.color, hint: $0.hint, kind: $0.rawValue) }
    }

    /// Codex's part of the bars split by kind, when these days have any: its records do not say what kind of files it
    /// changed, so it stays one part.
    static func codex(_ days: [UsageDay]) -> [DayPart] {
        guard days.contains(where: { $0.codex.t.total > 0 }) else { return [] }
        return [DayPart(id: FlowGraph.codex, title: L("Codex（不分类）"), color: Color(nsColor: NSColor(hex: QuotaLook.codexTint)),
                        hint: L("Codex 的记录里不写改了哪类文件，所以不分进这五类；「花在产品上」也只算 Claude 的部分。"), kind: nil)]
    }

    /// The accounts with use on these days, biggest first, then the one nobody saw and Codex (as in the flow card), in
    /// the words and colours of the quota panel and the flow card.
    static func accounts(_ days: [UsageDay]) -> [DayPart] {
        var sum: [String: Int] = [:]
        for d in days { for (k, v) in d.accts where v > 0 { sum[k, default: 0] += v } }
        let ranked = sum.keys.sorted { sum[$0]! != sum[$1]! ? sum[$0]! > sum[$1]! : $0 < $1 }
        let claude = ranked.filter { $0 != unknown && $0 != FlowGraph.codex }
        return (claude + ranked.filter { $0 == unknown } + ranked.filter { $0 == FlowGraph.codex }).map { k in
            let a: String? = k == unknown ? nil : k
            return DayPart(id: k, title: FlowGraph.accountTitle(a), color: Color(nsColor: NSColor(hex: FlowGraph.tint(a))),
                           hint: a == nil ? L("看板在会话开着时记下它是哪个账号，只留最近记下的 4000 个；看板没见它开着过的会话（比如看板装上以前就结束的），或者已经被挤出这 4000 个的，对不上账号。") : nil, kind: nil)
        }
    }
}

struct UsageView: View {
    @Environment(AppModel.self) private var m
    @State private var trendHover: Date?
    private var range: UsageRange { UsageStore.shared.range }

    var body: some View {
        let store = UsageStore.shared
        UsageScroll { page(store) }
            .background(alignment: .top) { EdgeLight() }
            .background(Color.canvas)
            .navigationTitle(L("额度"))
            .onAppear { store.start(); store.refresh() }
    }

    private func page(_ store: UsageStore) -> some View {
        VStack(alignment: .leading, spacing: UsageBoard.gap) {
            if let s = store.snap { content(s) } else { loading(store) }
        }
        .padding(T.pad)
    }

    /// Usage / Trend on the left, the range on the right; on two lines when one is too narrow, and the
    /// ranges in a menu when even a line of their own is. On the page rather than in the toolbar: a toolbar that runs out
    /// of room hides its items behind a » button.
    private var header: some View {
        @Bindable var store = UsageStore.shared
        let look = Picker(L("查看方式"), selection: $store.look) { ForEach(UsageLook.allCases) { Text($0.title).tag($0) } }
            .pickerStyle(.segmented).labelsHidden().fixedSize()
        let pick = Picker(L("范围"), selection: $store.range) { ForEach(UsageRange.allCases) { Text($0.title).tag($0) } }.labelsHidden()
        let ranges = pick.pickerStyle(.segmented).fixedSize(), menu = pick.pickerStyle(.menu).fixedSize()
        let detail = store.look == .detail
        return ViewThatFits(in: .horizontal) {
            HStack(spacing: 16) { look; Spacer(minLength: 16); if detail { ranges } }
            VStack(alignment: .leading, spacing: 10) { look; if detail { ranges } }
            HStack(spacing: 16) { look; Spacer(minLength: 16); if detail { menu } }
        }
    }

    private func loading(_ store: UsageStore) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(L("第一次统计本机全部会话记录")).font(T.section)
            Text(L("要把全部记录读一遍，记录多时要等一会儿。之后只读新增的部分，几乎不用等。")).font(T.small).foregroundStyle(.secondary)
            if let p = store.progress {
                ProgressView(value: Double(p.done), total: Double(max(1, p.total))).frame(maxWidth: 360)
                Text(L("\(p.done) / \(p.total) 份记录")).font(T.meta).foregroundStyle(Color.faint)
            } else {
                ProgressView().controlSize(.small)
            }
        }
        .frame(maxWidth: .infinity, minHeight: 240, alignment: .leading)
    }

    // MARK: content

    @ViewBuilder private func content(_ s: UsageSnapshot) -> some View {
        // Codex's count once it has one; with no Codex records, only Claude is shown.
        let codex = UsageStore.shared.codexUse.flatMap { $0.files > 0 ? $0 : nil }
        header
        if s.unrecognized > 0 {
            Label(L("有 \(s.unrecognized) 份会话记录一条用量都没认出来，记录格式可能变了，下面的数字会偏少。"), systemImage: "exclamationmark.triangle")
                .font(T.small).foregroundStyle(Color.wait)
        }
        if let n = codex?.unreadable, n > 0 {
            Label(L("有 \(n) 份 Codex 会话记录读不出来，Codex 的数字会偏少。"), systemImage: "exclamationmark.triangle")
                .font(T.small).foregroundStyle(Color.wait)
        }
        CodexCounting()
        if UsageStore.shared.look == .trend {
            let t = UsageTrend.make(s, now: m.today, codex: codex)
            UsageBoard {
                trendDays(t, at: s.at).layoutValue(key: UsageBoard.Slot.self, value: .days)
                if UsageQuotaPanel.shows { UsageQuotaPanel().layoutValue(key: UsageBoard.Slot.self, value: .quota) }
            }
            trendWeeks(t)
        } else {
            let sl = UsageSlice.make(s, range: range, now: m.today, codex: codex)
            UsageBoard {
                hero(sl, at: s.at).layoutValue(key: UsageBoard.Slot.self, value: .total)
                UsageNowCard().layoutValue(key: UsageBoard.Slot.self, value: .now)
                if sl.count > 0 { UsageFlowCard(rows: sl.sessions, range: range, codex: sl.codex).layoutValue(key: UsageBoard.Slot.self, value: .map) }
                if UsageQuotaPanel.shows { UsageQuotaPanel().layoutValue(key: UsageBoard.Slot.self, value: .quota) }
            }
            dayChart(sl.days, all: sl.all)
            projectTable(sl.projects, total: sl.total)
            modelTable(sl.models, total: sl.total)
            sessionTable(sl)
        }
        method(s, codex: codex)
    }

    /// The total: a big thin number with three small ones beside it (below it when there is no room), one bar split by
    /// what the tokens were, and the three parts under it. What each part and each small number means is in the card
    /// that shows on hover.
    private func hero(_ sl: UsageSlice, at: Date) -> some View {
        let t = sl.tok, codex = sl.withCodex
        let whose = codex ? L("\(range.title) · 本机 Claude Code 和 Codex 的会话") : L("\(range.title) · 本机全部 Claude Code 会话")
        let parts: [(String, Int, String, UInt32)] = [
            (L("AI 写出"), t.o, L("回复里的文字、代码、思考过程和调用工具的内容"), Self.partTints[0]),
            (L("新读入"), t.fresh, L("第一次读进对话的内容"), Self.partTints[1]),
            (L("缓存复用"), t.r, L("每次回复都把整段对话重读一遍，大多走缓存；按接口价格约为普通读入的一成"), Self.partTints[2]),
        ]
        let total = HStack(alignment: .firstTextBaseline, spacing: 10) {
            BigNumber(text: tokText(t.total)).floatNote(L("各来源用了多少"), sl.sourceLines)
            Text("token").font(.system(size: 15)).foregroundStyle(.secondary).explain("token")
        }
        return VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                // The count of conversations is shown among the small numbers; a screen reader hears the whole line.
                Text(whose).font(T.small).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityLabel(codex ? L("\(range.title) · 本机 Claude Code 和 Codex 的会话 · \(sl.count) 个会话用过")
                                              : L("\(range.title) · 本机全部 Claude Code 会话 · \(sl.count) 个会话用过"))
                Spacer(minLength: 8)
                UsageCheckedAt(at: at)
            }
            .frame(minHeight: UsageBoard.head)
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .bottom, spacing: 16) { total; Spacer(minLength: 16); UsageStats(sl: sl).padding(.bottom, 6) }
                VStack(alignment: .leading, spacing: 12) { total; UsageStats(sl: sl) }
            }
            Spacer(minLength: 0)
            SplitBar(parts: parts.enumerated().map { SplitPart(id: $0.offset, value: Double($0.element.1), tint: $0.element.3) })
            FlowRow(spacing: 18) {
                ForEach(Array(parts.enumerated()), id: \.offset) { _, p in
                    let c = Color(nsColor: NSColor(hex: p.3))
                    HStack(spacing: 6) {
                        Circle().fill(c).frame(width: 7, height: 7).shadow(color: c.opacity(0.8), radius: 3)
                        Text(p.0).font(T.small).foregroundStyle(.secondary)
                        Text(tokText(p.1)).font(T.num(12, .semibold))
                    }
                    .floatNote(p.0, [p.2])
                }
            }
        }
        .padding(UsageBoard.inset)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .glassCard()
    }

    // MARK: chart

    private func dayChart(_ days: [UsageDay], all: DayUse) -> some View {
        UsageDayChart(days: days, all: all, range: range)
    }

    /// Sun … Sat, for the English page.
    private static let enDays = ["Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"]

    static func longLabel(_ d: Date) -> String {
        let cal = UsageRange.cal
        let i = cal.component(.weekday, from: d) - 1
        let md = "\(cal.component(.month, from: d))/\(cal.component(.day, from: d))"
        if Lang.shared.isEnglish { return enDays[i] + " " + md }
        if !Lang.shared.isChinese { return d.formatted(.dateTime.weekday(.abbreviated).month(.defaultDigits).day().locale(Lang.shared.locale)) }
        return "周" + ["日", "一", "二", "三", "四", "五", "六"][i] + " " + md  // not UI text: weekday names for Chinese pages; English pages use enDays, the others their own locale
    }

    static func label(_ d: Date, short: Bool) -> String {
        let cal = UsageRange.cal
        let i = cal.component(.weekday, from: d) - 1
        if !Lang.shared.isChinese && !Lang.shared.isEnglish {
            let md = d.formatted(.dateTime.month(.defaultDigits).day().locale(Lang.shared.locale))
            return short ? md : d.formatted(.dateTime.weekday(.abbreviated).locale(Lang.shared.locale)) + "\n" + md
        }
        let wd = Lang.shared.isEnglish ? enDays[i] : ["日", "一", "二", "三", "四", "五", "六"][i]  // not UI text: weekday names for Chinese pages
        let md = "\(cal.component(.month, from: d))/\(cal.component(.day, from: d))"
        return short ? md : "\(wd)\n\(md)"
    }

    // MARK: projects

    /// The widest a project's or a model's name column gets; past it, the table's other columns take the room.
    static let nameMax: CGFloat = 300

    /// Each column's least and most width: name, use, share, spent on the product, split bar, conversations. The
    /// numbers keep their widths; the room left over goes to the name (up to nameMax) and the bar, so on a wide window
    /// the bars grow into a bar chart instead of an empty gap opening after the names.
    static var projectCols: [(min: CGFloat, max: CGFloat)] {
        let nW: CGFloat = Lang.shared.isChinese ? 40 : 88   // the heading in the other languages is longer than the Chinese one
        return [(160, nameMax), (90, 90), (60, 60), (80, 80), (200, .infinity), (nW, nW)]
    }

    /// Name, use, share, the bar, written, newly read, cache reused; laid out like the project table.
    static let modelCols: [(min: CGFloat, max: CGFloat)] = [(160, nameMax), (90, 90), (60, 60), (100, .infinity), (90, 90), (90, 90), (100, 100)]

    /// The widest a conversation's name gets; past it the bar takes the room.
    static let sessionNameMax: CGFloat = 480

    /// Conversation, project, use, the bar, written, subtasks, last active; laid out like the two tables above.
    static var sessionCols: [(min: CGFloat, max: CGFloat)] {
        let subW: CGFloat = Lang.shared.isChinese ? 50 : 60   // the heading in the other languages is longer than the Chinese one
        return [(220, sessionNameMax), (150, 150), (80, 80), (40, .infinity), (70, 70), (subW, subW), (80, 80)]
    }

    /// The narrowest the page may be: the widest of the three tables at its least, with each row's own padding (10), the
    /// card's and the page's.
    static var least: CGFloat {
        max(SpreadRow(cols: projectCols).least, SpreadRow(cols: modelCols).least, SpreadRow(cols: sessionCols).least)
            + 2 * (10 + UsageBoard.inset + T.pad)
    }

    /// What the tokens were (written, newly read, cache reused): the total's bar, each model's and each conversation's.
    static let partTints: [UInt32] = [0xf7a35c, 0x6ea8ff, 0x4fd1c5]

    /// `total`: the page's total, Claude's and Codex's. The product share is Claude's part alone: Codex's records do not
    /// say what kind of files it changed.
    private func projectTable(_ rows: [(name: String, use: DayUse, codex: Tok, n: Int)], total: Int) -> some View {
        let cols = Self.projectCols
        let top = Double(max(1, rows.map { $0.use.total + $0.codex.total }.max() ?? 1))
        return VStack(alignment: .leading, spacing: 10) {
            Text(L("按项目")).font(T.section)
                .help(L("归到哪个项目：任务卡写的项目（要是仓库名）> 会话开在哪个仓库 > 改得最多的仓库 > 任务卡写的名字 > 未归属。不在任何仓库里的文件夹，按它在项目文件夹（设置里选的）下的第一层文件夹算。"))
            VStack(spacing: 0) {
                SpreadRow(cols: cols) {
                    Text(L("项目")).frame(maxWidth: .infinity, alignment: .leading)
                    Text(L("用量")).frame(maxWidth: .infinity, alignment: .trailing)
                    Text(L("占全部")).frame(maxWidth: .infinity, alignment: .trailing)
                    Text(L("花在产品上")).frame(maxWidth: .infinity, alignment: .trailing).explain("花在产品上")  // not UI text: glossary key
                    Text(L("分布")).frame(maxWidth: .infinity, alignment: .leading)
                    Text(L("会话")).frame(maxWidth: .infinity, alignment: .trailing)
                }
                .font(T.label).foregroundStyle(.secondary).padding(.horizontal, 10).padding(.bottom, 8)
                Divider()
                ForEach(rows, id: \.name) { name, use, codex, n in
                    let v = (use: use, codex: codex.total, n: n, total: use.total + codex.total)
                    let repo = m.repos.first { $0.name == name }
                    UsageRowButton(enabled: repo != nil, action: { if let r = repo { m.page = .project(r.id) } }) {
                        SpreadRow(cols: cols) {
                            Text(SessionUse.shown(name)).lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
                                .foregroundStyle(name == SessionUse.unassigned ? .secondary : .primary)
                            Text(tokText(v.total)).font(T.num(13, .medium)).frame(maxWidth: .infinity, alignment: .trailing)
                            Text(pct(v.total, total)).font(T.num(12, .regular)).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .trailing)
                            Text(pct(v.use.cat[UsageCat.code.rawValue].total, v.use.total)).font(T.num(12, .regular)).frame(maxWidth: .infinity, alignment: .trailing)
                            CatBar(use: v.use, codex: v.codex, scale: Double(v.total) / top).frame(maxWidth: .infinity, minHeight: 8, maxHeight: 8)
                            Text(verbatim: String(v.n)).font(T.num(12, .regular)).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .trailing)
                        }
                        .font(T.body)
                    }
                    Divider().opacity(0.6)
                }
                if rows.isEmpty { Text(L("这段时间没有用量")).font(T.small).foregroundStyle(Color.faint).padding(10) }
            }
        }
        .padding(UsageBoard.inset).glassCard()
    }

    // MARK: models

    private func modelTable(_ rows: [(id: String, tok: Tok)], total: Int) -> some View {
        let cols = Self.modelCols
        let top = Double(max(1, rows.map { $0.tok.total }.max() ?? 1))
        let tints = Self.partTints.map { Color(nsColor: NSColor(hex: $0)) }
        return VStack(alignment: .leading, spacing: 10) {
            Text(L("按模型")).font(T.section)
            VStack(spacing: 0) {
                SpreadRow(cols: cols) {
                    Text(L("模型")).frame(maxWidth: .infinity, alignment: .leading)
                    Text(L("用量")).frame(maxWidth: .infinity, alignment: .trailing)
                    Text(L("占全部")).frame(maxWidth: .infinity, alignment: .trailing)
                    Color.clear.frame(height: 1).accessibilityHidden(true)   // over the bar
                    Text(L("AI 写出")).frame(maxWidth: .infinity, alignment: .trailing)
                    Text(L("新读入")).frame(maxWidth: .infinity, alignment: .trailing)
                    Text(L("缓存复用")).frame(maxWidth: .infinity, alignment: .trailing)
                }
                .font(T.label).foregroundStyle(.secondary).padding(.horizontal, 10).padding(.bottom, 8)
                Divider()
                ForEach(rows, id: \.id) { id, t in
                    SpreadRow(cols: cols) {
                        Text(UsageSlice.modelName(id)).lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
                            .foregroundStyle(id.isEmpty ? .secondary : .primary)
                            .help(id.hasPrefix("claude-") ? id : "")   // the full name of a real model; nothing for the two made-up ones
                        Text(tokText(t.total)).font(T.num(13, .medium)).frame(maxWidth: .infinity, alignment: .trailing)
                        Text(pct(t.total, total)).font(T.num(12, .regular)).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .trailing)
                        // Its length is the model's use against the busiest model's; the colours are the three columns after it.
                        SegBar(segs: [(t.o, tints[0]), (t.fresh, tints[1]), (t.r, tints[2])], scale: Double(t.total) / top)
                            .frame(maxWidth: .infinity, minHeight: 8, maxHeight: 8).accessibilityHidden(true)
                        Text(tokText(t.o)).font(T.num(12, .regular)).frame(maxWidth: .infinity, alignment: .trailing)
                        Text(tokText(t.fresh)).font(T.num(12, .regular)).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .trailing)
                        Text(tokText(t.r)).font(T.num(12, .regular)).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .trailing)
                    }
                    .font(T.body).padding(.horizontal, 10).padding(.vertical, 8)
                    Divider().opacity(0.6)
                }
                if rows.isEmpty { Text(L("这段时间没有用量")).font(T.small).foregroundStyle(Color.faint).padding(10) }
            }
        }
        .padding(UsageBoard.inset).glassCard()
    }

    // MARK: sessions

    /// One line of the conversations table: a Claude conversation or a Codex session, with what it used in the range.
    private struct SessionLine {
        let id: String
        let title: String?
        let project: String
        /// How it was put in its project, as the page says it.
        let rule: String
        let ruleHelp: String
        let tok: Tok
        let subtasks: Int
        let last: Date?
    }

    private func sessionTable(_ sl: UsageSlice) -> some View {
        let claude = sl.sessions.map { s, u in
            SessionLine(id: s.id, title: s.title, project: s.project, rule: s.ruleText,
                        ruleHelp: s.cardProject.map { L("任务卡写的是「\($0)」，不是仓库名，所以按\(s.ruleWord)归") } ?? "",
                        tok: u.tok, subtasks: s.subagents, last: s.last)
        }
        let codex = sl.codex.map { s, u in
            SessionLine(id: s.id, title: s.title, project: s.project, rule: "Codex · " + s.ruleText, ruleHelp: "",  // not UI text: a product name, the same in every language
                        tok: u.t, subtasks: s.children, last: s.last)
        }
        let sorted = (claude + codex).sorted { $0.tok.total != $1.tok.total ? $0.tok.total > $1.tok.total : $0.id < $1.id }
        let showAll = UsageStore.shared.allSessions
        let top = showAll ? sorted[...] : sorted.prefix(10)
        let cols = Self.sessionCols
        let most = Double(max(1, sorted.first?.tok.total ?? 1))
        let tints = Self.partTints.map { Color(nsColor: NSColor(hex: $0)) }
        return VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Text(showAll ? L("全部会话（\(sorted.count) 个）") : L("用得最多的会话")).font(T.section)
                Spacer()
                if sorted.count > 10 {
                    Button { withAnimation(.smooth) { UsageStore.shared.allSessions.toggle() } } label: {
                        Text(showAll ? L("只看前 10 个") : L("显示全部 \(sorted.count) 个")).roomy(5, 4)
                    }
                    .buttonStyle(.link).font(T.small)
                }
            }
            // Lazy: showing every row can list every conversation on the machine; only the rows in view are drawn.
            LazyVStack(spacing: 0) {
                SpreadRow(cols: cols) {
                    Text(L("会话")).frame(maxWidth: .infinity, alignment: .leading)
                    Text(L("项目")).frame(maxWidth: .infinity, alignment: .leading)
                    Text(L("用量")).frame(maxWidth: .infinity, alignment: .trailing)
                    Color.clear.frame(height: 1).accessibilityHidden(true)   // over the bar
                    Text(L("AI 写出")).frame(maxWidth: .infinity, alignment: .trailing).explain("AI 写出")  // not UI text: glossary key
                    Text(L("子任务")).frame(maxWidth: .infinity, alignment: .trailing).explain("子任务")  // not UI text: glossary key
                    Text(L("最后在动")).frame(maxWidth: .infinity, alignment: .trailing)
                }
                .font(T.label).foregroundStyle(.secondary).padding(.horizontal, 10).padding(.bottom, 8)
                Divider()
                ForEach(Array(top), id: \.id) { s in
                    let u = s.tok
                    let live = m.sessions.first { $0.sessionId == s.id }
                    UsageRowButton(enabled: live != nil, action: { if let l = live { m.show(session: l.id) } }) {
                        SpreadRow(cols: cols) {
                            HStack(spacing: 6) {
                                if live != nil { Circle().fill(Color.busy).frame(width: 6, height: 6).help(L("这个会话还开着，点一下到「此刻」看")) }
                                Text(s.title ?? L("（没有名字）")).lineLimit(1)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(SessionUse.shown(s.project)).lineLimit(1)
                                Text(s.rule).font(T.meta).foregroundStyle(Color.faint).help(s.ruleHelp)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            Text(tokText(u.total)).font(T.num(13, .medium)).frame(maxWidth: .infinity, alignment: .trailing)
                            // Its length is the conversation's use against the busiest one's; the colours as in the model table.
                            SegBar(segs: [(u.o, tints[0]), (u.fresh, tints[1]), (u.r, tints[2])], scale: Double(u.total) / most)
                                .frame(maxWidth: .infinity, minHeight: 8, maxHeight: 8).accessibilityHidden(true)
                            Text(tokText(u.o)).font(T.num(12, .regular)).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .trailing)
                            Text(verbatim: s.subtasks > 0 ? String(s.subtasks) : "—").font(T.num(12, .regular)).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .trailing)
                            ClockText { now in s.last.map { ago($0, now) } ?? "—" }.font(T.small).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .trailing)
                        }
                        .font(T.body)
                    }
                    Divider().opacity(0.6)
                }
            }
        }
        .padding(UsageBoard.inset).glassCard()
    }

    // MARK: trend

    private func trendDays(_ t: UsageTrend, at: Date) -> some View {
        let tip = trendHover.flatMap { h in t.days.first { UsageRange.cal.isDate($0.date, inSameDayAs: h) } }
        return VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                Text(L("最近 30 天")).font(T.section)
                Spacer()
                UsageCheckedAt(at: at)
            }
            .frame(height: UsageBoard.head)
            HStack(spacing: 14) {
                HStack(spacing: 5) { RoundedRectangle(cornerRadius: 2).fill(UsageCat.code.color.opacity(0.45)).frame(width: 10, height: 10); Text(L("每天")).font(T.small) }
                HStack(spacing: 5) { Capsule().fill(UsageCat.code.color).frame(width: 14, height: 3); Text(L("7 天平均")).font(T.small) }
            }
            Chart {
                ForEach(t.days) { d in
                    BarMark(x: .value(L("日期"), d.date, unit: .day), y: .value("token", d.total), width: .ratio(0.6))
                        .foregroundStyle(UsageCat.code.color.opacity(tip == nil || tip?.key == d.key ? 0.45 : 0.2))
                }
                ForEach(t.days.filter { $0.avg != nil }) { d in
                    LineMark(x: .value(L("日期"), d.date, unit: .day), y: .value(L("7 天平均"), d.avg ?? 0))
                        .foregroundStyle(UsageCat.code.color).lineStyle(StrokeStyle(lineWidth: 2)).interpolationMethod(.monotone)
                }
                if let d = tip {
                    RuleMark(x: .value(L("日期"), d.date, unit: .day)).foregroundStyle(.clear)
                        .annotation(position: .top, overflowResolution: .init(x: .fit(to: .chart), y: .disabled)) {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(d.longLabel + " · " + tokText(d.total)).font(T.label)
                                if let a = d.avg { Text(L("7 天平均 \(tokText(Int(a)))")).font(T.meta).foregroundStyle(.secondary) }
                            }
                            .padding(10).background(.regularMaterial, in: RoundedRectangle(cornerRadius: 8))
                        }
                }
            }
            .chartXSelection(value: $trendHover)
            .chartXAxis {
                // Every 7th day counted back from the newest, so the newest is always named; it is written leftward
                // from its bar, or the chart's edge cuts it. The dates the way the page's language writes
                // them, as in the sentence under the chart.
                let ticks = Swift.stride(from: t.days.count - 1, through: 0, by: -7).map { t.days[$0].date }
                AxisMarks(values: ticks) { v in
                    AxisGridLine().foregroundStyle(.quaternary)
                    AxisValueLabel(anchor: v.as(Date.self) == ticks.first ? .topTrailing : nil) {
                        if let d = v.as(Date.self) {
                            Text(verbatim: UsageView.label(d, short: true))
                                .font(.system(size: 10)).foregroundStyle(Color.primary.opacity(0.72))
                        }
                    }
                }
            }
            .chartYAxis {
                AxisMarks(position: .leading, values: .automatic(desiredCount: 4)) { v in
                    AxisGridLine().foregroundStyle(.quaternary)
                    AxisValueLabel { if let n = v.as(Int.self) { Text(axisTok(n)).font(.system(size: 10)).foregroundStyle(Color.faint) } }
                }
            }
            .frame(minHeight: 230, idealHeight: 230, maxHeight: .infinity)
            Text(trendSummary(t)).font(T.small).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
        .padding(UsageBoard.inset)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .glassCard()
    }

    private func trendSummary(_ t: UsageTrend) -> String {
        let n = Int((abs(t.change ?? 0) * 100).rounded())
        var s: String
        switch t.way {
        case .up: s = L("到昨天为止的 7 天一共 \(tokText(t.last7))，比再之前 7 天多 \(n)%，在涨。")
        case .down: s = L("到昨天为止的 7 天一共 \(tokText(t.last7))，比再之前 7 天少 \(n)%，在落。")
        case .flat: s = L("到昨天为止的 7 天一共 \(tokText(t.last7))，和再之前 7 天差不多（相差不到一成）。")
        case .none: s = t.twoWeeks ? L("到昨天为止的 7 天一共 \(tokText(t.last7))，再之前那 7 天没有用量，没法比。") : L("记录还不满两周，看不出是在涨还是在落。")
        }
        if !t.top.isEmpty {
            let sep = L("、")
            s += L("用得最多的几天：\(t.top.map { $0.longLabel + " " + tokText($0.total) }.joined(separator: sep))。")
        }
        return s
    }

    private func trendWeeks(_ t: UsageTrend) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(L("按周")).font(T.section)
            Chart {
                ForEach(t.weeks) { w in
                    BarMark(x: .value(L("周"), w.label), y: .value("token", w.total), width: .ratio(0.55))
                        .foregroundStyle(UsageCat.code.color.opacity(w.partial ? 0.4 : 0.8))
                        .annotation(position: .top) { Text(tokText(w.total)).font(T.num(10, .regular)).foregroundStyle(.secondary) }
                }
            }
            .chartXScale(domain: t.weeks.map(\.label))
            .chartYAxis {
                AxisMarks(position: .leading, values: .automatic(desiredCount: 4)) { v in
                    AxisGridLine().foregroundStyle(.quaternary)
                    AxisValueLabel { if let n = v.as(Int.self) { Text(axisTok(n)).font(.system(size: 10)).foregroundStyle(Color.faint) } }
                }
            }
            .frame(height: 170)
            Text(L("每根柱子是从那个周一起的一周；本周还没过完，颜色浅一些。")).font(T.meta).foregroundStyle(Color.faint)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(UsageBoard.inset).glassCard()
    }

    // MARK: method

    private func method(_ s: UsageSnapshot, codex c: CodexUsageSnapshot?) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(L("怎么算的")).font(T.label).foregroundStyle(.secondary)
            Group {
                Text(L("只读本机的会话记录，不读任何账号凭证。现在读了 \(s.files + (c?.files ?? 0)) 份，共 \(String(format: "%.1f", Double(s.bytes + (c?.bytes ?? 0)) / 1e9)) GB。"))
                Text(L("同一条回复只算一次，续接或分叉出来的副本不重复算。"))
                    .help(c == nil ? "" : L("Codex 每条回复记一次用量，同一条只算一次；老版本 Codex 只记累计合计，就按合计涨了多少算，分出去的会话开头重放的那段不算。按合计算的这部分，跟逐条记的比会差一点，补不回来。"))
                Text(L("会话记录删掉以后，已经算过的用量还留着。"))
                Text(L("没算进来的：Grok 应用只有本周额度，在额度卡里；Claude 桌面版的聊天和 Cowork 不在 Claude Code 的会话记录里。"))
                if let c {
                    if c.unreadable > 0 { Text(L("有 \(c.unreadable) 份 Codex 记录读不出来，没算进去。")) }
                } else {
                    Text(L("Codex 的用量没算在这里。"))
                }
            }
            .font(T.meta).foregroundStyle(Color.faint).fixedSize(horizontal: false, vertical: true)
        }
    }
}

// MARK: - pieces

/// When the records were last looked at. Its own view, so a look that read nothing new changes these words and not the
/// page around them.
struct UsageCheckedAt: View {
    /// When the numbers on the page were worked out.
    let at: Date
    var body: some View {
        let t = max(UsageStore.shared.checkedAt ?? at, at)
        Text(L("截至 ") + t.formatted(Date.FormatStyle(date: .omitted, time: .shortened).locale(Lang.shared.locale))).font(T.meta).foregroundStyle(.primary)   // top-right row sits under the key light: primary ink keeps it ≥ 4.5 : 1
            .help(L("每分钟读一次新增的会话记录"))
    }
}

/// How far the first count of Codex's records has come, while it runs. Its own view: each step redraws this line, not
/// the page.
struct CodexCounting: View {
    var body: some View {
        if let p = UsageStore.shared.codexProgress {
            HStack(spacing: 10) {
                ProgressView(value: Double(p.done), total: Double(max(1, p.total))).frame(width: 160)
                Text(L("正在数 Codex 的历史记录，\(p.done) / \(p.total) 个会话；数完之前，下面的数还不含 Codex。"))
                    .font(T.small).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            .accessibilityElement(children: .combine)
        }
    }
}

/// How much of each Claude account's week is used and when it resets: what /usage kept, or what the newest reply
/// brought through the status line, whichever is newer. Its own view, as the Codex card. Reads no clock: whether a
/// week has reset is worked out at each look (every minute).
struct ClaudeQuotaCard: View {
    var body: some View {
        let store = UsageStore.shared
        ForEach(Array(store.claude.enumerated()), id: \.offset) { i, q in
            // Pointing at an account lights its chain in the account → project → conversation map, and the other way round.
            let id = "a:" + q.account, lit = FlowFocus.shared.lit
            if i > 0 { QuotaGap() }
            UsageStat(line: QuotaLook.claude(q, resets: i < store.claudeResets.count ? store.claudeResets[i] : .init(),
                                             pace: i < store.claudePace.count ? store.claudePace[i] : nil))   // the pace sentence
                .opacity(lit.map { $0.nodes.contains(id) ? 1 : 0.35 } ?? 1)
                .hovering { FlowFocus.shared.point(id, $0) }
        }
    }
}

/// The notice about Claude's week. Off until turned on; turning it on asks macOS for permission, as the menu bar
/// switch does.
struct ClaudeQuotaNotify: View {
    var body: some View {
        let store = UsageStore.shared
        VStack(alignment: .leading, spacing: 4) {
            Toggle(isOn: Binding(get: { store.claudeNotify }, set: { store.setClaudeNotify($0) })) {
                Text(verbatim: "Claude · " + L("本周用到 80% 和 95% 时发系统通知"))
            }
            .toggleStyle(.checkbox).font(T.meta).roomy()
            if store.claudeNotify && AppModel.shared.notifyDenied {
                Button(L("系统没有允许看板发通知，现在发不出来。去系统设置里打开…")) { Notify.openSystemSettings() }
                    .buttonStyle(.link).font(T.meta)
            }
        }
    }
}

/// How much of the Codex quota is used and when it resets, from the newest reply Codex wrote it with. Its own view, so
/// a change on it does not lay out the page around it. Reads no clock: whether a window has reset is worked out at
/// each look (every minute).
struct CodexQuotaCard: View {
    var body: some View {
        let store = UsageStore.shared
        if let q = store.codex {
            // Pointing at it lights Codex's chain in the account → project → conversation map, as an account's row does.
            let id = "a:" + FlowGraph.codex, lit = FlowFocus.shared.lit
            ForEach(Array(QuotaLook.codex(q, reset: store.codexReset, name: store.codexName).enumerated()), id: \.offset) { i, line in
                if i > 0 || !store.claude.isEmpty { QuotaGap() }
                UsageStat(line: line)
                    .opacity(lit.map { $0.nodes.contains(id) ? 1 : 0.35 } ?? 1)
                    .hovering { FlowFocus.shared.point(id, $0) }
            }
        }
    }
}

/// How much of this week's Grok quota is used and when it resets, from what the Grok app last kept. Its own view, as
/// the Codex card. Reads no clock: whether the week had reset and whether the numbers are out of date are worked out
/// at each look (every minute).
struct GrokQuotaCard: View {
    var body: some View {
        let store = UsageStore.shared
        if let q = store.grok {
            if !store.claude.isEmpty || store.codex != nil { QuotaGap() }
            UsageStat(line: QuotaLook.grok(q, reset: store.grokReset, stale: store.grokStale))
        }
    }
}

/// Between two quotas: a hairline with the same room above and below, sharing out the height the panel has to spare.
private struct QuotaGap: View {
    var body: some View {
        Spacer(minLength: 7)
        Divider().opacity(0.5)
        Spacer(minLength: 7)
    }
}

/// Every quota in one list: Claude's accounts, Codex, Grok, a thin bar each.
struct UsageQuotaPanel: View {
    static var shows: Bool { let s = UsageStore.shared; return !s.claude.isEmpty || s.codex != nil || s.grok != nil }
    var body: some View {
        let dim = FlowFocus.shared.lit != nil
        VStack(alignment: .leading, spacing: 0) {
            Text(L("额度")).font(T.section).frame(height: UsageBoard.head).padding(.bottom, 10)
                .help([L("读的是 Claude Code 打开 /usage 时自己存下的数，或状态栏随每次回复送来的数，哪个新用哪个；不读账号凭证"),
                       L("读的是 Codex 每次回复时记进对话记录的额度；余额和套餐不显示"),
                       L("读的是 Grok 应用自己存下的本周用量；余额和套餐不显示")].joined(separator: "\n"))
            ClaudeQuotaCard()
            CodexQuotaCard()
            // Not in the map: it steps back while a chain in it is lit.
            GrokQuotaCard().opacity(dim ? 0.35 : 1)
            if !UsageStore.shared.claude.isEmpty {
                QuotaGap()
                ClaudeQuotaNotify()
            }
        }
        .padding(UsageBoard.inset)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .glassCard()
    }
}

/// One quota line: badge, whose, how much (right), a thin bar, and when it resets. The sentences behind it (where the
/// numbers came from and when, the pace, what to do when there are none) are in the card that shows on hover.
struct UsageStat: View {
    let line: QuotaLine
    var body: some View {
        let tint = Color(nsColor: NSColor(hex: line.tint))
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                // A badge with no number is drawn darker, and its letter white: chosen for at least 4.5 : 1 on every account's colour.
                Text(verbatim: line.mark).font(.system(size: 10, weight: .bold, design: .rounded)).foregroundStyle(line.used == nil ? .white : Color.black.opacity(0.78))
                    .frame(width: 16, height: 16)
                    .background(tint.opacity(line.used == nil ? 0.5 : 0.92), in: RoundedRectangle(cornerRadius: 4, style: .continuous))
                Text(line.title).font(.system(size: 12.5, weight: .medium)).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 8)
                Text(line.value).font(T.num(12.5, .semibold)).fixedSize()
                    .foregroundStyle(line.full ? Color(nsColor: NSColor(hex: QuotaLook.red)) : line.used == nil ? Color.secondary : Color.primary)
            }
            QuotaBar(used: line.used, tint: tint, full: line.full)
            if let s = line.short {
                Text(s).font(T.meta).foregroundStyle(Color.faint).frame(maxWidth: .infinity, alignment: .trailing)
            }
        }
        .contentShape(Rectangle())
        .floatNote(line.title, line.notes)
    }
}

/// The page's scroll view. Where there is less room than the tables need (the sidebar dragged wide), the page keeps its
/// least width and scrolls sideways as well, instead of losing both its edges. The room is read from outside the scroll
/// view: one that scrolls only up and down is never narrower than what it holds.
struct UsageScroll<Page: View>: View {
    @ViewBuilder let page: Page

    var body: some View {
        GeometryReader { g in
            let narrow = g.size.width < UsageView.least
            ScrollView(narrow ? [.vertical, .horizontal] : .vertical) {
                page.frame(width: narrow ? UsageView.least : nil)
                    .frame(maxWidth: .infinity, minHeight: narrow ? g.size.height : nil, alignment: .topLeading)
            }
        }
    }
}

/// The page's first cards on one grid: the gap between any two is the same, and cards in a row are as tall as the
/// tallest of them. What shares a row follows the width: the total beside the now card and the map beside the quotas;
/// on a narrower page the total and the map take whole rows and the now card stands beside the quotas. A card that is
/// not there leaves its row to the other.
struct UsageBoard: Layout {
    static let gap: CGFloat = 14, inset: CGFloat = 18, head: CGFloat = 24
    enum Card { case total, now, map, quota, days }
    struct Slot: LayoutValueKey { static let defaultValue = Card.total }

    /// The right-hand column: about a third of the page, within limits.
    static let sideMin: CGFloat = 330, sideMax: CGFloat = 520, sideShare: CGFloat = 0.32
    /// The narrowest the map may be with the quotas beside it.
    static let mapMin: CGFloat = 660

    static func side(_ width: CGFloat) -> CGFloat { min(sideMax, max(sideMin, (width - gap) * sideShare)) }

    static func rows(_ there: [Card], width: CGFloat) -> [[Card]] {
        let has = Set(there), quota = has.contains(.quota), map: [[Card]] = has.contains(.map) ? [[.map]] : []
        if has.contains(.days) { return quota ? [[.days, .quota]] : [[.days]] }
        guard quota else { return [[.total, .now]] + map }
        if !map.isEmpty, width - gap - side(width) >= mapMin { return [[.total, .now], [.map, .quota]] }
        return [[.total], [.now, .quota]] + map
    }

    /// Each row's cards with their widths.
    private func plan(_ subviews: Subviews, _ width: CGFloat) -> [[(LayoutSubview, CGFloat)]] {
        let by = Dictionary(subviews.map { ($0[Slot.self], $0) }, uniquingKeysWith: { a, _ in a })
        return Self.rows(subviews.map { $0[Slot.self] }, width: width).map { row in
            let s = row.compactMap { by[$0] }
            guard s.count == 2 else { return s.map { ($0, width) } }
            let half = row == [.now, .quota]
            let right = half ? ((width - Self.gap) / 2).rounded() : Self.side(width).rounded()
            return [(s[0], width - Self.gap - right), (s[1], right)]
        }
    }

    private func height(_ row: [(LayoutSubview, CGFloat)]) -> CGFloat {
        row.map { $0.0.sizeThatFits(ProposedViewSize(width: $0.1, height: nil)).height }.max() ?? 0
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width.flatMap { $0.isFinite ? $0 : nil } ?? Self.mapMin + Self.gap + Self.sideMin
        let rows = plan(subviews, width)
        return CGSize(width: width, height: rows.map(height).reduce(0, +) + Self.gap * CGFloat(max(0, rows.count - 1)))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = bounds.minY
        for row in plan(subviews, bounds.width) {
            let h = height(row)
            var x = bounds.minX
            for (s, w) in row {
                s.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(width: w, height: h))
                x += w + Self.gap
            }
            y += h + Self.gap
        }
    }
}

struct CatBar: View {
    let use: DayUse
    /// Codex's tokens in the row: one part after the five kinds, as in the day bars.
    let codex: Int
    /// The row's use against the table's biggest row: how far along the track the bar runs.
    let scale: Double
    var body: some View {
        let all = use.total + codex
        let kinds = UsageCat.allCases.map { (v: use.cat[$0.rawValue].total, c: $0.color, name: $0.label) }
        let parts = kinds + (codex > 0 ? [(v: codex, c: Color(nsColor: NSColor(hex: QuotaLook.codexTint)), name: L("Codex（不分类）"))] : [])
        SegBar(segs: parts.map { ($0.v, $0.c) }, scale: scale)
            .help(parts.map { "\($0.name) \(pct($0.v, all))" }.joined(separator: "  "))
    }
}

/// Parts side by side in one thin bar that runs `scale` of the way along a faint track, so a table's rows read as a
/// bar chart: the length is the row's size, the colours what it was made of.
struct SegBar: View {
    let segs: [(v: Int, c: Color)]
    let scale: Double
    var body: some View {
        GeometryReader { g in
            let t = max(1, segs.reduce(0) { $0 + $1.v })
            let w = g.size.width * CGFloat(min(1, max(0, scale)))
            ZStack(alignment: .leading) {
                RoundedRectangle(cornerRadius: 2).fill(Color.primary.opacity(0.06))
                HStack(spacing: 1) {
                    ForEach(segs.indices, id: \.self) { i in
                        if segs[i].v > 0 { Rectangle().fill(segs[i].c).frame(width: max(1, w * CGFloat(segs[i].v) / CGFloat(t) - 1)) }
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: 2))
            }
        }
    }
}

/// A table row whose cells start at their least widths; the width left over is shared equally by the cells not yet at
/// their most. A table whose number columns are fixed gives the room to its name (up to a limit) and its bar, so a
/// wide window lengthens the bars instead of opening one gap after the names; and no cell is offered less than its
/// least (an HStack hands out equal shares first, so a cell with a large least width could push the row past its
/// edge). The header and every row take the same columns, so they line up.
struct SpreadRow: Layout {
    let cols: [(min: CGFloat, max: CGFloat)]
    let spacing: CGFloat = 16

    func widths(_ total: CGFloat) -> [CGFloat] {
        var w = cols.map(\.min)
        var spare = total - least
        var open = cols.indices.filter { w[$0] < cols[$0].max }
        while spare > 0.5, !open.isEmpty {
            let share = spare / CGFloat(open.count)
            for i in open { let add = min(share, cols[i].max - w[i]); w[i] += add; spare -= add }
            open = open.filter { w[$0] < cols[$0].max }
        }
        return w
    }

    var least: CGFloat { cols.map(\.min).reduce(0, +) + spacing * CGFloat(max(0, cols.count - 1)) }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let total = max(least, proposal.width.flatMap { $0.isFinite ? $0 : nil } ?? least)
        let h = zip(subviews, widths(total)).map { $0.sizeThatFits(ProposedViewSize(width: $1, height: nil)).height }.max() ?? 0
        return CGSize(width: total, height: h)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX
        for (s, w) in zip(subviews, widths(bounds.width)) {
            s.place(at: CGPoint(x: x, y: bounds.midY), anchor: .leading, proposal: ProposedViewSize(width: w, height: nil))
            x += w + spacing
        }
    }
}

/// The daily-use chart: each day's tokens as one bar, split by the kind of work, by the account or by the source
/// (the switch in its corner, kept between launches), with each part's share under the title and a sentence under the
/// chart.
struct UsageDayChart: View {
    let days: [UsageDay]
    let all: DayUse
    let range: UsageRange
    @State private var hover: String?
    /// The width the bars share, without the numbers on the left; 0 until the chart is laid out.
    @State private var plotWidth: CGFloat = 0

    var body: some View {
        let store = UsageStore.shared
        let split = store.split
        let total = days.reduce(0) { $0 + $1.total }
        let shown = days.filter { !$0.isFuture }
        let parts = DayPart.parts(split, days)
        let title = Text(L("每天用在哪")).font(T.section)
            .help(L("用在哪：一段对话的用量算给它之后第一次改到的文件类别；改完最后一个文件之后的算「没改文件」。用命令生成的文件看不到，只认编辑工具写的。"))
        let splitPicker = Picker(L("每天的柱子怎么分"), selection: Binding(get: { split }, set: { store.split = $0 })) {
            ForEach(DaySplit.allCases) { Text($0.title).tag($0) }
        }
            .pickerStyle(.segmented).labelsHidden().fixedSize()
        let numbers = Button { withAnimation(.smooth) { store.showTable.toggle() } } label: { Text(store.showTable ? L("收起数字") : L("按天看数字")).roomy(5, 4) }
            .buttonStyle(.link).font(T.small)
        return VStack(alignment: .leading, spacing: 12) {
            // The switch beside the title; under it when the column is too narrow for both.
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 12) { title; Spacer(minLength: 12); splitPicker; numbers }
                VStack(alignment: .leading, spacing: 8) { HStack(spacing: 12) { title; Spacer(minLength: 12); numbers }; splitPicker }
            }
            // Legend with each part's share: identity is never colour alone.
            FlowRow(spacing: 14) {
                ForEach(parts) { p in
                    HStack(spacing: 5) {
                        RoundedRectangle(cornerRadius: 2).fill(p.color).frame(width: 10, height: 10)
                        Text(p.title).font(T.small)
                        Text(pct(days.reduce(0) { $0 + p.value($1) }, total)).font(T.num(12, .medium)).foregroundStyle(.secondary)
                    }
                    .help(p.hint ?? "")
                }
            }
            // The day's key is the bar's place (labels repeat once `.all` spans a year); the label is only what is shown.
            let every = labelEvery
            let today = days.firstIndex(where: \.isToday) ?? days.count - 1
            let named = Dictionary(uniqueKeysWithValues: days.enumerated().filter { ($0.offset - today) % every == 0 }.map { ($0.element.key, $0.element) })
            // A day or two (Today, Yesterday) would make each bar half the chart wide: a narrow bar of its own width instead.
            let barW: MarkDimension = days.count <= 3 ? .fixed(36) : .ratio(0.55)
            let series = split.series
            Chart {
                ForEach(days) { d in
                    ForEach(parts) { p in
                        BarMark(x: .value(L("日期"), d.key), y: .value("token", p.value(d)), width: barW)
                            .foregroundStyle(by: .value(series, p.title))
                            .opacity(hover == nil || hover == d.key ? 1 : 0.35)
                    }
                }
                if let h = hover, let d = days.first(where: { $0.key == h }) {
                    RuleMark(x: .value(L("日期"), h)).foregroundStyle(.clear)
                        .annotation(position: .top, overflowResolution: .init(x: .fit(to: .chart), y: .disabled)) { DayTip(d: d, parts: parts) }
                }
            }
            .chartForegroundStyleScale(domain: parts.map(\.title), range: parts.map(\.color))
            .chartXScale(domain: days.map(\.key))
            .chartXSelection(value: $hover)
            .chartLegend(.hidden)
            .chartXAxis {
                // On an axis of names the system writes a label for every bar, whatever `values` holds: which days get
                // one is decided in here. Not `centered`: that centres a label between two labelled days, days away
                // from its own bar.
                AxisMarks(values: days.map(\.key)) { v in
                    if let d = v.as(String.self).flatMap({ named[$0] }) {
                        // When bars are narrower than dates the last date ends at the chart's edge instead of being
                        // centred under its bar, or the edge cuts it in half.
                        AxisValueLabel(anchor: every > 1 && d.key == days.last?.key ? .topTrailing : .top, horizontalSpacing: 0) {
                            Text(d.label).multilineTextAlignment(.center).font(.system(size: 10, weight: d.isToday ? .bold : .regular))
                                .foregroundStyle(d.isFuture ? Color.faint : Color.primary.opacity(0.72))   // not `.secondary`: in here that is a step below the axis's own grey, too faint to read
                        }
                    }
                }
            }
            .chartPlotStyle { $0.onGeometryChange(for: CGFloat.self) { $0.size.width } action: { plotWidth = $0 } }
            .chartYAxis {
                AxisMarks(position: .leading, values: .automatic(desiredCount: 4)) { v in
                    AxisGridLine().foregroundStyle(.quaternary)
                    AxisValueLabel { if let n = v.as(Int.self) { Text(axisTok(n)).font(.system(size: 10)).foregroundStyle(Color.faint) } }
                }
            }
            .frame(height: 230)
            .id("\(range)|\(split)")   // a new range or split is a new chart: no cross-fade between two sets of bars
            Text(summary(split))
                .font(T.small).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            if store.showTable { DayTable(days: shown, parts: parts) }
        }
        .padding(UsageBoard.inset).glassCard()   // on glass, so the window's light lines stay behind the numbers
    }

    /// Every how many days a date is written under the bars, counted from today: every day while the dates have room
    /// between them, else as many days apart as they need, and past a month about twelve dates in all.
    private var labelEvery: Int {
        let n = days.count
        let few = n > 31 ? Int((Double(n) / 12).rounded(.up)) : 1
        guard plotWidth > 0, let longest = days.map(\.label).max(by: { $0.count < $1.count }) else { return few }
        let date = (longest as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: 10, weight: .bold)]).width
        let bar = plotWidth / CGFloat(n)
        if bar >= date + 6 { return few }
        // The last date ends at the chart's edge, not centred under its bar, so it reaches up to half a date further left.
        return max(few, Int(((date * 1.5 + 6) / bar).rounded(.up)))
    }

    /// The sentence under the chart: each kind's share (and Codex's, which has no kinds), each account's (and why some
    /// have none), or each source's, then the busiest day.
    func summary(_ split: DaySplit) -> String {
        let t = days.reduce(0) { $0 + $1.total }
        guard t > 0 else { return L("\(range.title)还没有用量。") }
        let peak = days.filter { !$0.isFuture }.max { $0.total < $1.total }
        var s: String
        if split == .account {
            let accounts = DayPart.accounts(days)
            let each = accounts.map { p in "\(p.title) \(pct(days.reduce(0) { $0 + p.value($1) }, t))" }.joined(separator: L("，"))
            s = L("\(range.title)按账号分：\(each)。")
            if let h = accounts.first(where: { $0.id == DayPart.unknown })?.hint { s += " " + h }
        } else if split == .source {
            let each = DayPart.sources(days).map { p in "\(p.title) \(pct(days.reduce(0) { $0 + p.value($1) }, t))" }.joined(separator: L("，"))
            s = L("\(range.title)按来源分：\(each)。")
        } else {
            let p = { (c: UsageCat) in pct(all.cat[c.rawValue].total, t) }
            s = L("\(range.title) \(p(.code)) 落在产品代码上，\(p(.docs)) 落在文档与记录，\(p(.rules)) 在规则与配置，\(p(.temp)) 在临时文件，\(p(.none)) 是讨论和调研、之后没有再改文件。")
            let codex = days.reduce(0) { $0 + $1.codex.t.total }
            if codex > 0 { s += L(" Codex 占 \(pct(codex, t))，它的记录里不写改了哪类文件，不分类。") }
        }
        if range != .today, range != .yesterday, let d = peak, d.total > 0 { s += L(" 用得最多的一天是\(d.longLabel)，\(tokText(d.total))。") }
        return s
    }
}

struct DayTip: View {
    let d: UsageDay
    let parts: [DayPart]
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(d.longLabel + " · " + tokText(d.total)).font(T.label)
            ForEach(parts.reversed()) { p in
                let v = p.value(d)
                if v > 0 {
                    HStack(spacing: 6) {
                        RoundedRectangle(cornerRadius: 2).fill(p.color).frame(width: 8, height: 8)
                        Text(p.title).font(T.meta)
                        Spacer(minLength: 12)
                        Text(tokText(v)).font(T.num(11, .medium))
                    }
                }
            }
            Text(verbatim: L("\(d.replies) 条回复")).font(T.meta).foregroundStyle(.secondary)
        }
        .padding(10)
        .frame(width: 190)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 8))
    }
}

/// The chart's numbers as a table, for reading exact values and for anyone who cannot tell the colours apart.
struct DayTable: View {
    let days: [UsageDay]
    let parts: [DayPart]
    var body: some View {
        // The columns share the card's whole width, so the table ends where the chart above it does.
        Grid(alignment: .trailing, horizontalSpacing: 16, verticalSpacing: 4) {
            GridRow(alignment: .bottom) {
                head(L("日期"), .leading)
                head(L("合计"))
                ForEach(parts) { head($0.title) }
                head(L("回复"))
            }
            .font(T.label).foregroundStyle(.secondary)
            Divider()
            ForEach(days.reversed()) { d in
                GridRow {
                    cell(Text(d.longLabel).font(T.small), .leading)
                    cell(Text(tokText(d.total)).font(T.num(12, .medium)))
                    ForEach(parts) { p in cell(Text(tokText(p.value(d))).font(T.num(12, .regular)).foregroundStyle(.secondary)) }
                    cell(Text(verbatim: String(d.replies)).font(T.num(12, .regular)).foregroundStyle(.secondary))
                }
                Divider().opacity(0.6)
            }
        }
        .padding(.horizontal, 10)
    }

    /// A column's name; a long one goes on to a second line when the columns are narrow.
    private func head(_ s: String, _ side: Alignment = .trailing) -> some View {
        Text(s).multilineTextAlignment(side == .leading ? .leading : .trailing).frame(maxWidth: .infinity, alignment: side)
    }
    private func cell(_ t: Text, _ side: Alignment = .trailing) -> some View {
        t.lineLimit(1).fixedSize().frame(maxWidth: .infinity, alignment: side)
    }
}

struct UsageRowButton<Label: View>: View {
    let enabled: Bool
    let action: () -> Void
    @ViewBuilder let label: () -> Label
    @State private var hovering = false
    var body: some View {
        Button(action: action) {
            label().padding(.horizontal, 10).padding(.vertical, 8).contentShape(Rectangle())
                .background(hovering && enabled ? Color.tileHover : .clear, in: RoundedRectangle(cornerRadius: 6))
        }
        .buttonStyle(.plain)
        .allowsHitTesting(enabled)       // rows with nowhere to go stay full strength, they just do not react
        .hovering { hovering = $0 }
    }
}
