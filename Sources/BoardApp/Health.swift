import Foundation
import AppKit

// The board's own record of how it is doing, so whether it stays well over a long run is read from numbers, not from memory: one line a
// minute (CPU, memory, the longest the window could not react and whether that came right after a page switch or what
// the main thread was doing then, whether it was in view, how many AIs were busy), one
// when it starts and one when it quits, and one each time it lets go of memory. A start without a quit before it means
// the last run did not end by itself.
// Only the installed app writes; nothing leaves this Mac. `bin/board-health` reads it back in plain words.

@MainActor final class Health {
    static let shared = Health()
    static let dir = Paths.data + "/health"
    /// Lines are written in order, off the main thread: the record must not be one of the things that hold it up.
    private static let io = DispatchQueue(label: "board.health", qos: .utility)

    private var minute: Timer?
    private var probe: DispatchSourceTimer?
    private var term: DispatchSourceSignal?
    private var cpu = 0.0, clock: UInt64 = 0
    /// Whether anybody used the board in this minute: it was the app in front, or the pointer was over one of its windows.
    /// Looked at every two seconds. Using it costs CPU that leaving it open beside other work does not, and the
    /// 5 % line is about leaving it open.
    private var used = false
    /// Looked at every two seconds as well, so a minute is not judged by its last instant: how many looks there were,
    /// at how many a window could be seen, and the most memory at any of them. (Judged at its last instant, a minute in
    /// view for 55 seconds and covered at the full minute would count as 「not visible」, and a two-second memory peak at
    /// launch would never show in a record written once a minute.)
    private var looks = 0, seenLooks = 0, peak = 0
    nonisolated(unsafe) private var longest = 0.0, waiting = false
    /// How late the two-second look itself came, at worst, in this minute. It runs off the main thread, so when it is
    /// late too the whole program was not given time (the Mac was asleep or busy, or the system held a hidden app
    /// back), and a long 「not responding」 in the same minute is not the board being stuck. Without this, such minutes (long, the
    /// window hidden, almost no CPU) cannot be told apart from a stuck board.
    nonisolated(unsafe) private var held = 0.0, lastLook: UInt64 = 0
    private let lock = NSLock()
    /// A late look is put down to opening a page when, within the second before it was sent or while it
    /// waited, the page changed, a conversation was opened or closed in the details, a project's tab or the usage
    /// page's range or view changed, or the main window came into view: drawing the new page is what held the main
    /// thread then, and that is judged by the line for opening a page (1 s), not as the board being stuck.
    nonisolated(unsafe) private var pageAt: UInt64 = 0
    private var pages = 0, opened = 0, pageWasSeen = false
    nonisolated(unsafe) private var longestPage = 0.0, longestOther = 0.0
    /// For the longest late look not put down to a page: the share of the wait the main thread spent running (near 1:
    /// the board was busy with its own work on it), the share of the looks taken while it waited that found it ready to
    /// run but not running (the Mac did not give it time), and the machine's load per processor.
    nonisolated(unsafe) private var otherCPU = 0.0, otherReady = 0.0, otherLoad = 0.0
    /// The look now waiting, and what the checks every 50 ms found the main thread doing meanwhile.
    nonisolated(unsafe) private var pending: UInt64 = 0, ready = 0, blocked = 0

    /// Whether this copy keeps the record: the installed app does.
    private let writes = LoginItem.isInstalledBundle

    func start() {
        guard minute == nil, writes else { return }
        try? FileManager.default.createDirectory(atPath: Self.dir, withIntermediateDirectories: true)
        // Thirty days are kept. Only files this record wrote itself (YYYY-MM-DD.jsonl) are ever removed.
        let oldest = UsageScanner.dayKey(Date().timeIntervalSince1970 - 30 * 86400) + ".jsonl"
        for f in ((try? FileManager.default.contentsOfDirectory(atPath: Self.dir)) ?? []) where f.range(of: #"^\d{4}-\d{2}-\d{2}\.jsonl$"#, options: .regularExpression) != nil && f < oldest {
            try? FileManager.default.removeItem(atPath: Self.dir + "/" + f)
        }
        var first: [String: Any] = ["kind": "start", "pid": Int(getpid())]
        if let last = Self.lastLine(), last["kind"] as? String != "quit", let at = last["at"] as? Double {
            first["unclean"] = true
            first["rebooted"] = at < Date().timeIntervalSince1970 - ProcessInfo.processInfo.systemUptime - 5
        }
        write(first)
        Self.mainPort = pthread_mach_thread_np(pthread_self())
        (cpu, clock) = (Self.cpuSeconds(), DispatchTime.now().uptimeNanoseconds)
        let every = 60.0
        minute = Timer.scheduledTimer(withTimeInterval: every, repeats: true) { _ in MainActor.assumeIsolated { Health.shared.note() } }
        minute?.tolerance = every / 20

        // Every two seconds: how long until the main thread gets round to a small job.
        let p = DispatchSource.makeTimerSource(queue: .global(qos: .userInitiated))
        p.schedule(deadline: .now() + 2, repeating: 2, leeway: .milliseconds(200))
        p.setEventHandler { [self] in
            let at = DispatchTime.now().uptimeNanoseconds
            lock.lock()
            if lastLook != 0 { held = max(held, Double(at - lastLook) / 1e9 - 2) }
            lastLook = at
            let busy = waiting; waiting = true; lock.unlock()
            guard !busy else { return }
            let c0 = Self.mainCPU(), t = DispatchTime.now().uptimeNanoseconds
            lock.lock(); (pending, ready, blocked) = (t, 0, 0); lock.unlock()
            watchMain(t)
            DispatchQueue.main.async { [self] in
                let late = Double(DispatchTime.now().uptimeNanoseconds - t) / 1e9, ran = Self.mainCPU() - c0
                lock.lock()
                longest = max(longest, late)
                if pageAt != 0, pageAt + 1_000_000_000 >= t { longestPage = max(longestPage, late) }
                else if late > longestOther {
                    longestOther = late
                    otherCPU = late > 0 ? min(1, max(0, ran / late)) : 0
                    otherReady = ready + blocked > 0 ? Double(ready) / Double(ready + blocked) : 0
                    otherLoad = Self.loadPerProcessor()
                }
                pending = 0; waiting = false; lock.unlock()
                MainActor.assumeIsolated {
                    looks += 1
                    if AppModel.shared.gate.seen { seenLooks += 1 }
                    if Self.inUse { used = true }
                    peak = max(peak, Self.megabytes())
                }
            }
        }
        p.resume(); probe = p

        pageWasSeen = RefreshGate.pageSeen
        watchPages()
        // Sent on the main thread as it happens (no queue given), before the window that came into view is drawn.
        NotificationCenter.default.addObserver(forName: NSWindow.didChangeOcclusionStateNotification, object: nil, queue: nil) { _ in
            MainActor.assumeIsolated { Health.shared.windowsMoved() }
        }

        NotificationCenter.default.addObserver(forName: NSApplication.willTerminateNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { Health.shared.write(["kind": "quit"], wait: true) }
        }
        // Being asked to stop (SIGTERM, as an installer sends) ends the app the same way 「Quit」 does.
        signal(SIGTERM, SIG_IGN)
        let s = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .main)
        s.setEventHandler { NSApp.terminate(nil) }
        s.resume(); term = s
    }

    private func note() {
        let c = Self.cpuSeconds(), t = DispatchTime.now().uptimeNanoseconds
        lock.lock()
        let freeze = longest, late = max(0, held), onPage = longestPage, other = longestOther
        let why = (cpu: otherCPU, ready: otherReady, load: otherLoad)
        (longest, held, longestPage, longestOther) = (0, 0, 0, 0)
        lock.unlock()
        let mb = Self.megabytes()
        let ms = { (x: Double) in round(x * 1000) / 1000 }, pc = { (x: Double) in round(x * 100) / 100 }
        // In view for the minute when it was at half of the looks or more; with no look yet, what it is right now.
        let seen = looks == 0 ? AppModel.shared.gate.seen : seenLooks * 2 >= looks
        var line: [String: Any] = ["kind": "minute", "cpu": round((c - cpu) / (Double(t - clock) / 1e9) * 1000) / 10, "mb": mb, "mb_peak": max(mb, peak), "freeze": ms(freeze), "held": ms(late),
               "seen": seen, "busy": AppModel.shared.busySessions.count, "used": used,
               "pages": pages, "opened": opened, "freeze_page": ms(onPage), "freeze_other": ms(other)]
        if other > 0.1 { line["other_main_cpu"] = pc(why.cpu); line["other_ready"] = pc(why.ready); line["other_load"] = pc(why.load) }
        write(line)
        (cpu, clock, used, looks, seenLooks, peak, pages, opened) = (c, t, false, 0, 0, 0, 0, 0)
    }

    /// Watches what decides which page is drawn; each change marks the time. Changes closer together than 0.3 s are one
    /// (closing the details on a page switch is part of the switch).
    private func watchPages() {
        withObservationTracking {
            let m = AppModel.shared, u = UsageStore.shared
            _ = (m.page, m.selectedSession, ArchStore.shared.tab, u.range, u.look, u.allSessions)
        } onChange: { [self] in
            let now = DispatchTime.now().uptimeNanoseconds
            lock.lock(); let apart = pageAt == 0 || now - pageAt > 300_000_000; pageAt = now; lock.unlock()
            DispatchQueue.main.async {
                MainActor.assumeIsolated { if apart { Health.shared.pages += 1 }; Health.shared.watchPages() }
            }
        }
    }

    /// The main window came into view: everything on it is drawn again.
    private func windowsMoved() {
        let seen = RefreshGate.pageSeen
        if seen, !pageWasSeen {
            lock.lock(); pageAt = DispatchTime.now().uptimeNanoseconds; lock.unlock()
            opened += 1
        }
        pageWasSeen = seen
    }

    /// While a look waits for the main thread, every 50 ms: is the main thread ready to run (or running), or waiting
    /// for something (the disk, a lock, another thread)? Stops as soon as the look gets its turn.
    nonisolated private func watchMain(_ t: UInt64) {
        DispatchQueue.global(qos: .userInitiated).asyncAfter(deadline: .now() + 0.05) { [self] in
            lock.lock(); let still = pending == t; lock.unlock()
            guard still else { return }
            let r = Self.mainThread()?.run_state == TH_STATE_RUNNING
            lock.lock(); if pending == t { if r { ready += 1 } else { blocked += 1 } }; lock.unlock()
            watchMain(t)
        }
    }

    /// The main thread, written down by `start` (which runs on it).
    nonisolated(unsafe) private static var mainPort: mach_port_t = 0

    nonisolated private static func mainThread() -> thread_basic_info? {
        guard mainPort != 0 else { return nil }
        var info = thread_basic_info(), n = mach_msg_type_number_t(MemoryLayout<thread_basic_info>.size / MemoryLayout<natural_t>.size)
        let ok = withUnsafeMutablePointer(to: &info) { p in
            p.withMemoryRebound(to: integer_t.self, capacity: Int(n)) { thread_info(mainPort, thread_flavor_t(THREAD_BASIC_INFO), $0, &n) }
        }
        return ok == KERN_SUCCESS ? info : nil
    }

    /// CPU seconds the main thread has used so far.
    nonisolated private static func mainCPU() -> Double {
        guard let i = mainThread() else { return 0 }
        return Double(i.user_time.seconds + i.system_time.seconds) + Double(i.user_time.microseconds + i.system_time.microseconds) / 1e6
    }

    /// The last minute's load average over the processors in use: 1 means every one of them had work queued.
    nonisolated private static func loadPerProcessor() -> Double {
        var l = [0.0]
        return getloadavg(&l, 1) == 1 ? l[0] / Double(max(1, ProcessInfo.processInfo.activeProcessorCount)) : 0
    }

    private static var inUse: Bool {
        guard let app = NSApp else { return false }
        if app.isActive { return true }
        // The pointer over one of the board's windows, and that window not covered by another app's.
        let at = NSEvent.mouseLocation
        return app.windows.contains { $0.isVisible && $0.frame.height > 60 && $0.occlusionState.contains(.visible) && $0.frame.contains(at) }
    }

    /// The board let go of memory (`AppModel.letGo`): why (「hidden」: no window showed the page for ten minutes;
    /// 「pressure」: the system is short of memory), and the memory figure before and after.
    func trimmed(why: String, before: Int) {
        guard minute != nil else { return }
        write(["kind": "trim", "why": why, "mb_before": before, "mb_after": Self.megabytes()])
    }

    static var memoryNow: Int { megabytes() }

    /// `wait` for the last line before the app goes: it has to be on disk by then.
    private func write(_ o: [String: Any], wait: Bool = false) {
        let now = Date()
        var line = o; line["at"] = round(now.timeIntervalSince1970 * 10) / 10
        guard var d = try? JSONSerialization.data(withJSONObject: line, options: [.sortedKeys]) else { return }
        d.append(0x0a)
        let f = Self.dir + "/" + UsageScanner.dayKey(now.timeIntervalSince1970) + ".jsonl"
        let put = { [d] in
            if !FileManager.default.fileExists(atPath: f) { FileManager.default.createFile(atPath: f, contents: nil) }
            if let h = FileHandle(forWritingAtPath: f) { h.seekToEndOfFile(); h.write(d); try? h.close() }
        }
        if wait { Self.io.sync(execute: put) } else { Self.io.async(execute: put) }
    }

    private static func lastLine() -> [String: Any]? {
        guard let f = ((try? FileManager.default.contentsOfDirectory(atPath: dir)) ?? []).filter({ $0.hasSuffix(".jsonl") }).max(),
              let d = FileManager.default.contents(atPath: dir + "/" + f),
              let l = String(decoding: d.suffix(2000), as: UTF8.self).split(separator: "\n").last else { return nil }
        return try? JSONSerialization.jsonObject(with: Data(l.utf8)) as? [String: Any]
    }

    private static func cpuSeconds() -> Double {
        var u = rusage(); getrusage(RUSAGE_SELF, &u)
        return Double(u.ru_utime.tv_sec + u.ru_stime.tv_sec) + Double(u.ru_utime.tv_usec + u.ru_stime.tv_usec) / 1e6
    }

    /// The memory figure Activity Monitor shows.
    private static func megabytes() -> Int {
        var v = task_vm_info_data_t(), n = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
        let ok = withUnsafeMutablePointer(to: &v) { p in p.withMemoryRebound(to: integer_t.self, capacity: Int(n)) { task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &n) } }
        return ok == KERN_SUCCESS ? Int(v.phys_footprint / 1_048_576) : 0
    }
}
