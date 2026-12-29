import Foundation

/// Runs an outside program (git, VS Code's own command) with a time limit. The board must stay usable
/// when one of them hangs: the limit ends the program together with everything it started, and the caller gets to say
/// what could not be read.
enum Command {
    enum Outcome {
        case done(code: Int32, out: Data)
        case late            // ran out of time and was ended
        case notStarted      // the program is missing or could not be launched

        /// What it printed when it ended well.
        var text: String? {
            if case .done(0, let out) = self { return String(data: out, encoding: .utf8) }
            return nil
        }

        /// For the user: what went wrong, after a colon.
        func trouble(_ what: String) -> String {
            switch self {
            case .late: return what + L("没有回应，先停掉了")
            case .notStarted: return what + L("没有跑起来")
            case .done(let code, _): return what + (code == 0 ? L("给的结果看不懂") : L("出错了（代码 \(code)）"))
            }
        }
    }

    /// A folder that came from someone else can carry git settings that name a program to run, and 「ls-files」,
    /// 「status」 and 「log」 run it; so does any git command that needs an object the folder does not have, as it goes
    /// online to fetch it with the programs those settings name. These turn off the settings with a fixed name, and the
    /// fetching; a content filter has whatever name the folder gave it, and is turned off where 「status」 is run
    /// (Uncommitted). Every program gets them, not only git: a shell or a tool may start git itself.
    /// Except the ones that open an app, by the name of the program: a VS Code or a Terminal started with them would
    /// hand them to its shells, and commits there would skip their hooks and could not reach a server.
    private static let openers: Set<String> = ["code", "open"]
    private static let quietGit = gitSettings([])

    /// The environment that gives git the settings above and `more` for one run, over the folder's own.
    /// GIT_OPTIONAL_LOCKS=0 keeps 「status」 from writing what it found back into the project's index.
    static func gitSettings(_ more: [(key: String, value: String)]) -> [String: String] {
        let all = [("core.fsmonitor", "false"), ("core.hooksPath", "/dev/null"), ("log.showSignature", "false")] + more
        var env = ["GIT_CONFIG_COUNT": String(all.count), "GIT_OPTIONAL_LOCKS": "0", "GIT_NO_LAZY_FETCH": "1", "GIT_ALLOW_PROTOCOL": "none"]
        for (i, s) in all.enumerated() { env["GIT_CONFIG_KEY_\(i)"] = s.0; env["GIT_CONFIG_VALUE_\(i)"] = s.1 }
        return env
    }

    /// Blocks the calling thread for at most `timeout` seconds, plus about 1 s to clean up (SIGTERM, then SIGKILL).
    /// Not for the main thread.
    /// `input`, when given, is what the program reads on its standard input; otherwise it reads nothing.
    static func run(_ exe: String, _ args: [String], cwd: String? = nil, env: [String: String] = [:], input: Data? = nil,
                    timeout: Double) -> Outcome {
        guard FileManager.default.isExecutableFile(atPath: exe) else { return .notStarted }
        // /usr/bin/git without the developer tools only puts up macOS's offer to install them.
        if (exe == "/usr/bin/nice" ? args.dropFirst(2).first ?? "" : exe) == "/usr/bin/git", !DevTools.installed { return .notStarted }
        var fds: [Int32] = [0, 0]
        guard pipe(&fds) == 0 else { return .notStarted }
        let readEnd = fds[0], writeEnd = fds[1]
        _ = fcntl(readEnd, F_SETFD, FD_CLOEXEC)
        defer { close(readEnd) }
        var ins: [Int32] = [-1, -1]
        if input != nil {
            guard pipe(&ins) == 0 else { close(writeEnd); return .notStarted }
            _ = fcntl(ins[1], F_SETFD, FD_CLOEXEC)
            _ = fcntl(ins[1], F_SETNOSIGPIPE, 1)    // a program that stops reading must not end the board
        }

        var actions: posix_spawn_file_actions_t?, attr: posix_spawnattr_t?
        posix_spawn_file_actions_init(&actions); posix_spawnattr_init(&attr)
        defer { posix_spawn_file_actions_destroy(&actions); posix_spawnattr_destroy(&attr) }
        if input != nil { posix_spawn_file_actions_adddup2(&actions, ins[0], 0) } else { posix_spawn_file_actions_addopen(&actions, 0, "/dev/null", O_RDONLY, 0) }
        posix_spawn_file_actions_adddup2(&actions, writeEnd, 1)
        posix_spawn_file_actions_addopen(&actions, 2, "/dev/null", O_WRONLY, 0)
        if let cwd { posix_spawn_file_actions_addchdir_np(&actions, cwd) }
        // Its own process group, so ending it also ends whatever it started (npm, git helpers).
        // Every signal at its default action and none blocked: the board ignores SIGTERM for itself (Health), and an
        // ignored signal stays ignored across posix_spawn, so without this the program would not stop when asked to.
        var dfl = sigset_t(), none = sigset_t()
        sigfillset(&dfl); sigdelset(&dfl, SIGKILL); sigdelset(&dfl, SIGSTOP); sigemptyset(&none)
        posix_spawnattr_setsigdefault(&attr, &dfl)
        posix_spawnattr_setsigmask(&attr, &none)
        posix_spawnattr_setflags(&attr, Int16(POSIX_SPAWN_SETPGROUP | POSIX_SPAWN_CLOEXEC_DEFAULT | POSIX_SPAWN_SETSIGDEF | POSIX_SPAWN_SETSIGMASK))
        posix_spawnattr_setpgroup(&attr, 0)

        let quiet = openers.contains((exe as NSString).lastPathComponent) ? [:] : quietGit
        let vars = ProcessInfo.processInfo.environment.merging(quiet) { $1 }.merging(env) { $1 }.map { "\($0.key)=\($0.value)" }
        var argv = ([exe] + args).map { strdup($0) } + [nil], envp = vars.map { strdup($0) } + [nil]
        defer { argv.forEach { free($0) }; envp.forEach { free($0) } }
        var pid: pid_t = 0
        let failed = posix_spawn(&pid, exe, &actions, &attr, &argv, &envp)
        close(writeEnd)
        if let input {
            close(ins[0])
            let w = ins[1]
            if failed == 0 {
                // On its own thread, so a large input cannot wait on output nobody reads yet.
                Thread.detachNewThread {
                    input.withUnsafeBytes { (b: UnsafeRawBufferPointer) in
                        var at = 0
                        while at < b.count {
                            let n = write(w, b.baseAddress! + at, b.count - at)
                            if n > 0 { at += n } else if n < 0 && errno == EINTR { continue } else { break }
                        }
                    }
                    close(w)
                }
            } else { close(w) }
        }
        guard failed == 0 else { return .notStarted }

        let end = DispatchTime.now().uptimeNanoseconds + UInt64(timeout * 1e9)
        func left() -> Int32 { let n = DispatchTime.now().uptimeNanoseconds; return n >= end ? 0 : Int32(min((end - n) / 1_000_000 + 1, 60_000)) }
        var out = Data(), buf = [UInt8](repeating: 0, count: 1 << 16), open = true, late = false
        while open {
            var p = pollfd(fd: readEnd, events: Int16(POLLIN), revents: 0)
            let r = poll(&p, 1, left())
            if r == 0 { if left() == 0 { late = true; break }; continue }
            if r < 0 { if errno == EINTR { continue }; break }
            let n = read(readEnd, &buf, buf.count)
            if n > 0 { out.append(buf, count: n) } else if n == 0 || errno != EINTR { open = false }
        }
        // The output is closed; the program itself gets the rest of its time to finish.
        var status: Int32 = 0
        while !late {
            let w = waitpid(pid, &status, WNOHANG)
            if w == pid || (w < 0 && errno != EINTR) { return .done(code: exitCode(status), out: out) }
            if left() == 0 { late = true } else { usleep(2_000) }
        }
        kill(-pid, SIGTERM)
        for _ in 0..<100 {
            if waitpid(pid, &status, WNOHANG) == pid { kill(-pid, SIGKILL); return .late }
            usleep(10_000)
        }
        kill(-pid, SIGKILL); waitpid(pid, &status, 0)
        return .late
    }

    private static func exitCode(_ s: Int32) -> Int32 { s & 0x7f == 0 ? (s >> 8) & 0xff : 128 + (s & 0x7f) }
}

/// Apple's command-line developer tools, which hold git. /usr/bin/git only stands in for the git inside them: run
/// without them, it puts up macOS's offer to install them, once for every run. So the board looks first.
enum DevTools {
    /// Whether they are installed; looked up at most once a minute. Not for the main thread.
    static var installed: Bool {
        lock.lock(); defer { lock.unlock() }
        let now = DispatchTime.now().uptimeNanoseconds
        if let c = known, now - c.at < 60_000_000_000 { return c.yes }
        let yes = look()
        known = (yes, now)
        return yes
    }
    private static let lock = NSLock()
    nonisolated(unsafe) private static var known: (yes: Bool, at: UInt64)?

    /// `xcode-select -p` names the developer folder in use and fails when none is set; unlike git, it never offers
    /// an installation.
    private static func look() -> Bool {
        guard case .done(0, let out) = Command.run("/usr/bin/xcode-select", ["-p"], timeout: 5) else { return false }
        let dir = String(decoding: out, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        return !dir.isEmpty && FileManager.default.isExecutableFile(atPath: dir + "/usr/bin/git")
    }

    /// Puts up macOS's offer to install them, when the user asks for it; the next look sees the result.
    static func offer() {
        DispatchQueue.global(qos: .userInitiated).async {
            _ = Command.run("/usr/bin/xcode-select", ["--install"], timeout: 10)
            lock.lock(); known = nil; lock.unlock()
        }
    }
}

/// Where a folder's repository lives, read from the .git entry itself. Same answer as
/// `git rev-parse --path-format=absolute --git-common-dir`, without starting a program for every folder: one that
/// hangs would leave the whole project list empty.
enum GitFolder {
    static func common(of dir: String) -> String? {
        let fm = FileManager.default
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: dir, isDirectory: &isDir), isDir.boolValue else { return nil }
        var at = realPath(dir)
        while true {
            let g = at == "/" ? "/.git" : at + "/.git"
            if fm.fileExists(atPath: g, isDirectory: &isDir) {
                if isDir.boolValue { if fm.fileExists(atPath: g + "/HEAD") { return realPath(g) } }
                else if let p = pointed(from: g, key: "gitdir: ", base: at) { return commonDir(p) }
            }
            if at == "/" { return nil }
            at = (at as NSString).deletingLastPathComponent
        }
    }

    /// A worktree's folder names the shared one in its `commondir` file; a submodule's has none and is its own.
    private static func commonDir(_ gitDir: String) -> String? {
        guard FileManager.default.fileExists(atPath: gitDir + "/HEAD") else { return nil }
        return pointed(from: gitDir + "/commondir", key: "", base: gitDir) ?? realPath(gitDir)
    }

    private static func pointed(from file: String, key: String, base: String) -> String? {
        guard let d = FileManager.default.contents(atPath: file), d.count < 8192 else { return nil }
        let t = String(decoding: d, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        guard t.hasPrefix(key), t.count > key.count else { return nil }
        let p = String(t.dropFirst(key.count))
        return realPath(p.hasPrefix("/") ? p : base + "/" + p)
    }
}
