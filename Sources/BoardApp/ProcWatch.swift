import Darwin
import Foundation
import Observation

// MARK: - What each conversation has running, and the Mac as a whole
//
// Every ten seconds: the Mac's CPU and memory the way Activity Monitor counts them, and for each conversation the
// processes under it. A process belongs to a conversation when the conversation's own process is among its parents.
// When several conversations run in one process, what runs under it cannot be told apart, and the page says so
// instead of guessing. The board never stops anything by itself: 「Stop it」 opens a sheet that lists what would end,
// and only the user's yes there sends the signal.

/// One process as the kernel lists it. Its name only: arguments can carry anything, and the page shows none.
struct ProcRow: Equatable {
    let pid: Int32, ppid: Int32, name: String
    /// When it started, in microseconds: a process number given to a new process is not the one seen before.
    let start: UInt64
    /// User and system time so far, in nanoseconds; nil when the system does not tell (another user's process).
    let cpuNs: UInt64?
    /// The 「Memory」 column of Activity Monitor (physical footprint), in bytes.
    let memory: UInt64
}

enum ProcTable {
    /// CPU times come in Mach ticks on Apple silicon; this turns them into nanoseconds.
    private static let nsPerTick: Double = {
        var t = mach_timebase_info()
        mach_timebase_info(&t)
        return Double(t.numer) / Double(max(1, t.denom))
    }()

    static func read() -> [ProcRow] {
        let n = proc_listallpids(nil, 0)
        guard n > 0 else { return [] }
        var pids = [Int32](repeating: 0, count: Int(n) + 64)
        let got = pids.withUnsafeMutableBufferPointer { proc_listallpids($0.baseAddress, Int32($0.count * MemoryLayout<Int32>.size)) }
        return pids.prefix(max(0, Int(got))).compactMap { $0 > 0 ? row($0) : nil }
    }

    static func row(_ pid: Int32) -> ProcRow? {
        var b = proc_bsdinfo()
        let size = Int32(MemoryLayout<proc_bsdinfo>.size)
        guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &b, size) == size else { return nil }
        var name = text(b.pbi_name)
        if name.isEmpty { name = text(b.pbi_comm) }
        var ru = rusage_info_v2()
        let ok = withUnsafeMutablePointer(to: &ru) { p in
            p.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(pid, RUSAGE_INFO_V2, $0) }
        } == 0
        return ProcRow(pid: pid, ppid: Int32(bitPattern: b.pbi_ppid), name: name,
                       start: UInt64(b.pbi_start_tvsec) &* 1_000_000 &+ UInt64(b.pbi_start_tvusec),
                       cpuNs: ok ? UInt64(Double(ru.ri_user_time &+ ru.ri_system_time) * nsPerTick) : nil,
                       memory: ok ? ru.ri_phys_footprint : 0)
    }

    private static func text<T>(_ t: T) -> String {
        withUnsafeBytes(of: t) { raw in String(decoding: raw.prefix { $0 != 0 }, as: UTF8.self) }
    }
}

/// The whole Mac, counted the way Activity Monitor counts it.
enum MacUse {
    /// The four tick counters (user, system, idle, nice). They are 32-bit and wrap, so only differences mean anything.
    struct Ticks: Equatable { let user: UInt32, system: UInt32, idle: UInt32, nice: UInt32 }
    private static let host = mach_host_self()

    static func ticks() -> Ticks? {
        var info = host_cpu_load_info()
        var count = mach_msg_type_number_t(MemoryLayout<host_cpu_load_info_data_t>.size / MemoryLayout<integer_t>.size)
        let kr = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { host_statistics(host, HOST_CPU_LOAD_INFO, $0, &count) }
        }
        guard kr == KERN_SUCCESS else { return nil }
        let t = info.cpu_ticks
        return Ticks(user: t.0, system: t.1, idle: t.2, nice: t.3)
    }

    /// Share of all cores busy between two looks, 0…1.
    static func busy(from a: Ticks, to b: Ticks) -> Double? {
        let work = UInt64(b.user &- a.user) + UInt64(b.system &- a.system) + UInt64(b.nice &- a.nice)
        let all = work + UInt64(b.idle &- a.idle)
        return all > 0 ? Double(work) / Double(all) : nil
    }

    /// The page counts the memory figure is made of, and the page size in bytes.
    struct Pages: Equatable { let anon: UInt64, purgeable: UInt64, wired: UInt64, compressed: UInt64, size: UInt64 }

    static func pages() -> Pages? {
        var vm = vm_statistics64()
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64_data_t>.size / MemoryLayout<integer_t>.size)
        let kr = withUnsafeMutablePointer(to: &vm) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { host_statistics64(host, HOST_VM_INFO64, $0, &count) }
        }
        var page: vm_size_t = 0
        guard kr == KERN_SUCCESS, host_page_size(host, &page) == KERN_SUCCESS else { return nil }
        return Pages(anon: UInt64(vm.internal_page_count), purgeable: UInt64(vm.purgeable_count), wired: UInt64(vm.wire_count),
                     compressed: UInt64(vm.compressor_page_count), size: UInt64(page))
    }

    /// 「Memory Used」 in Activity Monitor: app memory (anonymous pages less purgeable ones) + wired + compressed.
    static func used(_ p: Pages) -> UInt64 { (p.anon - min(p.anon, p.purgeable) + p.wired + p.compressed) * p.size }

    static func memory() -> (used: UInt64, total: UInt64)? {
        pages().map { (used($0), ProcessInfo.processInfo.physicalMemory) }
    }
}

enum ProcOwner {
    enum Kind: Equatable {
        case own
        /// Runs in one process with these other conversations: what is under it cannot be told apart.
        case shared([String])
        /// The board has no process number for it, or that process is gone.
        case unseen
    }
    struct Owned: Equatable {
        let kind: Kind
        /// The processes under the conversation's own one, not counting it.
        let rows: [ProcRow]
    }
    static let shells: Set<String> = ["zsh", "bash", "sh", "dash", "fish"]  // not UI text: process names

    /// Which processes are under each conversation. `sessions`: its id and its own process number, 0 when unknown.
    /// A process under another conversation's own process belongs to that one, so a conversation started from a
    /// command of another is counted once, as itself.
    static func split(_ rows: [ProcRow], sessions: [(id: String, pid: Int32)]) -> [String: Owned] {
        let alive = Set(rows.map(\.pid))
        var kids: [Int32: [ProcRow]] = [:]
        for r in rows where r.pid != r.ppid { kids[r.ppid, default: []].append(r) }
        let users = Dictionary(grouping: sessions.filter { $0.pid > 0 }, by: \.pid)
        var out: [String: Owned] = [:]
        for s in sessions {
            guard s.pid > 0, alive.contains(s.pid) else { out[s.id] = Owned(kind: .unseen, rows: []); continue }
            var found: [ProcRow] = [], seen: Set<Int32> = [s.pid], stack = [s.pid]
            while let p = stack.popLast() {
                for k in kids[p] ?? [] where users[k.pid] == nil && seen.insert(k.pid).inserted {
                    found.append(k); stack.append(k.pid)
                }
            }
            let others = (users[s.pid] ?? []).map(\.id).filter { $0 != s.id }.sorted()
            out[s.id] = Owned(kind: others.isEmpty ? .own : .shared(others), rows: found.sorted { $0.pid < $1.pid })
        }
        return out
    }

    /// What 「Stop it」 ends: the commands the AI ran (shells right under the conversation's own process) and all
    /// that runs under them, deepest first. The conversation itself and the tools it keeps running (its other direct
    /// children) stay. Nothing for a conversation shared with others: its processes cannot be told apart.
    static func stopTargets(_ o: Owned, pid: Int32) -> [ProcRow] {
        guard o.kind == .own else { return [] }
        var kids: [Int32: [ProcRow]] = [:]
        for r in o.rows { kids[r.ppid, default: []].append(r) }
        var order: [ProcRow] = [], stack = o.rows.filter { $0.ppid == pid && shells.contains($0.name.lowercased()) }
        var seen = Set(stack.map(\.pid))
        while let r = stack.popLast() {
            order.append(r)
            for k in kids[r.pid] ?? [] where seen.insert(k.pid).inserted { stack.append(k) }
        }
        return order.reversed()
    }

    /// Ends each one that is still the process listed (same number, same start). Returns how many were sent the
    /// signal and how many had already gone.
    static func stop(_ targets: [ProcRow]) -> (stopped: Int, gone: Int) {
        var stopped = 0, gone = 0
        for t in targets {
            guard let now = ProcTable.row(t.pid), now.start == t.start else { gone += 1; continue }
            if kill(t.pid, SIGTERM) == 0 { stopped += 1 } else { gone += 1 }
        }
        return (stopped, gone)
    }
}

/// Processes of one name under a conversation, with what they are for.
struct ProcGroup: Identifiable, Equatable {
    let name: String
    var count = 0
    /// In cores: 1 = one core busy the whole time, as Activity Monitor's 100%.
    var cpu = 0.0
    var memory: UInt64 = 0
    /// A process the conversation keeps running right under itself that is not a command (its tools).
    let tool: Bool
    var id: String { name + (tool ? "/tool" : "") }  // not UI text: an identity
    var purpose: String { tool ? ProcPurpose.tool(name) : ProcPurpose.of(name) }
}

enum ProcPurpose {
    /// What a process is for, from its name. An unknown one is shown by its name alone.
    static func of(_ name: String) -> String {
        let n = name.lowercased()
        if ProcOwner.shells.contains(n) { return L("命令行") }
        if n.hasPrefix("python") || n == "pytest" { return L("Python 脚本") }
        switch n {
        case "swift-frontend", "swift-build", "swiftc", "swift", "clang", "clang++", "cc", "c++", "ld", "ld64", "xcodebuild",
             "rustc", "cargo", "go", "gcc", "make", "cmake", "ninja", "tsc", "esbuild":  // not UI text: process names
            return L("编译")
        case "node", "bun", "deno": return L("JavaScript 程序")  // not UI text: process names
        case "npm", "npx", "pnpm", "yarn": return L("装依赖或跑脚本")  // not UI text: process names
        case "git": return L("版本管理（git）")  // not UI text: process name
        case "rg", "grep", "ugrep", "find", "fd": return L("搜索文件")  // not UI text: process names
        case "sleep": return L("等一会儿")  // not UI text: process name
        case "tail", "head", "cat", "sed", "awk", "cut", "sort", "tee", "wc", "jq", "tr", "xargs": return L("处理文字")  // not UI text: process names
        case "curl", "wget": return L("下载")  // not UI text: process names
        case "ssh", "scp", "rsync": return L("连别的电脑")  // not UI text: process names
        case "chrome-headless-shell", "chromium", "google chrome", "google chrome helper": return L("没有窗口的浏览器（截图、网页测试）")  // not UI text: process names
        case "claude": return "Claude Code"  // not UI text: process name
        case "codex": return "Codex"  // not UI text: process name
        case "boardapp", "waylook": return L("WayLook 本身")  // not UI text: process names
        case "timeout": return L("限时运行")  // not UI text: process name
        case "ps", "pgrep", "lsof", "top": return L("查看进程")  // not UI text: process names
        default: return name
        }
    }
    static func tool(_ name: String) -> String { L("它一直开着的工具（\(of(name))）") }
}

enum ProcAlarm {
    /// Above 60 and up by 25 in five minutes, or above 150 at any time. Off again under 40, so it does not flap.
    /// A conversation normally has its tool servers and a few commands, far fewer.
    static let floor = 60, rise = 25, ceiling = 150, clear = 40
    static let window: TimeInterval = 300

    /// `counts`: its process count at each look, oldest first; the last one is now.
    static func on(_ counts: [(at: Date, n: Int)], now: Date, was: Bool) -> Bool {
        guard let cur = counts.last?.n else { return false }
        if was { return cur >= clear }
        if cur >= ceiling { return true }
        let low = counts.filter { now.timeIntervalSince($0.at) <= window }.map(\.n).min() ?? cur
        return cur >= floor && cur - low >= rise
    }
    /// How many more there are than the fewest in the last five minutes.
    static func grew(_ counts: [(at: Date, n: Int)], now: Date) -> Int {
        guard let cur = counts.last?.n else { return 0 }
        return max(0, cur - (counts.filter { now.timeIntervalSince($0.at) <= window }.map(\.n).min() ?? cur))
    }
}

@Observable final class ProcWatch {
    static let shared = ProcWatch()
    struct Mac: Equatable {
        /// All cores, 0…1; nil until two looks have been made.
        let cpu: Double?
        let used: UInt64, total: UInt64
        /// What the AI conversations' processes take of it: cores and bytes.
        let aiCpu: Double, aiMemory: UInt64, aiCount: Int
    }
    struct Use: Equatable {
        let owned: ProcOwner.Owned
        let pid: Int32
        let cpu: Double
        let memory: UInt64
        let groups: [ProcGroup]
        var count: Int { owned.rows.count }
    }
    struct Alarm: Equatable { let since: Date; let count: Int; let grew: Int }

    private(set) var mac: Mac?
    /// LiveSession.id → what runs under it.
    private(set) var use: [String: Use] = [:]
    private(set) var alarms: [String: Alarm] = [:]
    /// The system notification for a conversation that keeps starting processes: off until the user turns it on,
    /// like the board's other notifications. The warning on the page is always there.
    static let notifyKey = "notifyRunaway"
    var notifyOn = UserDefaults.standard.bool(forKey: ProcWatch.notifyKey)
    func setNotify(_ on: Bool) {
        notifyOn = on
        UserDefaults.standard.set(on, forKey: Self.notifyKey)
        if on { Notify.shared.ask() }
    }

    static let every: TimeInterval = 10
    @ObservationIgnored private var timer: DispatchSourceTimer?
    @ObservationIgnored private let queue = DispatchQueue(label: "ProcWatch", qos: .utility)
    // Kept on `queue` only.
    @ObservationIgnored private var lastTicks: MacUse.Ticks?
    @ObservationIgnored private var lastCpu: [Int32: (start: UInt64, ns: UInt64)] = [:]
    @ObservationIgnored private var lastAt: Date?
    @ObservationIgnored private var history: [String: [(at: Date, n: Int)]] = [:]
    @ObservationIgnored private var ringing: [String: Alarm] = [:]

    func start() {
        guard timer == nil else { return }
        let t = DispatchSource.makeTimerSource(queue: .main)
        t.schedule(deadline: .now() + 2, repeating: Self.every, leeway: .seconds(2))
        t.setEventHandler { [weak self] in self?.look() }
        t.resume()
        timer = t
    }

    private func look() {
        let ss = AppModel.shared.sessions.map { (id: $0.id, pid: $0.isCodex ? Int32(0) : $0.pid) }
        queue.async { [weak self] in
            guard let self else { return }
            let r = self.measure(rows: ProcTable.read(), ticks: MacUse.ticks(), memory: MacUse.memory(), sessions: ss, now: Date())
            DispatchQueue.main.async { self.publish(r) }
        }
    }

    private struct Result { let mac: Mac?; let use: [String: Use]; let alarms: [String: Alarm]; let rang: [String] }

    private func measure(rows: [ProcRow], ticks: MacUse.Ticks?, memory: (used: UInt64, total: UInt64)?, sessions: [(id: String, pid: Int32)], now: Date) -> Result {
        let wall = lastAt.map { now.timeIntervalSince($0) } ?? 0
        let owned = ProcOwner.split(rows, sessions: sessions)
        func cores(_ r: ProcRow) -> Double {
            guard wall > 0, let ns = r.cpuNs, let was = lastCpu[r.pid], was.start == r.start, ns >= was.ns else { return 0 }
            return Double(ns - was.ns) / (wall * 1e9)
        }
        var use: [String: Use] = [:], counted = Set<Int32>(), aiCpu = 0.0, aiMemory: UInt64 = 0
        let pidOf = Dictionary(sessions.map { ($0.id, $0.pid) }, uniquingKeysWith: { a, _ in a })
        for (id, o) in owned {
            let pid = pidOf[id] ?? 0
            var groups: [String: ProcGroup] = [:]
            var cpu = 0.0, mem: UInt64 = 0
            for r in o.rows {
                let tool = r.ppid == pid && !ProcOwner.shells.contains(r.name.lowercased())
                let key = r.name + (tool ? "/tool" : "")  // not UI text: an identity
                var g = groups[key] ?? ProcGroup(name: r.name, tool: tool)
                let c = cores(r)
                g.count += 1; g.cpu += c; g.memory += r.memory
                groups[key] = g
                cpu += c; mem += r.memory
                if counted.insert(r.pid).inserted { aiCpu += c; aiMemory += r.memory }
            }
            let list = groups.values.sorted { ($0.cpu, $0.memory, $0.count) > ($1.cpu, $1.memory, $1.count) }
            use[id] = Use(owned: o, pid: pid, cpu: cpu, memory: mem, groups: list)
        }
        var mac: Mac?
        if let memory {
            mac = Mac(cpu: lastTicks.flatMap { a in ticks.flatMap { MacUse.busy(from: a, to: $0) } },
                      used: memory.used, total: memory.total, aiCpu: aiCpu, aiMemory: aiMemory, aiCount: counted.count)
        }
        // The alarm, per conversation.
        var rang: [String] = []
        for (id, u) in use {
            var h = (history[id] ?? []).filter { now.timeIntervalSince($0.at) <= ProcAlarm.window + Self.every }
            h.append((now, u.kind == .own ? u.count : 0))
            history[id] = h
            let was = ringing[id] != nil
            if ProcAlarm.on(h, now: now, was: was) {
                let a = Alarm(since: ringing[id]?.since ?? now, count: u.count, grew: ProcAlarm.grew(h, now: now))
                if !was { rang.append(id) }
                ringing[id] = a
            } else { ringing[id] = nil }
        }
        for id in Array(history.keys) where use[id] == nil { history[id] = nil; ringing[id] = nil }
        lastTicks = ticks ?? lastTicks
        lastAt = now
        lastCpu = Dictionary(rows.compactMap { r in r.cpuNs.map { (r.pid, (r.start, $0)) } }, uniquingKeysWith: { a, _ in a })
        return Result(mac: mac, use: use, alarms: ringing, rang: rang)
    }

    private func publish(_ r: Result) {
        if r.mac != mac { mac = r.mac }
        if r.use != use { use = r.use }
        if r.alarms != alarms { alarms = r.alarms }
        for id in r.rang {
            guard let s = AppModel.shared.sessions.first(where: { $0.id == id }), let a = r.alarms[id] else { continue }
            if notifyOn { Notify.shared.runaway(s, alarm: a) }
        }
    }

    /// 「Stop it」, after the user's yes: looks again right now, so what ends is what runs under it at this moment,
    /// not what the last look saw.
    func stopCommands(of s: LiveSession) -> (stopped: Int, gone: Int) {
        let ss = AppModel.shared.sessions.map { (id: $0.id, pid: $0.isCodex ? Int32(0) : $0.pid) }
        guard let o = ProcOwner.split(ProcTable.read(), sessions: ss)[s.id] else { return (0, 0) }
        return ProcOwner.stop(ProcOwner.stopTargets(o, pid: s.pid))
    }

    /// The warning for a conversation's card, nil while it is not starting processes over and over.
    func alarmText(for s: LiveSession) -> String? {
        alarms[s.id].map { L("一直在开进程：现在 \(num($0.count)) 个，5 分钟里多了 \(num($0.grew)) 个") }
    }
}

extension ProcWatch.Use {
    var kind: ProcOwner.Kind { owned.kind }
}

/// 「12%」 for cores as Activity Monitor writes them (one core = 100%).
func coresText(_ c: Double) -> String { "\(Int((c * 100).rounded()))%" }
/// 「1.2 GB」, 「340 MB」, with the decimal mark of the page's language (「1,2 GB」 in French) like every other number;
/// in Chinese the Mac's own, as `num` does.
func bytesText(_ b: UInt64) -> String {
    Int64(clamping: b).formatted(.byteCount(style: .memory).locale(Lang.shared.locale))
}
