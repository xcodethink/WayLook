// WayLook · structure analyzer (reads the repository, no dependencies)
// WayLook runs it in its own JavaScript engine (ScriptRunner.swift), where the git it starts gets the settings in
// Command.swift.
// Works out a system's structure from the code in a git repository, for the board's "structure" page:
//   - Hierarchy: subsystem (has its own package.json / pyproject etc.) → folder → file; chains of single-child folders are merged;
//   - References: TS/JS import/require (including tsconfig path aliases and workspace package names), Python import,
//           Swift type references (no import within the same module), Go import;
//   - Layers: each file is assigned front end / middle tier / back end / tests / tools and deployment from its folder names, file type and content, and the reason is recorded;
//   - External services: recognized by dependency package names and by API addresses hard-coded in the code (payments, AI models, databases…);
//   - Changes in the last 56 days: how many commits changed each file, and how many of those were bug fixes or security-related (judged by commit subject);
//   - The newest commit that changed code on the map (`last`): the code files it changed, so the board can light their blocks;
//   - The number of to-do markers left in the code.
// Usage: arch_scan.mjs <repository folder> --out <file>
// Changes no file of the repository and writes the one file named (through a .tmp beside it); only runs git ls-files /
// rev-parse / rev-list / log.

import { execFileSync } from "node:child_process";
import fs from "node:fs";
import path from "node:path";

const [folder, flag, OUT] = process.argv.slice(2);
if (flag !== "--out" || !OUT) { console.error("Usage: arch_scan.mjs <repository folder> --out <file>"); process.exit(2); }
const repo = path.resolve(folder);
const DAYS = 56;
const t0 = Date.now();
const NOW = t0 / 1000;
// The window's start as git reads it (ISO 8601 in UTC).
const CUTOFF = new Date((NOW - DAYS * 86400) * 1000).toISOString().replace(/\.\d+Z$/, "Z");

const git = (...a) => execFileSync("git", ["-C", repo, "-c", "core.quotepath=off", ...a], { encoding: "utf8", maxBuffer: 512 << 20 });

// ---------- File list ----------
const CODE = new Set([".ts", ".tsx", ".js", ".jsx", ".mjs", ".cjs", ".mts", ".cts", ".py", ".swift", ".go", ".rs", ".vue", ".svelte", ".kt", ".java", ".rb", ".php", ".dart", ".sql"]);
// Extension → language (the structure page lists which languages are used). Every extension in CODE must be here
const LANG = { ".ts": "TypeScript", ".tsx": "TypeScript", ".mts": "TypeScript", ".cts": "TypeScript", ".js": "JavaScript", ".jsx": "JavaScript", ".mjs": "JavaScript", ".cjs": "JavaScript",
  ".py": "Python", ".swift": "Swift", ".go": "Go", ".rs": "Rust", ".vue": "Vue", ".svelte": "Svelte", ".kt": "Kotlin", ".java": "Java", ".rb": "Ruby", ".php": "PHP", ".dart": "Dart", ".sql": "SQL" };
const langOf = (p) => { const e = path.extname(p).toLowerCase(); return LANG[e] || e; };
const SKIP = /(^|\/)(node_modules|dist|build|out|\.next|\.nuxt|\.svelte-kit|\.output|coverage|vendor|__pycache__|\.venv|venv|env|site-packages|Pods|DerivedData|\.build|archive|archives|docs|\.turbo|\.vercel|\.wrangler|generated|__generated__|third_party|bower_components)\//i;
const SKIP_FILE = /\.min\.(js|css)$|\.d\.ts$|\.bundle\.js$|-lock\.|\.map$|(^|\/)(Package\.swift|setup\.py)$/i;   // manifest files don't count as code
const MANIFEST = /(^|\/)(package\.json|pyproject\.toml|setup\.py|requirements\.txt|Package\.swift|go\.mod|Cargo\.toml|wrangler\.toml|wrangler\.jsonc?|pubspec\.yaml|build\.gradle(\.kts)?|composer\.json|Gemfile)$/;

const all = git("ls-files", "-z").split("\0").filter(Boolean);
let head = "";          // stays empty in a repository with no commit yet
try { head = git("rev-parse", "HEAD").trim(); } catch {}
const files = all.filter(p => CODE.has(path.extname(p).toLowerCase()) && !SKIP.test(p) && !SKIP_FILE.test(p)).sort();
const fileSet = new Set(files);
const text = new Map();
for (const p of files) {
  let s = "";
  try { const st = fs.statSync(path.join(repo, p)); if (st.size <= 1.5e6) s = fs.readFileSync(path.join(repo, p), "utf8"); } catch {}
  text.set(p, s);
}

// ---------- Subsystems (folders with their own manifest file) ----------
const manifests = all.filter(p => MANIFEST.test(p) && !SKIP.test(p));
const systems = new Map();   // dir -> {desc, pkgName, main}
const readJSONish = (p) => { try { return JSON.parse(stripJsonComments(fs.readFileSync(path.join(repo, p), "utf8"))); } catch { return null; } };
for (const m of manifests) {
  const dir = path.dirname(m) === "." ? "" : path.dirname(m);
  const s = systems.get(dir) || { desc: "", pkgName: "" };
  if (m.endsWith("package.json")) { const j = readJSONish(m); if (j) { s.pkgName ||= j.name || ""; s.desc ||= j.description || ""; s.main = j.main || j.module || ""; } }
  if (m.endsWith("pyproject.toml")) { try { const t = fs.readFileSync(path.join(repo, m), "utf8"); const d = t.match(/^\s*description\s*=\s*["'](.+?)["']/m); if (d) s.desc ||= d[1]; } catch {} }
  systems.set(dir, s);
}
for (const [dir, s] of systems) {
  if (s.desc) continue;
  const readme = all.find(p => p.toLowerCase() === (dir ? dir + "/" : "") + "readme.md");
  if (!readme) continue;
  try {
    const lines = fs.readFileSync(path.join(repo, readme), "utf8").split("\n").map(l => l.trim());
    const l = lines.find(l => l && !l.startsWith("#") && !l.startsWith("<") && !l.startsWith("[!") && !l.startsWith("![") && !l.startsWith("```") && !l.startsWith("|") && !l.startsWith("---") && l.length > 6);
    if (l) s.desc = l.replace(/[*_`>]/g, "").slice(0, 120);
  } catch {}
}

function stripJsonComments(s) {
  let out = "", i = 0, inStr = false;
  while (i < s.length) {
    const c = s[i], n = s[i + 1];
    if (inStr) { out += c; if (c === "\\") { out += n ?? ""; i += 2; continue; } if (c === '"') inStr = false; i++; continue; }
    if (c === '"') { inStr = true; out += c; i++; continue; }
    if (c === "/" && n === "/") { while (i < s.length && s[i] !== "\n") i++; continue; }
    if (c === "/" && n === "*") { i += 2; while (i < s.length && !(s[i] === "*" && s[i + 1] === "/")) i++; i += 2; continue; }
    out += c; i++;
  }
  return out.replace(/,(\s*[}\]])/g, "$1");
}

// ---------- Layer inference ----------
const SEG = p => p.toLowerCase().split("/").slice(0, -1);
const TOOL = new Set(["scripts", "script", "tools", "tool", "bin", "ci", ".github", "devops", "infra", "deploy", "deployment", "docker", ".husky", "benchmarks", "bench", "codemods"]);
const BACK = new Set(["db", "database", "databases", "migrations", "migration", "prisma", "drizzle", "schema", "schemas", "models", "model", "entities", "entity", "repositories", "repository", "repo", "dal", "storage", "sql", "seed", "seeds", "cache", "queue", "queues", "cron", "crons", "jobs", "job", "tasks", "persistence", "secrets", "keys", "crypto", "data", "etl", "ingest", "ingestion"]);
const MID = new Set(["api", "apis", "routes", "route", "router", "routers", "server", "servers", "services", "service", "handlers", "handler", "controllers", "controller", "middleware", "middlewares", "functions", "actions", "trpc", "graphql", "domain", "core", "usecases", "logic", "lib", "libs", "backend", "engine", "engines", "agents", "agent", "pipelines", "pipeline", "workers", "worker", "integrations", "adapters", "providers", "utils", "util", "helpers", "shared", "common", "sdk", "auth"]);
const FRONT = new Set(["app", "pages", "components", "component", "ui", "views", "view", "screens", "screen", "frontend", "client", "web", "site", "public", "styles", "hooks", "layouts", "layout", "widgets", "widget", "templates", "static", "assets", "features", "popup", "options", "content", "sidepanel", "renderer"]);
const UI_EXT = new Set([".tsx", ".jsx", ".vue", ".svelte"]);
const WEB_EXT = new Set([".ts", ".js", ".mjs", ".cjs", ".mts", ".cts", ".tsx", ".jsx", ".vue", ".svelte"]);
const API_SEG = new Set(["api", "apis", "routes", "trpc", "graphql", "server"]);

function classify(p, src) {
  const ext = path.extname(p).toLowerCase(), segs = SEG(p), base = path.basename(p);
  const seg = set => segs.find(s => set.has(s));
  if (/(^|\/)(tests?|__tests__|e2e|specs?|testing|fixtures?|__mocks__)\//i.test(p) || /\.(test|spec)\.[a-z]+$|(^|\/)test_[^/]+\.py$|_test\.(py|go)$|Tests?\.swift$|conftest\.py$/i.test(p)) return ["T", "测试文件"];
  let s;
  if ((s = seg(TOOL))) return ["O", `脚本目录 ${s}/`];
  if (/\.config\.(ts|js|mjs|cjs|mts)$|^(vite|next|nuxt|tailwind|postcss|eslint|prettier|jest|vitest|playwright|babel|webpack|rollup|tsup|astro|svelte|metro|drizzle)\.config/i.test(base) || /^(setup|manage|noxfile|fabfile)\.py$/.test(base) || /^\.?[\w-]+rc\.(js|cjs|mjs|ts|json)$/.test(base)) return ["O", `配置文件 ${base}`];
  if (ext === ".sql") return ["B", ".sql 数据库文件"];
  if (ext === ".swift") {
    if (/:\s*(some\s+)?View\b|\bstruct\s+\w+\s*:\s*[\w, ]*\bView\b|NSViewRepresentable|UIViewRepresentable|UIViewController|NSViewController|\bNSWindow\b|WidgetConfiguration/.test(src)) return ["F", "SwiftUI / AppKit 界面"];
    if (/(Model|Store|Persistence|Database|Cache|Repository|Storage)\w*\.swift$/.test(base) || /@Model\b|NSManagedObject|import (CoreData|SwiftData|GRDB|SQLite)/.test(src)) return ["B", "数据与存储（Swift）"];
    return ["M", "Swift 逻辑代码"];
  }
  if (ext === ".py") {
    if (/^\s*(import|from)\s+(streamlit|gradio|dash|tkinter|PyQt\d|PySide\d|flet|nicegui)\b/m.test(src)) return ["F", "Python 界面库"];
    if (/^(models?|schemas?|db|database|orm|tables|migrations?)\.py$/i.test(base)) return ["B", `数据定义 ${base}`];
    if ((s = seg(BACK))) return ["B", `目录 ${s}/`];
    if ((s = seg(MID))) return ["M", `目录 ${s}/`];
    return ["M", "Python 逻辑代码"];
  }
  if (ext === ".kt" && /@Composable/.test(src)) return ["F", "Compose 界面"];
  if (ext === ".dart" && /extends\s+(Stateless|Stateful)Widget/.test(src)) return ["F", "Flutter 界面"];
  if (UI_EXT.has(ext)) {
    if ((s = segs.find(x => API_SEG.has(x)))) return ["M", `接口目录 ${s}/`];
    return ["F", `界面文件 ${ext}`];
  }
  if (WEB_EXT.has(ext) && /(^|\/)(route|middleware)\.(ts|js)$/.test(p)) return ["M", `接口文件 ${base}`];
  if ((s = seg(BACK))) return ["B", `目录 ${s}/`];
  if ((s = seg(MID))) return ["M", `目录 ${s}/`];
  if (WEB_EXT.has(ext) && (s = seg(FRONT))) return ["F", `目录 ${s}/`];
  return ["M", `默认：${ext} 代码`];
}

// ---------- External services ----------
const SERVICE = {
  // npm package → [id, name, category]
  "stripe": ["stripe", "Stripe", "支付"], "@stripe": ["stripe", "Stripe", "支付"],
  "openai": ["openai", "OpenAI", "AI 模型"], "@anthropic-ai": ["anthropic", "Anthropic Claude", "AI 模型"], "anthropic": ["anthropic", "Anthropic Claude", "AI 模型"],
  "@google/generative-ai": ["gemini", "Google Gemini", "AI 模型"], "@google/genai": ["gemini", "Google Gemini", "AI 模型"], "google.generativeai": ["gemini", "Google Gemini", "AI 模型"], "google.genai": ["gemini", "Google Gemini", "AI 模型"],
  "@google-cloud": ["gcp", "Google Cloud", "云平台"], "googleapis": ["google-api", "Google API", "云平台"], "google.cloud": ["gcp", "Google Cloud", "云平台"],
  "firebase": ["firebase", "Firebase", "云平台"], "firebase-admin": ["firebase", "Firebase", "云平台"], "firebase_admin": ["firebase", "Firebase", "云平台"],
  "@supabase": ["supabase", "Supabase", "数据库"], "supabase": ["supabase", "Supabase", "数据库"],
  "@aws-sdk": ["aws", "AWS", "云平台"], "aws-sdk": ["aws", "AWS", "云平台"], "boto3": ["aws", "AWS", "云平台"],
  "resend": ["resend", "Resend 邮件", "消息"], "nodemailer": ["smtp", "邮件发送", "消息"], "@sendgrid": ["sendgrid", "SendGrid 邮件", "消息"], "sendgrid": ["sendgrid", "SendGrid 邮件", "消息"],
  "twilio": ["twilio", "Twilio 短信", "消息"], "telegraf": ["telegram", "Telegram", "消息"], "node-telegram-bot-api": ["telegram", "Telegram", "消息"], "telegram": ["telegram", "Telegram", "消息"],
  "@upstash": ["upstash", "Upstash", "数据库"], "ioredis": ["redis", "Redis", "数据库"], "redis": ["redis", "Redis", "数据库"],
  "pg": ["postgres", "PostgreSQL", "数据库"], "postgres": ["postgres", "PostgreSQL", "数据库"], "@neondatabase": ["postgres", "PostgreSQL", "数据库"], "psycopg2": ["postgres", "PostgreSQL", "数据库"], "psycopg": ["postgres", "PostgreSQL", "数据库"], "asyncpg": ["postgres", "PostgreSQL", "数据库"],
  "mysql2": ["mysql", "MySQL", "数据库"], "mongodb": ["mongodb", "MongoDB", "数据库"], "mongoose": ["mongodb", "MongoDB", "数据库"], "pymongo": ["mongodb", "MongoDB", "数据库"],
  "@prisma": ["prisma", "Prisma 数据库", "数据库"], "drizzle-orm": ["drizzle", "Drizzle 数据库", "数据库"], "sqlalchemy": ["sqlalchemy", "SQLAlchemy 数据库", "数据库"], "better-sqlite3": ["sqlite", "SQLite", "数据库"], "sqlite3": ["sqlite", "SQLite", "数据库"],
  "@cloudflare": ["cloudflare", "Cloudflare", "云平台"], "cloudflare": ["cloudflare", "Cloudflare", "云平台"], "@vercel": ["vercel", "Vercel", "云平台"],
  "next-auth": ["auth", "登录（Auth.js）", "登录"], "@auth": ["auth", "登录（Auth.js）", "登录"], "@clerk": ["clerk", "Clerk 登录", "登录"],
  "posthog-js": ["posthog", "PostHog 分析", "监控与分析"], "posthog-node": ["posthog", "PostHog 分析", "监控与分析"], "posthog": ["posthog", "PostHog 分析", "监控与分析"],
  "@sentry": ["sentry", "Sentry 监控", "监控与分析"], "sentry_sdk": ["sentry", "Sentry 监控", "监控与分析"],
  "yfinance": ["yfinance", "雅虎财经行情", "行情数据"], "ccxt": ["ccxt", "交易所接口（ccxt）", "行情数据"], "alpaca": ["alpaca", "Alpaca 交易", "行情数据"],
  "playwright": ["playwright", "浏览器自动化", "工具"], "@playwright": ["playwright", "浏览器自动化", "工具"], "puppeteer": ["playwright", "浏览器自动化", "工具"], "selenium": ["selenium", "浏览器自动化", "工具"],
};
const SV = new Map(Object.entries(SERVICE));
const serviceFor = (pkg) => SV.get(pkg) || SV.get(pkg.split("/")[0]) || SV.get(pkg.split(".").slice(0, 2).join(".")) || SV.get(pkg.split(".")[0]) || null;
const URL_RE = /(?:fetch|axios(?:\.(?:get|post|put|delete|patch|request))?|ky(?:\.(?:get|post|put|delete|patch))?|got(?:\.(?:get|post))?|requests\.(?:get|post|put|delete|patch|request)|httpx\.(?:get|post|put|delete|patch|request)|urlopen|URL\(string:)\s*\(?\s*[`'"]https?:\/\/([a-z0-9.-]+\.[a-z]{2,})/gi;
const NOT_SERVICE_HOST = /^(localhost|127\.0\.0\.1|0\.0\.0\.0|example\.(com|org)|.*\.example\.com|.*\.local)$/i;

// ---------- Reference resolution ----------
const JS_EXTS = [".ts", ".tsx", ".js", ".jsx", ".mjs", ".cjs", ".mts", ".cts", ".vue", ".svelte"];

// tsconfig / jsconfig path aliases
const tsconfigs = all.filter(p => /(^|\/)(tsconfig[\w.-]*|jsconfig)\.json$/.test(p) && !SKIP.test(p)).map(p => {
  const dir = path.dirname(p) === "." ? "" : path.dirname(p);
  let j = readJSONish(p) || {};
  if (j.extends && typeof j.extends === "string" && j.extends.startsWith(".")) {
    const parent = readJSONish(path.normalize(path.join(dir, j.extends.endsWith(".json") ? j.extends : j.extends + ".json")));
    if (parent) j = { ...parent, ...j, compilerOptions: { ...(parent.compilerOptions || {}), ...(j.compilerOptions || {}) } };
  }
  const co = j.compilerOptions || {};
  return { dir, base: path.normalize(path.join(dir, co.baseUrl || ".")), paths: co.paths || null, file: p };
}).sort((a, b) => b.dir.length - a.dir.length || (a.file.endsWith("tsconfig.json") ? -1 : 1));
const configFor = p => tsconfigs.filter(c => c.paths || c.base !== c.dir).find(c => c.dir === "" || p.startsWith(c.dir + "/")) || null;
// workspace package name → folder
const workspace = new Map();
for (const [dir, s] of systems) if (s.pkgName) workspace.set(s.pkgName, { dir, main: s.main });

const norm = p => { const n = path.posix.normalize(p); return n === "." ? "" : n.replace(/^\.\//, ""); };
function tryFile(base) {
  base = norm(base);
  if (base.startsWith("..")) return null;
  if (fileSet.has(base)) return base;
  const m = base.match(/\.(m|c)?jsx?$/);
  if (m) { const stem = base.slice(0, -m[0].length); for (const e of [".ts", ".tsx", ".mts", ".cts"]) if (fileSet.has(stem + e)) return stem + e; }
  for (const e of JS_EXTS) if (fileSet.has(base + e)) return base + e;
  for (const e of JS_EXTS) if (fileSet.has(base + "/index" + e)) return base + "/index" + e;
  return null;
}
function resolveJS(from, spec) {
  const dir = path.posix.dirname(from);
  if (spec.startsWith(".")) return { file: tryFile(path.posix.join(dir === "." ? "" : dir, spec)) };
  if (spec.startsWith("/")) return { file: null };
  const c = configFor(from);
  if (c && c.paths) {
    for (const [k, targets] of Object.entries(c.paths)) {
      const star = k.endsWith("*"), pre = star ? k.slice(0, -1) : k;
      if (star ? spec.startsWith(pre) : spec === k) {
        for (const t of targets) { const f = tryFile(path.posix.join(c.base, star ? t.replace("*", spec.slice(pre.length)) : t)); if (f) return { file: f }; }
      }
    }
  }
  if (spec.startsWith("$lib/")) { const f = tryFile(path.posix.join("src/lib", spec.slice(5))) || tryFile(path.posix.join(path.posix.dirname(from).split("/src/")[0], "src/lib", spec.slice(5))); if (f) return { file: f }; }
  for (const [name, w] of workspace) {
    if (spec === name || spec.startsWith(name + "/")) {
      const rest = spec.slice(name.length);
      const f = rest ? tryFile(path.posix.join(w.dir, rest)) || tryFile(path.posix.join(w.dir, "src", rest)) : (w.main && tryFile(path.posix.join(w.dir, w.main))) || tryFile(path.posix.join(w.dir, "src/index")) || tryFile(path.posix.join(w.dir, "index"));
      if (f) return { file: f };
    }
  }
  if (c && c.base !== c.dir) { const f = tryFile(path.posix.join(c.base, spec)); if (f) return { file: f }; }
  return { pkg: spec.startsWith("@") ? spec.split("/").slice(0, 2).join("/") : spec.split("/")[0] };
}

// Python module index: every suffix of a module name → files
const pyIndex = new Map();
for (const p of files) if (p.endsWith(".py")) {
  const parts = p.slice(0, -3).split("/");
  if (parts[parts.length - 1] === "__init__") parts.pop();
  for (let k = 0; k < parts.length; k++) { const key = parts.slice(k).join("."); if (!pyIndex.has(key)) pyIndex.set(key, []); pyIndex.get(key).push(p); }
}
const sharedPrefix = (a, b) => { const x = a.split("/"), y = b.split("/"); let i = 0; while (i < x.length && i < y.length && x[i] === y[i]) i++; return i; };
function resolvePyAbs(from, mod) {
  const parts = mod.split(".");
  for (let n = parts.length; n > 0; n--) {
    const c = pyIndex.get(parts.slice(0, n).join("."));
    if (c && c.length) {
      // Suffix matching can collide (two packages can each have a utils): require the file path to really end with the module path, then pick the one sharing the most folders with the importing file
      const want = parts.slice(0, n).join("/");
      const ok = c.filter(f => { const s = f.slice(0, -3); return s === want || s.endsWith("/" + want) || f === want + "/__init__.py" || f.endsWith("/" + want + "/__init__.py"); });
      if (ok.length) return ok.sort((a, b) => sharedPrefix(b, from) - sharedPrefix(a, from) || a.length - b.length)[0];
    }
  }
  return null;
}
function pyRel(from, dots, mod) {
  let dir = path.posix.dirname(from); if (dir === ".") dir = "";
  for (let i = 1; i < dots; i++) dir = path.posix.dirname(dir) === "." ? "" : path.posix.dirname(dir);
  const base = mod ? path.posix.join(dir, mod.replace(/\./g, "/")) : dir;
  return fileSet.has(base + ".py") ? base + ".py" : fileSet.has(base + "/__init__.py") ? base + "/__init__.py" : null;
}

// Swift: index of type declarations (files in the same module use each other's types without import)
const swiftTypes = new Map();   // type name -> [files]
const SWIFT_DECL = /^[ \t]*(?:@[\w.]+(?:\([^)]*\))?\s+)*(?:(?:public|internal|private|fileprivate|open|final|indirect|nonisolated|package)\s+)*(?:class|struct|enum|protocol|actor|typealias)\s+([A-Z][A-Za-z0-9_]*)/gm;
const stripSwift = s => s.replace(/\/\*[\s\S]*?\*\//g, " ").replace(/\/\/[^\n]*/g, " ").replace(/"(?:\\.|[^"\\\n])*"/g, '""');
for (const p of files) if (p.endsWith(".swift")) {
  for (const m of stripSwift(text.get(p)).matchAll(SWIFT_DECL)) { if (!swiftTypes.has(m[1])) swiftTypes.set(m[1], []); if (!swiftTypes.get(m[1]).includes(p)) swiftTypes.get(m[1]).push(p); }
}
// Go: module paths from go.mod
const goMods = all.filter(p => p.endsWith("go.mod")).map(p => { try { const m = fs.readFileSync(path.join(repo, p), "utf8").match(/^module\s+(\S+)/m); return m ? { dir: path.dirname(p) === "." ? "" : path.dirname(p), mod: m[1] } : null; } catch { return null; } }).filter(Boolean);

// ---------- File by file: layer, references, external services, markers ----------
const F = new Map();   // path -> info
const fileEdges = new Map();   // "a\u0000b" -> {n, names:Map}
let unresolvedRel = 0, resolvedRel = 0;
const addEdge = (a, b, name) => {
  if (!b || a === b) return;
  const k = a + "\u0000" + b;
  let e = fileEdges.get(k); if (!e) fileEdges.set(k, e = { a, b, n: 0, names: new Map() });
  e.n++; if (name) e.names.set(name, (e.names.get(name) || 0) + 1);
};
// A marker counts only right after a comment opener (// /* * # -- <!--), so the word inside a string or a UI label doesn't.
// The opener itself must be outside a string on its line (test data can write a comment as a string), and `--` must
// not be part of a row of dashes. Strings are followed per line only; in Rust `'` also starts a lifetime, so it is no quote there.
// A lone quote earlier on the line (an apostrophe in markup text, a Rust '"') hides a real comment after it, so the count
// can come out low. A marker on a line inside a string that spans lines (a template literal, a triple-quoted string), or
// a JavaScript private field named with one of the marker words, is counted, so it can also come out high.
const TODO_RE = /(?:\/\/+|\/\*+|^[ \t]*\*+|#+|(?<!-)--(?!-)|<!--)[ \t]*\b(TODO|FIXME|HACK|XXX)\b/g;
const inString = (line, at, quotes) => {
  let q = null;
  for (let i = 0; i < at; i++) {
    const ch = line[i];
    if (q) { if (ch === "\\") i++; else if (ch === q) q = null; }
    else if (quotes.includes(ch)) q = ch;
  }
  return q !== null;
};
const countTodo = (src, ext) => {
  if (!src) return 0;
  const quotes = ext === ".rs" ? "\"`" : "\"'`";
  let n = 0;
  for (const line of src.split("\n")) for (const m of line.matchAll(TODO_RE)) if (!inString(line, m.index, quotes)) n++;
  return n;
};
for (const p of files) {
  const src = text.get(p), ext = path.extname(p).toLowerCase();
  const [layer, why] = classify(p, src);
  const info = { p, layer, why, loc: src ? src.split("\n").filter(l => l.trim()).length : 0, todo: countTodo(src, ext), svc: new Map(), c: 0, f: 0, s: 0, last: 0, fixes: [] };
  F.set(p, info);
  const useSvc = (sv, how) => { if (sv) info.svc.set(sv[0], { name: sv[1], kind: sv[2], how }); };
  if (WEB_EXT.has(ext)) {
    const res = [
      [/(?:^|[\s;])import\s+(type\s+)?([\w$*{}\s,]+?)\s+from\s*['"]([^'"]+)['"]/g, 3, 2],
      [/(?:^|[\s;])export\s+(?:type\s+)?(\*(?:\s+as\s+\w+)?|\{[^}]*\})\s+from\s*['"]([^'"]+)['"]/g, 2, 1],
      [/(?:^|[\s;])import\s*['"]([^'"]+)['"]/g, 1, 0],
      [/\bimport\(\s*['"]([^'"]+)['"]\s*\)/g, 1, 0],
      [/\brequire\(\s*['"]([^'"]+)['"]\s*\)/g, 1, 0],
    ];
    for (const [re, si, ni] of res) for (const m of src.matchAll(re)) {
      const spec = m[si];
      if (/\.(css|scss|sass|less|svg|png|jpe?g|gif|webp|json|md|html|txt|wasm)(\?.*)?$/i.test(spec)) continue;
      const names = ni ? m[ni].replace(/\btype\b|[{}*]/g, " ").split(",").map(x => x.trim().split(/\s+as\s+/)[0].trim()).filter(x => /^[A-Za-z_$][\w$]*$/.test(x)) : [];
      const r = resolveJS(p, spec);
      if (r.file) { names.length ? names.forEach(n => addEdge(p, r.file, n)) : addEdge(p, r.file, null); if (spec.startsWith(".")) resolvedRel++; }
      else if (r.pkg) useSvc(serviceFor(r.pkg), `依赖包 ${r.pkg}`);
      else if (spec.startsWith(".")) unresolvedRel++;
    }
  } else if (ext === ".py") {
    // Python's own sqlite3 comes with the language: not a service, unlike the npm package of that name.
    const usePy = (mod) => { const top = mod.split(".")[0]; if (top !== "sqlite3") useSvc(serviceFor(mod) || serviceFor(top), `依赖包 ${top}`); };
    for (const m of src.matchAll(/^[ \t]*from\s+(\.*)([\w.]*)\s+import\s+\(?([^\n#]+)/gm)) {
      const dots = m[1].length, mod = m[2];
      const names = m[3].replace(/[()\\]/g, "").split(",").map(x => x.trim().split(/\s+as\s+/)[0].trim()).filter(x => /^\w+$/.test(x));
      if (dots) {
        if (mod) { const f = pyRel(p, dots, mod); if (f) { names.forEach(n => addEdge(p, f, n)); resolvedRel++; } else unresolvedRel++; }
        else for (const n of names) { const f = pyRel(p, dots, n) || pyRel(p, dots, ""); if (f) { addEdge(p, f, n); resolvedRel++; } else unresolvedRel++; }
        continue;
      }
      const f = resolvePyAbs(p, mod);
      if (f) names.forEach(n => addEdge(p, f, n)); else usePy(mod);
    }
    for (const m of src.matchAll(/^[ \t]*import\s+([\w.]+(?:\s+as\s+\w+)?(?:\s*,\s*[\w.]+(?:\s+as\s+\w+)?)*)/gm)) {
      for (const part of m[1].split(",")) {
        const mod = part.trim().split(/\s+as\s+/)[0];
        const f = resolvePyAbs(p, mod);
        if (f) addEdge(p, f, mod.split(".").pop()); else usePy(mod);
      }
    }
  } else if (ext === ".swift") {
    const clean = stripSwift(src);
    for (const m of clean.matchAll(/^\s*(?:@testable\s+)?import\s+(?:class\s+|struct\s+|enum\s+|func\s+)?([A-Za-z_]\w*)/gm)) useSvc(serviceFor(m[1].toLowerCase()), `模块 ${m[1]}`);
    const own = new Set();
    for (const m of clean.matchAll(SWIFT_DECL)) own.add(m[1]);
    const seen = new Set();
    for (const m of clean.matchAll(/\b[A-Z][A-Za-z0-9_]*\b/g)) {
      const t = m[0]; if (own.has(t) || seen.has(t)) continue; seen.add(t);
      const decl = swiftTypes.get(t); if (!decl) continue;
      const target = decl.length === 1 ? decl[0] : decl.slice().sort((a, b) => sharedPrefix(b, p) - sharedPrefix(a, p))[0];
      addEdge(p, target, t);
    }
  } else if (ext === ".go") {
    const specs = [...src.matchAll(/^\s*import\s+(?:\w+\s+)?"([^"]+)"/gm)].map(m => m[1]);
    for (const b of src.matchAll(/^\s*import\s*\(([\s\S]*?)\)/gm)) for (const m of b[1].matchAll(/"([^"]+)"/g)) specs.push(m[1]);
    for (const spec of specs) {
      const gm = goMods.find(g => spec === g.mod || spec.startsWith(g.mod + "/"));
      if (gm) {
        const dir = norm(path.posix.join(gm.dir, spec.slice(gm.mod.length + 1)));
        const target = files.find(f => path.posix.dirname(f) === dir && f.endsWith(".go") && !f.endsWith("_test.go"));
        if (target) addEdge(p, target, spec.split("/").pop());
      } else if (spec.includes(".")) useSvc(serviceFor(spec), `依赖包 ${spec}`);
    }
  }
  for (const m of src.matchAll(URL_RE)) {
    const host = m[1].toLowerCase();
    if (NOT_SERVICE_HOST.test(host)) continue;
    info.svc.set("host:" + host, { name: host, kind: "接口地址", how: "代码里直接调用这个地址" });
  }
}

// ---------- Commits in the last 56 days: change counts, bug fixes, security ----------
// Bug fix: when there is a conventional-commit prefix, the prefix decides (fix/hotfix are; feat, docs, chore, refactor and the like aren't); security, Chinese prefixes and no prefix are judged by keywords.
// The keywords don't include a bare "bug": it would also count "debug".
// A revert (git's `Revert "…"`, or a `revert:` prefix) undoes a change rather than fixing anything, even when it undoes a fix.
const FIX_KW = /\bfix(e[sd]|ing)?\b|\bhotfix\b|\bbug(s|fix(es)?)?\b|\bpatch\b|修复|修正|缺陷|报错|修了/i;
const CONV_RE = /^([A-Za-z]+)(\([^)]*\))?!?\s*[:：]/;
const REVERT_RE = /^revert\s+"/i;
const NOT_FIX_TYPES = new Set(["feat", "feature", "docs", "doc", "style", "refactor", "perf", "test", "tests", "chore", "build", "ci", "deps", "lint", "infra", "release", "revert"]);
const isFix = (subj) => {
  if (REVERT_RE.test(subj.trim())) return false;
  const m = CONV_RE.exec(subj.trim()); const t = m && m[1].toLowerCase();
  if (t === "fix" || t === "hotfix" || t === "bugfix") return true;
  if (t && NOT_FIX_TYPES.has(t)) return false;
  return FIX_KW.test(subj);
};
const SEC_RE = /secur|vuln|\bcve\b|\bxss\b|csrf|inject|\bssrf\b|\brce\b|安全|漏洞|越权|泄露|注入|鉴权绕过/i;
// Commits in the last 56 days, and which files each one touched (by today's paths).
// The window filters by commit time (--since-as-filter, available since git 2.37): --since stops reading at an old commit with a wrong date and misses commits further back that are still inside the window; older git falls back to --since.
// Across renames: going from newest to oldest, record "old path → today's path", so commits from before a rename are also counted on today's file.
const recentCommits = () => {
  const args = (since) => ["log", since, "-M", "--no-merges", "--name-status", "--format=%x1e%H%x1f%ct%x1f%s"];
  let log;
  try { log = execFileSync("git", ["-C", repo, "-c", "core.quotepath=off", ...args(`--since-as-filter=${CUTOFF}`)], { encoding: "utf8", maxBuffer: 512 << 20, stdio: ["ignore", "pipe", "ignore"] }); }
  catch { log = git(...args(`--since=${CUTOFF}`)); }
  const now = new Map(); const cur = (p) => now.get(p) ?? p;
  const out = [];
  for (const rec of log.split("\x1e").slice(1)) {
    const lines = rec.split("\n"); const [h, ct, subj = ""] = lines[0].split("\x1f");
    const paths = new Set();
    for (const l of lines.slice(1)) {
      const parts = l.split("\t"); if (parts.length < 2) continue;
      if (parts[0][0] === "R" && parts.length >= 3) { const p = cur(parts[2]); now.set(parts[1], p); paths.add(p); }
      else paths.add(cur(parts[parts.length - 1]));
    }
    out.push({ h, t: Number(ct), subj, paths: [...paths] });
  }
  return out;
};
let recent = [];
try { recent = recentCommits(); } catch {}
// A commit cherry-picked with -x whose original is in the window too (the original came in later with a merge) is the
// same change twice: only the original is counted. Picks without -x leave no trace short of comparing patches, which
// would read every commit's diff, so they still count twice.
try {
  const inWindow = new Set(recent.map(c => c.h));
  const args = (since) => ["log", since, "--no-merges", "--grep=cherry picked from commit", "--format=%x1e%H%x1f%b"];
  let log;
  try { log = execFileSync("git", ["-C", repo, ...args(`--since-as-filter=${CUTOFF}`)], { encoding: "utf8", maxBuffer: 64 << 20, stdio: ["ignore", "pipe", "ignore"] }); }
  catch { log = git(...args(`--since=${CUTOFF}`)); }
  const twice = new Set();
  for (const rec of log.split("\x1e").slice(1)) {
    const [h, body = ""] = rec.split("\x1f");
    for (const m of body.matchAll(/\(cherry picked from commit ([0-9a-f]{40})\)/g)) if (inWindow.has(m[1]) && m[1] !== h) twice.add(h);
  }
  if (twice.size) recent = recent.filter(c => !twice.has(c.h));
} catch {}
// How many of those days the counts cover: a repository whose first commit is inside the window has only that many days of history.
let span = DAYS;
try {
  const older = git("rev-list", "-1", `--before=${CUTOFF}`, "HEAD").trim();
  if (!older && recent.length) span = Math.max(1, Math.min(DAYS, Math.ceil((NOW - Math.min(...recent.map(c => c.t))) / 86400)));
} catch {}
for (const { h, t, subj, paths } of recent) {
  const fix = isFix(subj), sec = SEC_RE.test(subj);
  for (const p of paths) {
    const info = F.get(p); if (!info) continue;
    info.c++; if (fix) { info.f++; if (info.fixes.length < 3) info.fixes.push([h.slice(0, 8), subj.slice(0, 100), t]); } if (sec) info.s++; if (t > info.last) info.last = t;
  }
}

// ---------- Folder tree + merging single-child folders ----------
const nodes = new Map();   // id -> node
const mk = (id, kind) => {
  if (nodes.has(id)) return nodes.get(id);
  const n = { id, name: id ? id.split("/").pop() : path.basename(repo), kind, parent: null, kids: [], files: [] };
  nodes.set(id, n); return n;
};
mk("", "root");
for (const p of files) {
  const segs = p.split("/");
  let parent = nodes.get("");
  for (let i = 1; i < segs.length; i++) {
    const id = segs.slice(0, i).join("/");
    const isNew = !nodes.has(id);
    const n = mk(id, "dir");
    if (isNew) { n.parent = parent.id; parent.kids.push(id); }
    parent = n;
  }
  const f = mk(p, "file"); f.parent = parent.id; parent.kids.push(p); parent.files.push(p);
}
for (const [dir, s] of systems) { const n = nodes.get(dir); if (n && n.kind !== "file") { n.system = s; if (dir) n.kind = "system"; } }
// Merging: a folder with no code files and only one subfolder is merged with that subfolder into one block (the display name keeps the subsystem name, or is written as a/b)
const collapse = (id) => {
  const n = nodes.get(id);
  n.kids = n.kids.map(k => {
    let c = nodes.get(k); if (c.kind === "file") return k;
    let label = c.name, sys = c.system, kind = c.kind, top = c.id;
    while (c.files.length === 0 && c.kids.length === 1 && nodes.get(c.kids[0]).kind !== "file") {
      const next = nodes.get(c.kids[0]);
      label = sys ? label : label + "/" + next.name;
      sys = sys || next.system; if (next.kind === "system") kind = "system";
      nodes.delete(c.id); c = next;
    }
    if (c.id !== top) { c.name = label; c.system = sys; c.kind = kind === "system" ? "system" : c.kind; c.parent = id; }
    return c.id;
  });
  for (const k of n.kids) if (nodes.get(k).kind !== "file") collapse(k);
};
collapse("");
// Going down from the root, levels with only one child block are skipped (for example a repository with only Sources/App)
let start = "";
while (true) { const n = nodes.get(start); if (n.kids.length === 1 && nodes.get(n.kids[0]).kind !== "file") start = n.kids[0]; else break; }

// ---------- Totals: each block's size, layer, changes, services ----------
const ancestors = (id) => { const out = []; let n = nodes.get(id); while (n && n.parent !== null) { out.push(n.parent); n = nodes.get(n.parent); } return out; };
const under = (id) => { const n = nodes.get(id); return n.kind === "file" ? [id] : n.kids.flatMap(under); };
const fileLeaves = new Map();
for (const [id, n] of nodes) {
  const leaves = n.kind === "file" ? [id] : under(id); fileLeaves.set(id, leaves);
  const mix = Object.create(null), why = Object.create(null), svc = Object.create(null), lang = Object.create(null); let loc = 0, todo = 0, c = 0, f = 0, s = 0, last = 0, tests = 0; const fixes = [];
  for (const p of leaves) {
    const i = F.get(p); loc += i.loc; todo += i.todo; c += i.c; f += i.f; s += i.s; last = Math.max(last, i.last);
    if (i.layer === "T") tests++;
    const l = lang[langOf(p)] ||= [0, 0]; l[0]++; l[1] += i.loc;
    mix[i.layer] = (mix[i.layer] || 0) + Math.max(i.loc, 1);
    why[i.why] = (why[i.why] || 0) + 1;
    // A service only a test file calls is not one the block uses.
    if (i.layer !== "T") for (const [k, v] of i.svc) { svc[k] ||= { name: v.name, kind: v.kind, how: v.how, files: 0 }; svc[k].files++; }
    fixes.push(...i.fixes);
  }
  const nonTest = Object.entries(mix).filter(([k]) => k !== "T").sort((a, b) => b[1] - a[1]);
  n.layer = n.kind === "file" ? F.get(id).layer : (nonTest[0] || ["T"])[0];
  Object.assign(n, { fileCount: leaves.length, testFiles: tests, loc, todo, churn: c, fixCommits: f, secCommits: s, lastChange: last, mix,
    lang: Object.entries(lang).map(([k, v]) => [k, v[0], v[1]]).sort((a, b) => b[2] - a[2] || b[1] - a[1]),
    why: Object.entries(why).sort((a, b) => b[1] - a[1]).slice(0, 4), services: svc,
    recentFixes: fixes.sort((a, b) => b[2] - a[2]).filter((x, i, a) => a.findIndex(y => y[0] === x[0]) === i).slice(0, 5) });
}
// The change count is "the number of commits that touched this block", so one commit touching several files counts once: recount at folder level, deduplicated by commit
try {
  const perNode = new Map();
  for (const { subj, paths } of recent) {
    const touched = new Set();
    for (const p of paths) { if (!F.has(p) || !nodes.has(p)) continue; touched.add(p); for (const a of ancestors(p)) touched.add(a); }
    const fix = isFix(subj), sec = SEC_RE.test(subj);
    for (const id of touched) { const v = perNode.get(id) || [0, 0, 0]; v[0]++; if (fix) v[1]++; if (sec) v[2]++; perNode.set(id, v); }
  }
  for (const [id, n] of nodes) { const v = perNode.get(id) || [0, 0, 0]; n.churn = v[0]; n.fixCommits = v[1]; n.secCommits = v[2]; }
} catch {}

// The newest commit in the window that changed a code file on the map, by today's paths, and how many newer commits
// changed none (docs, settings, deleted files). null when no commit in the window changed code on the map.
const LAST_FILES = 200;
let last = null;
{
  let skipped = 0;
  for (const { h, t, subj, paths } of recent) {
    const files = paths.filter(p => F.has(p) && nodes.has(p)).sort();
    if (!files.length) { skipped++; continue; }
    last = { h: h.slice(0, 8), t, subj: subj.slice(0, 100), files: files.slice(0, LAST_FILES), more: Math.max(0, files.length - LAST_FILES), skipped };
    break;
  }
}

// ---------- Links: each file-level reference is drawn only at the level where its two ends separate ----------
const parentChain = (id) => [id, ...ancestors(id)];
const levelEdges = new Map();   // parentId -> Map("a>b" -> edge)
for (const [id, n] of nodes) { n.out = Object.create(null); n.inn = Object.create(null); }
let edgeCount = 0;
for (const e of fileEdges.values()) {
  if (!nodes.has(e.a) || !nodes.has(e.b)) continue;
  edgeCount++;
  const ca = parentChain(e.a), cb = new Set(parentChain(e.b));
  const lca = ca.find(x => cb.has(x));
  const ia = ca.indexOf(lca), sideA = ca[ia - 1];
  const chainB = parentChain(e.b); const sideB = chainB[chainB.indexOf(lca) - 1];
  const key = sideA + ">" + sideB;
  if (!levelEdges.has(lca)) levelEdges.set(lca, new Map());
  const m = levelEdges.get(lca);
  let le = m.get(key); if (!le) m.set(key, le = { a: sideA, b: sideB, n: 0, t: 0, names: new Map(), pairs: [] });
  le.n += e.n;
  if (nodes.get(e.a).layer === "T") le.t += e.n;   // links referenced only by tests are drawn faded in the interface
  for (const [nm, c] of e.names) le.names.set(nm, (le.names.get(nm) || 0) + c);
  if (le.pairs.length < 4) le.pairs.push([e.a, e.b]);
  // Crossing in and out: every ancestor of a (below lca) gets an "outgoing" link pointing to the block on b's side at the lca level
  for (const x of ca.slice(0, ia)) { const o = nodes.get(x).out; o[sideB] = (o[sideB] || 0) + e.n; }
  for (const x of chainB.slice(0, chainB.indexOf(lca))) { const o = nodes.get(x).inn; o[sideA] = (o[sideA] || 0) + e.n; }
}

// ---------- Overview: when the top level has only a few big packages, split the big blocks level by level until real modules show ----------
// If the top level drew only first-level folders and gave each package its majority layer, a large system's services, db, routes level would be invisible and the back-end row would stay empty.
// Method: each time, split the largest block by one level, until every remaining block is smaller than
// 6% of all files (the threshold is never below 30 files) or one more split would make more than 36 blocks. Only "folders that hold modules" are split: the name itself isn't a module name (db,
// services, components, routes, lib and the like are modules and aren't split, except subsystems with their own manifest file), and the subfolders hold 60% or more of the files; with only one subfolder, 80% or more
// (that is how wrapper folders such as src and packages/x get passed through).
// Tests and tools aren't split, and neither are folders with many loose files, so one level never spreads into hundreds of blocks.
// The split-out blocks are real folders and open like any other block; the links at this level are re-totaled from file-level references, so references across packages can be drawn too.
let overview;
{
  const top = nodes.get(start);
  const total = top.fileCount;
  const minFiles = Math.max(30, Math.ceil(total * 0.06));
  const MAX_BLOCKS = 36;
  const isFile = k => nodes.get(k).kind === "file";
  const blocks = ids => ids.filter(k => !isFile(k)).length + (ids.some(isFile) ? 1 : 0);   // loose files count as one block
  let members = [...top.kids];
  for (;;) {
    const holdsModules = n => {
      const nm = n.name.toLowerCase().split("/").pop();
      // Subsystems with their own manifest file are containers and aren't judged by name
      if (n.kind !== "system" && (BACK.has(nm) || MID.has(nm) || FRONT.has(nm) || TOOL.has(nm))) return false;
      const sub = n.kids.filter(c => !isFile(c)), share = sub.reduce((t, c) => t + nodes.get(c).fileCount, 0) / Math.max(1, n.fileCount);
      return sub.length >= 2 ? share >= 0.6 : sub.length === 1 && share >= 0.8;
    };
    const cand = members.filter(k => { const n = nodes.get(k); return !isFile(k) && n.layer !== "T" && n.layer !== "O" && n.fileCount >= minFiles && holdsModules(n); })
      .sort((x, y) => nodes.get(y).fileCount - nodes.get(x).fileCount || (x < y ? -1 : 1));
    const k = cand.find(k => blocks(members.flatMap(m => m === k ? nodes.get(k).kids : [m])) <= MAX_BLOCKS);
    if (!k) break;
    members = members.flatMap(m => m === k ? nodes.get(k).kids : [m]);
  }
  if (members.length !== top.kids.length || members.some((k, i) => k !== top.kids[i])) {
    const memberOf = new Map();
    for (const k of members) for (const f of fileLeaves.get(k)) memberOf.set(f, k);
    const agg = new Map();
    for (const e of fileEdges.values()) {
      const a = memberOf.get(e.a), b = memberOf.get(e.b);
      if (!a || !b || a === b) continue;
      let le = agg.get(a + ">" + b); if (!le) agg.set(a + ">" + b, le = { a, b, n: 0, t: 0, names: new Map(), pairs: [] });
      le.n += e.n;
      if (nodes.get(e.a).layer === "T") le.t += e.n;
      for (const [nm, c] of e.names) le.names.set(nm, (le.names.get(nm) || 0) + c);
      if (le.pairs.length < 4) le.pairs.push([e.a, e.b]);
    }
    overview = { focus: start, kids: members,
      edges: [...agg.values()].map(x => ({ a: x.a, b: x.b, n: x.n, t: x.t, names: [...x.names.entries()].sort((p, q) => q[1] - p[1]).slice(0, 5).map(y => y[0]), pairs: x.pairs })) };
  }
}

// ---------- Output ----------
const outNodes = Object.create(null);
for (const [id, n] of nodes) {
  const le = levelEdges.get(id);
  outNodes[id] = {
    name: n.name, kind: n.kind, parent: n.parent, kids: n.kids, layer: n.layer,
    desc: n.system?.desc || undefined,
    files: n.fileCount, tests: n.testFiles, loc: n.loc, todo: n.todo, churn: n.churn, fix: n.fixCommits, sec: n.secCommits, last: n.lastChange || undefined,
    mix: n.mix, lang: n.kind === "file" ? undefined : n.lang, why: n.why, svc: Object.keys(n.services).length ? n.services : undefined,
    fixes: n.recentFixes.length ? n.recentFixes : undefined,
    out: Object.keys(n.out).length ? n.out : undefined, inn: Object.keys(n.inn).length ? n.inn : undefined,
    edges: le ? [...le.values()].map(x => ({ a: x.a, b: x.b, n: x.n, t: x.t, names: [...x.names.entries()].sort((p, q) => q[1] - p[1]).slice(0, 5).map(y => y[0]), pairs: x.pairs })) : undefined,
  };
}
// Output format version: the board analyses a repository again when its cache has a lower one. It goes up when a key
// the board reads changes meaning or goes away. An added key keeps it: the board checks for that key itself. `last` is such a key, always
// written (null when there is none), so output without it is analysed again.
const result = {
  version: 2, head, generatedAt: new Date().toISOString(), days: DAYS, span, last,
  stats: { codeFiles: files.length, fileEdges: edgeCount, relImportsResolved: resolvedRel, relImportsUnresolved: unresolvedRel, ms: Date.now() - t0 },
  start, overview, nodes: outNodes,
};
fs.mkdirSync(path.dirname(OUT), { recursive: true });
fs.writeFileSync(OUT + ".tmp", JSON.stringify(result));
fs.renameSync(OUT + ".tmp", OUT);
