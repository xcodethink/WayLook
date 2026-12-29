import Foundation
import JavaScriptCore

/// Runs the board's JavaScript tools (the structure scan, the plan calculator and checker, the tiers table) inside the
/// app with macOS's own JavaScript engine, so they work on a Mac without Node.js.
///
/// The tools are ES modules written for Node. The loader takes the module forms they use: named and default imports,
/// `import * as`, `export const|let|var`, `export function`, `export class` and `import.meta.url`; any other import or
/// export at the start of a line stops the run with a message naming the file and line. The Node functions they call are
/// provided here: node:fs (readFileSync, writeFileSync, existsSync, statSync, renameSync, mkdirSync, realpathSync),
/// node:path (POSIX), node:child_process (execFileSync, execSync, run through Command.run with its limits),
/// node:url (pathToFileURL), process (argv, env, cwd, exit, stdout), console and a Buffer for raw output.
/// Every call into the app checks the time left, and JavaScriptCore itself ends a script that runs past the limit in a
/// loop of its own.
enum ScriptRunner {
    /// Runs `script` as Node would run `node <script> <args>` in `cwd`. Blocks the calling thread; not for the main thread.
    static func run(_ script: String, _ args: [String], cwd: String, timeout: Double) -> Command.Outcome {
        let r = Run(cwd: cwd, timeout: timeout)
        return r.start(script: script, args: args)
    }

    /// Runs `source` as if it were the file `file`: its imports resolve from that file's folder, and the file itself
    /// need not exist.
    static func run(source: String, as file: String, _ args: [String], cwd: String, timeout: Double) -> Command.Outcome {
        let r = Run(cwd: cwd, timeout: timeout)
        r.given[resolved(file, from: cwd)] = source
        return r.start(script: file, args: args)
    }

    /// `p` made absolute against `dir` the way Node's path.resolve does it: "." and ".." and repeated slashes go, and
    /// nothing else changes (no symbolic link is followed, and a leading /private stays, which NSString's
    /// standardizingPath would drop).
    static func resolved(_ p: String, from dir: String) -> String {
        var parts: [Substring] = []
        for c in (p.hasPrefix("/") ? p : dir + "/" + p).split(separator: "/") where c != "." {
            if c == ".." { _ = parts.popLast() } else { parts.append(c) }
        }
        return "/" + parts.joined(separator: "/")
    }

    /// What the loader makes of one module's source: the body to evaluate, on the same lines as the source, and the
    /// names it exports. Throws with the line number of a form it does not take.
    static func transform(_ source: String, file: String) throws -> (body: String, exports: [String]) {
        var exports: [String] = []
        var lines = source.components(separatedBy: "\n")
        let name = #"[A-Za-z_$][\w$]*"#
        func match(_ p: String, _ s: String) -> [String]? {
            guard let re = try? NSRegularExpression(pattern: p),
                  let m = re.firstMatch(in: s, range: NSRange(s.startIndex..., in: s)) else { return nil }
            return (0..<m.numberOfRanges).map { m.range(at: $0).location == NSNotFound ? "" : String(s[Range(m.range(at: $0), in: s)!]) }
        }
        for (i, line) in lines.enumerated() {
            if i == 0, line.hasPrefix("#!") { lines[i] = ""; continue }
            guard line.hasPrefix("import") || line.hasPrefix("export") else { continue }
            if let m = match(#"^import\s*\{([^}]*)\}\s*from\s*["']([^"']+)["']\s*;?\s*$"#, line) {
                let names = m[1].split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
                    .map { $0.replacingOccurrences(of: #"\s+as\s+"#, with: ": ", options: .regularExpression) }
                lines[i] = "const { \(names.joined(separator: ", ")) } = __import(\(quoted(m[2])));"
            } else if let m = match(#"^import\s+\*\s+as\s+(\#(name))\s+from\s*["']([^"']+)["']\s*;?\s*$"#, line) {
                lines[i] = "const \(m[1]) = __import(\(quoted(m[2])));"
            } else if let m = match(#"^import\s+(\#(name))\s+from\s*["']([^"']+)["']\s*;?\s*$"#, line) {
                lines[i] = "const \(m[1]) = __import(\(quoted(m[2]))).default;"
            } else if let m = match(#"^export\s+(const|let|var)\s+(\#(name))\b"#, line) {
                exports.append(m[2]); lines[i] = String(line.dropFirst("export ".count))
            } else if let m = match(#"^export\s+(async\s+)?function\*?\s*(\#(name))\b"#, line) {
                exports.append(m[2]); lines[i] = String(line.dropFirst("export ".count))
            } else if let m = match(#"^export\s+class\s+(\#(name))\b"#, line) {
                exports.append(m[1]); lines[i] = String(line.dropFirst("export ".count))
            } else if match(#"^(import|export)\b"#, line) != nil {
                throw Failure(text: "\(file):\(i + 1): the board runs only plain imports and exports; this form is not one: \(line.prefix(80))")
            }
        }
        let body = lines.joined(separator: "\n")
            .replacingOccurrences(of: "import.meta.url", with: "__meta.url")
            .replacingOccurrences(of: "import.meta", with: "__meta")
        return (body, exports)
    }

    struct Failure: Error { let text: String }

    /// `s` as a JavaScript string literal. Slashes stay as they are: the loader reads an import's path as written.
    static func quoted(_ s: String) -> String {
        let d = (try? JSONSerialization.data(withJSONObject: [s], options: .withoutEscapingSlashes)) ?? Data("[\"\"]".utf8)
        return String(decoding: d, as: UTF8.self).dropFirst().dropLast().description
    }
}

/// One run: its own JavaScript machine, its output, its clock.
private final class Run {
    let cwd: String
    let end: UInt64
    var out = Data()
    var exitCode: Int32?
    var late = false
    var failure: String?
    var modules: [String: JSValue] = [:]
    /// Sources given as text, by the path they stand for.
    var given: [String: String] = [:]
    let vm = JSVirtualMachine()!
    lazy var ctx: JSContext = JSContext(virtualMachine: vm)!
    init(cwd: String, timeout: Double) {
        self.cwd = cwd
        end = DispatchTime.now().uptimeNanoseconds + UInt64(max(0, timeout) * 1e9)
    }

    private typealias ShouldEnd = @convention(c) (JSContextRef?, UnsafeMutableRawPointer?) -> Bool
    private typealias SetLimit = @convention(c) (JSContextGroupRef?, Double, ShouldEnd?, UnsafeMutableRawPointer?) -> Void
    /// JavaScriptCore exports this without a public header. Without it, a script looping on its own is stopped only
    /// at its next call into the app.
    private static let setLimit: SetLimit? = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "JSContextGroupSetExecutionTimeLimit")
        .map { unsafeBitCast($0, to: SetLimit.self) }

    /// Past the time left, JavaScriptCore ends the script, and the run counts as late.
    func limitTime() {
        guard let set = Self.setLimit else { return }
        let me = Unmanaged.passUnretained(self).toOpaque()
        set(JSContextGetGroup(ctx.jsGlobalContextRef), max(0.001, secondsLeft), { _, info in
            if let info { Unmanaged<Run>.fromOpaque(info).takeUnretainedValue().late = true }
            return true
        }, me)
    }

    var secondsLeft: Double {
        let n = DispatchTime.now().uptimeNanoseconds
        return n >= end ? 0 : Double(end - n) / 1e9
    }

    /// Ends the JavaScript call in progress with an error, as a throw would.
    func fail(_ message: String) -> JSValue {
        ctx.exception = JSValue(newErrorFromMessage: message, in: ctx)
        return JSValue(undefinedIn: ctx)
    }

    /// False once the run is out of time, has exited or has failed; then the call in progress throws.
    func alive() -> Bool {
        if exitCode != nil || failure != nil { ctx.exception = JSValue(newErrorFromMessage: "exited", in: ctx); return false }
        if secondsLeft <= 0 { late = true; ctx.exception = JSValue(newErrorFromMessage: "out of time", in: ctx); return false }
        return true
    }

    func absolute(_ p: String) -> String { ScriptRunner.resolved(p, from: cwd) }

    func start(script: String, args: [String]) -> Command.Outcome {
        ctx.exceptionHandler = { [weak self] _, e in
            guard let self, self.failure == nil else { return }
            self.failure = e?.toString() ?? "error"
            if let stack = e?.objectForKeyedSubscript("stack")?.toString(), stack != "undefined" { self.failure! += "\n" + stack }
        }
        installHost()
        ctx.evaluateScript(Self.prelude)
        if failure != nil { return .notStarted }
        let named = absolute(script)
        let entry = given[named] != nil ? named : realPath(named)
        guard given[entry] != nil || FileManager.default.fileExists(atPath: entry) else { return .notStarted }
        limitTime()
        let process = ctx.objectForKeyedSubscript("process")!
        // As in Node: argv names the script as given (made absolute), import.meta.url the file it resolves to.
        process.setObject(["node", named] + args, forKeyedSubscript: "argv" as NSString)
        _ = load(entry)
        if late { return .late }
        if let code = exitCode { return .done(code: code, out: out) }
        if let f = failure {
            if f.contains("out of time") { return .late }
            out.append(Data(("\n" + f + "\n").utf8))
            return .done(code: 1, out: out)
        }
        return .done(code: 0, out: out)
    }

    /// Evaluates a module once and returns its exports.
    func load(_ file: String) -> JSValue {
        if let m = modules[file] { return m }
        let exports = JSValue(newObjectIn: ctx)!
        modules[file] = exports
        guard let text = given[file] ?? FileManager.default.contents(atPath: file).map({ String(decoding: $0, as: UTF8.self) }) else {
            return fail("cannot read \(file)")
        }
        let t: (body: String, exports: [String])
        do { t = try ScriptRunner.transform(text, file: file) } catch let e as ScriptRunner.Failure {
            failure = e.text; return fail(e.text)
        } catch { return fail("\(error)") }
        let wrapped = "(function (__import, __meta, __exports) { \"use strict\"; " + t.body
            + "\n;Object.assign(__exports, { " + t.exports.joined(separator: ", ") + " });\n})"
        guard let fn = ctx.evaluateScript(wrapped, withSourceURL: URL(fileURLWithPath: file)), failure == nil else { return exports }
        let dir = (file as NSString).deletingLastPathComponent
        let importer = ctx.objectForKeyedSubscript("__importFrom")!.call(withArguments: [dir])!
        let meta = JSValue(newObjectIn: ctx)!
        meta.setObject(ctx.objectForKeyedSubscript("__fileURL")!.call(withArguments: [file])!, forKeyedSubscript: "url" as NSString)
        fn.call(withArguments: [importer, meta, exports])
        return exports
    }

    func installHost() {
        let host = JSValue(newObjectIn: ctx)!
        func put(_ name: String, _ block: Any) { host.setObject(block, forKeyedSubscript: name as NSString) }

        let require: @convention(block) (String, String) -> JSValue = { [unowned self] spec, dir in
            if spec.hasPrefix("node:") || ["fs", "path", "child_process", "url"].contains(spec) {
                let key = spec.hasPrefix("node:") ? String(spec.dropFirst(5)) : spec
                let b = ctx.objectForKeyedSubscript("__builtins")!.objectForKeyedSubscript(key)!
                return b.isUndefined ? fail("the board does not provide \(spec)") : b
            }
            guard spec.hasPrefix("./") || spec.hasPrefix("../") || spec.hasPrefix("/") else { return fail("cannot import \(spec)") }
            let file = realPath(ScriptRunner.resolved(spec, from: dir))
            return load(file)
        }
        put("require", require)

        let read: @convention(block) (String) -> JSValue = { [unowned self] p in
            guard alive() else { return JSValue(undefinedIn: ctx) }
            guard let d = FileManager.default.contents(atPath: absolute(p)) else { return JSValue(nullIn: ctx) }
            return JSValue(object: String(decoding: d, as: UTF8.self), in: ctx)
        }
        put("read", read)

        let stat: @convention(block) (String) -> JSValue = { [unowned self] p in
            guard alive() else { return JSValue(undefinedIn: ctx) }
            guard let a = try? FileManager.default.attributesOfItem(atPath: absolute(p)) else { return JSValue(nullIn: ctx) }
            let type = a[.type] as? FileAttributeType
            let mtime = (a[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0
            return JSValue(object: ["file": type == .typeRegular, "dir": type == .typeDirectory,
                                    "size": (a[.size] as? NSNumber)?.doubleValue ?? 0, "mtimeMs": mtime * 1000], in: ctx)
        }
        put("stat", stat)

        let write: @convention(block) (String, String) -> Bool = { [unowned self] p, text in
            guard alive() else { return false }
            return FileManager.default.createFile(atPath: absolute(p), contents: Data(text.utf8))
        }
        put("write", write)

        let move: @convention(block) (String, String) -> Bool = { [unowned self] a, b in
            guard alive() else { return false }
            return Darwin.rename(absolute(a), absolute(b)) == 0
        }
        put("rename", move)

        let mkdir: @convention(block) (String, Bool) -> Bool = { [unowned self] p, deep in
            guard alive() else { return false }
            return (try? FileManager.default.createDirectory(atPath: absolute(p), withIntermediateDirectories: deep)) != nil
        }
        put("mkdir", mkdir)

        let real: @convention(block) (String) -> JSValue = { [unowned self] p in
            guard alive() else { return JSValue(undefinedIn: ctx) }
            let a = absolute(p)
            return FileManager.default.fileExists(atPath: a) ? JSValue(object: realPath(a), in: ctx) : JSValue(nullIn: ctx)
        }
        put("realpath", real)

        // exec(file, args, cwd, input or null, seconds or 0, bytes) → { status, stdout, late } or null when it did not start.
        let exec: @convention(block) (String, [Any], String, JSValue, Double, Bool) -> JSValue = { [unowned self] file, args, dir, input, seconds, bytes in
            guard alive() else { return JSValue(undefinedIn: ctx) }
            // A program the script gave a shorter limit of its own times out as an error the script can catch; one
            // that runs out the script's own time ends the script, late.
            let own = seconds > 0 && seconds < secondsLeft
            let limit = own ? seconds : secondsLeft
            let stdin = input.isString ? Data(input.toString().utf8) : nil
            let args = args.map { "\($0)" }
            // Without the developer tools Command.run does not start /usr/bin/git; a shell would (execSync).
            if file == "/bin/sh", args.last?.hasPrefix("git ") == true, Self.which("git") == "/usr/bin/git", !DevTools.installed {
                return JSValue(nullIn: ctx)
            }
            let r = Command.run(Self.which(file), args, cwd: absolute(dir.isEmpty ? cwd : dir), input: stdin, timeout: limit)
            switch r {
            case .notStarted: return JSValue(nullIn: ctx)
            case .late:
                if !own || secondsLeft <= 0 { late = true }
                return JSValue(object: ["status": NSNull(), "late": true, "stdout": ""], in: ctx)
            case .done(let code, let data):
                let o = JSValue(object: ["status": code, "late": false], in: ctx)!
                o.setObject(bytes ? typedArray(data) : JSValue(object: String(decoding: data, as: UTF8.self), in: ctx), forKeyedSubscript: "stdout" as NSString)
                return o
            }
        }
        put("exec", exec)

        // decode(arrayBuffer, from, to): the UTF-8 text of those bytes of the whole buffer (a view passes its own offset).
        let decode: @convention(block) (JSValue, Int, Int) -> String = { [unowned self] v, from, to in
            guard let ref = v.jsValueRef, let obj = JSValueToObject(ctx.jsGlobalContextRef, ref, nil),
                  let base = JSObjectGetArrayBufferBytesPtr(ctx.jsGlobalContextRef, obj, nil) else { return "" }
            let n = JSObjectGetArrayBufferByteLength(ctx.jsGlobalContextRef, obj, nil)
            guard from >= 0, from <= to, to <= n else { return "" }
            return String(decoding: UnsafeRawBufferPointer(start: base + from, count: to - from), as: UTF8.self)
        }
        put("decode", decode)

        let encode: @convention(block) (String) -> JSValue = { [unowned self] s in typedArray(Data(s.utf8)) }
        put("encode", encode)

        let say: @convention(block) (String) -> Void = { [unowned self] s in out.append(Data(s.utf8)) }
        put("out", say)

        let leave: @convention(block) (Int32) -> Void = { [unowned self] code in
            if exitCode == nil { exitCode = code }
            ctx.exception = JSValue(newErrorFromMessage: "exited", in: ctx)
        }
        put("exit", leave)

        ctx.setObject(host, forKeyedSubscript: "__host" as NSString)
        ctx.setObject(cwd, forKeyedSubscript: "__cwd" as NSString)
        ctx.setObject(ProcessInfo.processInfo.environment, forKeyedSubscript: "__env" as NSString)
    }

    /// A Uint8Array that owns a copy of `data`.
    func typedArray(_ data: Data) -> JSValue {
        let n = data.count
        let p = UnsafeMutableRawPointer.allocate(byteCount: max(n, 1), alignment: 1)
        data.copyBytes(to: p.assumingMemoryBound(to: UInt8.self), count: n)
        let ref = JSObjectMakeTypedArrayWithBytesNoCopy(ctx.jsGlobalContextRef, kJSTypedArrayTypeUint8Array, p, n,
                                                        { bytes, _ in bytes?.deallocate() }, nil, nil)
        return JSValue(jsValueRef: ref, in: ctx)
    }

    /// A program by name, the way a shell finds it: the folders of PATH, then the usual ones.
    static func which(_ name: String) -> String {
        if name.contains("/") { return name }
        let dirs = (ProcessInfo.processInfo.environment["PATH"] ?? "").split(separator: ":").map(String.init)
            + ["/usr/bin", "/bin", "/usr/sbin", "/sbin", "/opt/homebrew/bin", "/usr/local/bin"]
        return dirs.map { $0 + "/" + name }.first { FileManager.default.isExecutableFile(atPath: $0) } ?? "/usr/bin/" + name
    }

    /// The Node built-ins, in JavaScript over __host.
    static let prelude = #"""
    "use strict";
    var __builtins = {};
    function __importFrom(dir) { return function (spec) { return __host.require(spec, dir); }; }
    function __fileURL(p) { return "file://" + p.split("/").map(encodeURIComponent).join("/"); }
    function __error(message, code, extra) { var e = new Error(message); if (code) e.code = code; if (extra) Object.assign(e, extra); return e; }

    class Buffer extends Uint8Array {
      toString(enc, start, end) {
        var s = start === undefined ? 0 : Math.max(0, Math.min(start, this.length));
        var t = end === undefined ? this.length : Math.max(s, Math.min(end, this.length));
        return __host.decode(this.buffer, this.byteOffset + s, this.byteOffset + t);
      }
      static from(x) { if (typeof x === "string") { var u = __host.encode(x); return new Buffer(u.buffer, u.byteOffset, u.length); } return new Buffer(x); }
      static isBuffer(x) { return x instanceof Buffer; }
    }
    function __buffer(u8) { return new Buffer(u8.buffer, u8.byteOffset, u8.length); }
    function __enc(o) { if (typeof o === "string") return o; return o && o.encoding ? o.encoding : null; }

    __builtins.fs = {
      readFileSync(p, o) {
        var t = __host.read(String(p));
        if (t === null) throw __error("ENOENT: no such file or directory, open '" + p + "'", "ENOENT");
        return __enc(o) ? t : Buffer.from(t);
      },
      existsSync(p) { return __host.stat(String(p)) !== null; },
      statSync(p) {
        var s = __host.stat(String(p));
        if (s === null) throw __error("ENOENT: no such file or directory, stat '" + p + "'", "ENOENT");
        return { size: s.size, mtimeMs: s.mtimeMs, mtime: new Date(s.mtimeMs), isFile() { return s.file; }, isDirectory() { return s.dir; } };
      },
      writeFileSync(p, data) { if (!__host.write(String(p), typeof data === "string" ? data : String(data))) throw __error("EACCES: cannot write '" + p + "'", "EACCES"); },
      renameSync(a, b) { if (!__host.rename(String(a), String(b))) throw __error("ENOENT: cannot rename '" + a + "'", "ENOENT"); },
      mkdirSync(p, o) { var deep = !!(o && o.recursive); if (!__host.mkdir(String(p), deep) && !(deep && __host.stat(String(p)))) throw __error("EEXIST: cannot make '" + p + "'", "EEXIST"); },
      realpathSync(p) { var r = __host.realpath(String(p)); if (r === null) throw __error("ENOENT: no such file or directory, realpath '" + p + "'", "ENOENT"); return r; },
    };
    __builtins.fs.default = __builtins.fs;

    var __path = {
      sep: "/", delimiter: ":",
      isAbsolute(p) { return String(p).startsWith("/"); },
      normalize(p) {
        p = String(p); if (p === "") return ".";
        var abs = p.startsWith("/"), trail = p.endsWith("/"), out = [];
        for (var part of p.split("/")) {
          if (part === "" || part === ".") continue;
          if (part === "..") { if (out.length && out[out.length - 1] !== "..") out.pop(); else if (!abs) out.push(".."); }
          else out.push(part);
        }
        var s = (abs ? "/" : "") + out.join("/");
        if (s === "") s = abs ? "/" : ".";
        if (trail && s !== "/") s += "/";
        return s;
      },
      join() { var a = Array.prototype.filter.call(arguments, function (x) { return x !== ""; }).map(String); return a.length ? __path.normalize(a.join("/")) : "."; },
      resolve() {
        var r = "";
        for (var i = arguments.length - 1; i >= -1 && !r.startsWith("/"); i--) {
          var p = i >= 0 ? String(arguments[i]) : __cwd;
          if (p !== "") r = p + (r ? "/" + r : "");
        }
        var n = __path.normalize(r);
        return n.length > 1 && n.endsWith("/") ? n.slice(0, -1) : n;
      },
      dirname(p) {
        p = String(p); if (p === "") return ".";
        while (p.length > 1 && p.endsWith("/")) p = p.slice(0, -1);
        var i = p.lastIndexOf("/");
        if (i < 0) return "."; if (i === 0) return "/";
        return p.slice(0, i);
      },
      basename(p, ext) {
        p = String(p);
        while (p.length > 1 && p.endsWith("/")) p = p.slice(0, -1);
        var b = p.slice(p.lastIndexOf("/") + 1);
        if (ext && b.endsWith(ext) && b !== ext) b = b.slice(0, -ext.length);
        return b;
      },
      extname(p) {
        var b = __path.basename(p), i = b.lastIndexOf(".");
        return i <= 0 ? "" : b.slice(i);
      },
      relative(from, to) {
        var a = __path.resolve(from).split("/").filter(Boolean), b = __path.resolve(to).split("/").filter(Boolean), i = 0;
        while (i < a.length && i < b.length && a[i] === b[i]) i++;
        return a.slice(i).map(function () { return ".."; }).concat(b.slice(i)).join("/");
      },
    };
    __path.posix = __path; __path.default = __path;
    __builtins.path = __path;

    function __run(file, args, o, bytes) {
      o = o || {};
      var r = __host.exec(String(file), args.map(String), o.cwd ? String(o.cwd) : "", typeof o.input === "string" ? o.input : null,
                          o.timeout ? o.timeout / 1000 : 0, bytes);
      if (r === null) throw __error("spawn " + file + " ENOENT", "ENOENT");
      var stdout = bytes ? __buffer(r.stdout) : r.stdout;
      if (r.late) throw __error("spawnSync " + file + " ETIMEDOUT", "ETIMEDOUT", { status: null, signal: "SIGTERM", stdout: stdout });
      if (r.status !== 0) throw __error("Command failed: " + file + " " + args.join(" "), undefined, { status: r.status, stdout: stdout, stderr: "" });
      return stdout;
    }
    __builtins.child_process = {
      execFileSync(file, args, o) { if (!Array.isArray(args)) { o = args; args = []; } return __run(file, args || [], o, !__enc(o)); },
      execSync(cmd, o) { return __run("/bin/sh", ["-c", String(cmd)], o, !__enc(o)); },
    };
    __builtins.child_process.default = __builtins.child_process;

    __builtins.url = { pathToFileURL(p) { return { href: __fileURL(String(p)), toString() { return __fileURL(String(p)); } }; } };
    __builtins.url.default = __builtins.url;

    var process = {
      argv: [], env: __env, platform: "darwin",
      cwd() { return __cwd; },
      exit(code) { __host.exit(code === undefined ? 0 : code | 0); },
      stdout: { write(s) { __host.out(String(s)); return true; } },
      stderr: { write() { return true; } },
    };
    var console = {
      log() { __host.out(Array.prototype.map.call(arguments, String).join(" ") + "\n"); },
      error() {}, warn() {}, info() { console.log.apply(null, arguments); },
    };
    """#
}
