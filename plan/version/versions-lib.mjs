// ============================================================
// versions-lib.mjs — reads the version contract (docs/versions.json) and does the calculations on it
// ------------------------------------------------------------
// Everything is worked out from the file + git; nobody has to fill in numbers by hand.
//
// The core idea: the board doesn't trust "what the file says now", only
//   the snapshot from the approval commit + the difference each later commit made + whether each difference has an owner-approved record.
//   · Approval snapshot: the first commit in which this version appears as active/released + approved_on
//   · Commit-by-commit comparison: each commit after the snapshot (and, last, the working tree) is compared with the one before; a changed clause needs a matching change record
//   · Change records: each entry of changes[] carries by (who approved it) + source (the owner's own words); entries are only added, never removed
//   · Denominator: the item count at approval + items added with approval; cutting an item needs approval, and an unapproved cut still counts as unfinished
//   · Acceptance: accepted needs evidence + accept_source (the owner's own words)
//   · Extension: only through extend, once per version, at most rules.max_extend_days days, and every remaining item needs a reopen record
//   · File broken / deleted / ignored by .gitignore / never committed → red; not treated as "no contract"
// The full rules are in version-rules.md. No dependencies.
// ============================================================
import { readFileSync, existsSync } from "node:fs";
import { dirname, join, resolve } from "node:path";
import { execSync } from "node:child_process";
import { checkPlan, usesPlanning, STATE_ZH, STATE_TO_STATUS, FLIGHT_STATES } from "./plan-check.mjs";

export const DEFAULT_RULES = { cycle_days: 14, max_items: 7, max_extend_days: 3 };
export const VERSIONS_REL = "docs/versions.json";
export const CHANGE_KINDS = ["add", "cut", "extend", "edit", "reopen", "rebaseline", "cancel", "release", "ack"];
// depends_on / needs / moscow: planning-layer fields; changing them after approval also needs an edit record. In a contract without them both sides are empty, so the comparison is unaffected
const ITEM_FIELDS = ["title", "accept", "paths", "optional", "checks", "issues", "depends_on", "needs", "moscow"];
const VERSION_FIELDS = ["title", "goal", "not_doing", "risks"];
const LOCKED_FIELDS = ["deadline", "start", "rules", "mode", "status", "id", "approved_on"];
const DRIFT_WARN = 0.25, DRIFT_BAD = 0.5, DRIFT_MIN_COMMITS = 5;
const STALE_DAYS = 7, STALE_COMMITS = 15;
const WIP_MAX = 1, SCATTER_ITEMS = 4; // one item at a time; touching ≥4 items within 7 days = a little of everything
const GIT_TIMEOUT = 30000;

// ---- Plain-language names (English enum values never appear on the page) ----
export const ZH = {
  status: { draft: "草稿", active: "进行中", released: "已发布", cancelled: "已取消" },
  item: { todo: "未开始", doing: "在做", done: "AI 说做完了", accepted: "已验收", blocked: "卡住", cut: "已砍掉" },
  mode: { building: "开发中", maintenance: "维护期", paused: "暂停" },
  kind: { add: "加项", cut: "砍项", extend: "延期", edit: "改条款", reopen: "打回返工", rebaseline: "重新定版", cancel: "取消这一版", release: "发布收尾", ack: "你确认过" },
  field: { title: "标题", goal: "目标", not_doing: "不做清单", risks: "风险", accept: "验收步骤", paths: "相关文件", optional: "可有可无标记", checks: "自动检查", issues: "关联的严重问题",
    deadline: "到期日", start: "开工日", rules: "规则", mode: "项目模式", status: "状态", id: "编号", approved_on: "定版日",
    depends_on: "依赖的条目", needs: "要的环境前提", moscow: "优先级 (必须 / 应该 / 可以 / 这版不做)" },
  rule: { cycle_days: "一版默认天数", max_items: "一版最多几项", max_extend_days: "延期最多几天" },
};
const zh = (map, k) => (ZH[map] && ZH[map][k]) || k || "空";
// Plain-language version status: the 9-state wording when state is written, otherwise the four of status
const stZh = (v) => (v.state && STATE_ZH[v.state]) || zh("status", v.status);

const run = (c, d) => execSync(c, { cwd: d, encoding: "utf8", stdio: ["ignore", "pipe", "ignore"], maxBuffer: 64 * 1024 * 1024, timeout: GIT_TIMEOUT }).trim();
const sh = (c, d) => { try { return run(c, d); } catch { return ""; } };
const clean = (s) => String(s == null ? "" : s).replace(/[<>]/g, "").trim();
const trunc = (s, n) => { s = clean(s); return s.length > n ? s.slice(0, n - 1) + "…" : s; };
// Only real dates count (one in the right format that isn't on the calendar, such as a month past 12 or a day its month does not have, doesn't)
const isDate = (s) => {
  s = String(s || ""); if (!/^\d{4}-\d{2}-\d{2}$/.test(s)) return false;
  const [y, m, d] = s.split("-").map(Number); const t = new Date(y, m - 1, d);
  return t.getFullYear() === y && t.getMonth() === m - 1 && t.getDate() === d;
};
const ONLINE_STATES = ["没上线", "已撤回", "藏起来了", "已上线但不完整"];
const KNOWN_FIELDS = new Set([...VERSION_FIELDS, ...ITEM_FIELDS, ...LOCKED_FIELDS]);
// Local date minus n days → YYYY-MM-DD (toISOString can't be used: it is UTC, so in time zones east of UTC it gives the day before in the local early-morning hours)
export const localDateMinus = (ymd, n) => { const d = new Date(ymd + "T00:00:00"); d.setDate(d.getDate() - n); return `${d.getFullYear()}-${String(d.getMonth() + 1).padStart(2, "0")}-${String(d.getDate()).padStart(2, "0")}`; };
const dayNum = (s) => Math.round(new Date(s + "T00:00:00").getTime() / 86400000);
const LV = { ok: 0, info: 0, warn: 1, bad: 2 };
const worse = (a, b) => ((LV[b] || 0) > (LV[a] || 0) ? b : a);
const eqv = (a, b) => JSON.stringify(a) === JSON.stringify(b);
const sortKeys = (o) => (o && typeof o === "object" && !Array.isArray(o)) ? Object.keys(o).sort().reduce((r, k) => (r[k] = sortKeys(o[k]), r), {}) : o;

// ---- Commit classification ----
const RE_INCIDENT = /\bP-?[01]\b|hotfix|incident|事故|止血|stopgap|回滚|\brevert\b|紧急/i;
const RE_DOCS = /^(docs|doc)(\(|:|!)|^chore\((release|changelog|log)\)|交接|发布记录/i;
const RE_ITEM_REF = /[\[(（#]\s*([A-Z]{1,3}\d{1,3})\s*[\])）]?/g;

export function classifyCommit(subject, itemIds) {
  const refs = [];
  for (const m of String(subject).matchAll(RE_ITEM_REF)) if (itemIds.has(m[1])) refs.push(m[1]);
  if (refs.length) return { kind: "planned", refs };
  // Check for docs first: "writing docs about an incident" (docs(p1): …) is record-keeping overhead, not incident handling
  if (RE_DOCS.test(subject)) return { kind: "docs", refs };
  if (RE_INCIDENT.test(subject)) return { kind: "incident", refs };
  return { kind: "unplanned", refs };
}

// Commits on the current branch after since
function commitsSince(dir, since) {
  // Only the current branch counts (the same basis as the board's other commit counts; --branches would count one change cherry-picked onto several branches more than once)
  const out = sh(`git log HEAD --since='${since} 00:00' --format='%h|%cd|%s' --date=format:'%Y-%m-%d' -n 3000`, dir);
  if (!out) return [];
  return out.split("\n").map(l => { const [h, date, ...m] = l.replace(/^'|'$/g, "").split("|"); return { h, date, msg: m.join("|") }; });
}

export function commitMix(dir, since, itemIds, todayStr) {
  const list = commitsSince(dir, since);
  const by = { planned: 0, unplanned: 0, incident: 0, docs: 0 };
  const by7 = { planned: 0, unplanned: 0, incident: 0, docs: 0 };
  const perItem = {}; const unplannedSamples = [];
  const t = dayNum(todayStr);
  for (const c of list) {
    const k = classifyCommit(c.msg, itemIds);
    by[k.kind]++;
    if (t - dayNum(c.date) < 7) by7[k.kind]++;
    for (const r of k.refs) (perItem[r] = perItem[r] || []).push({ date: c.date, msg: trunc(c.msg, 66) });
    if (k.kind === "unplanned" && unplannedSamples.length < 10) unplannedSamples.push({ date: c.date, msg: trunc(c.msg, 66) });
  }
  const ratio = (o) => (o.planned + o.unplanned) ? o.unplanned / (o.planned + o.unplanned) : 0;
  return { total: list.length, by, by7, drift: ratio(by), drift7: ratio(by7), relevant7: by7.planned + by7.unplanned, perItem, unplannedSamples, since };
}

// ---- Reading the file, checking its structure ----
function structureError(data) {
  if (!data || typeof data !== "object" || Array.isArray(data)) return "整个文件应该是一个 { … } 对象";
  if (!Array.isArray(data.versions)) return "缺少 versions 列表, 或者它不是列表";
  if (data.rules != null && (typeof data.rules !== "object" || Array.isArray(data.rules))) return "rules 应该是 { … } 对象";
  if (data.parking_lot != null && !Array.isArray(data.parking_lot)) return "parking_lot 应该是列表";
  for (const [i, p] of (data.parking_lot || []).entries()) if (!p || typeof p !== "object" || Array.isArray(p)) return `停车场第 ${i + 1} 条不是 { … } 对象`;
  const vids = new Set();
  for (const [i, v] of data.versions.entries()) {
    if (!v || typeof v !== "object" || Array.isArray(v)) return `第 ${i + 1} 个版本不是 { … } 对象`;
    const vid = clean(v.id);
    if (!vid) return `第 ${i + 1} 个版本没有编号`;
    if (vids.has(vid)) return `有两个版本都叫 ${vid}; 版本编号只能用一次`;
    vids.add(vid);
    if (v.items != null && !Array.isArray(v.items)) return `${vid} 的 items 应该是列表`;
    if (v.changes != null && !Array.isArray(v.changes)) return `${vid} 的 changes 应该是列表`;
    const iids = new Set();
    for (const x of (v.items || [])) {
      if (!x || typeof x !== "object" || Array.isArray(x) || !clean(x.id)) return `${vid} 里有一项没有编号`;
      // Two items with the same id: a sneaked-in item would take over the original item's identity, and both the denominator and "approved additions" would come out wrong
      if (iids.has(clean(x.id))) return `${vid} 里有两项都叫 ${clean(x.id)}; 每项编号只能用一次`;
      iids.add(clean(x.id));
    }
    for (const x of (v.changes || [])) if (!x || typeof x !== "object" || Array.isArray(x)) return `${vid} 的改动记录里有一条不是 { … } 对象`;
  }
  return null;
}
function jsonErrorText(raw, e) {
  const m = String(e && e.message || "").match(/position (\d+)/);
  const line = m ? raw.slice(0, +m[1]).split("\n").length : null;
  return `文件不是合法的 JSON${line ? ` (大约在第 ${line} 行)` : ""}, 多半是少了逗号、引号或括号`;
}

// The whole git history of versions.json (oldest to newest), read by a single git cat-file --batch process
//   --first-parent: follows only the current line of development. When two lines each change the contract and are then merged, the other line's intermediate states
//     aren't taken as "this side was changed back" (a false red); if the merge takes the other line's whole file and wipes out this side's records, the merge step itself still shows up in the comparison
//   %ad (author date): rebase changes the commit date but not the author date; both are equally easy to forge, so using the author date loses no protection against forgery
//   read: false = git could not give the history (no git on this computer, or a repository it can't read). That is not an empty history: nothing that rests on the commits may be concluded from it. One exception: when git gave not a single line of history and there is no versions.json either, the repository counts as having no contract (loadVersions)
function readHistory(dir) {
  let log;
  try { log = run(`git log HEAD --first-parent --reverse --format=%H%x09%ad --date=format:%Y-%m-%d -- '${VERSIONS_REL}'`, dir); } catch { return { rows: [], read: hasNoCommits(dir) }; }
  if (!log) return { rows: [], read: true };
  const rows = log.split("\n").filter(Boolean).map(l => { const [sha, date] = l.split("\t"); return { sha, date }; });
  let buf;
  try {
    buf = execSync("git cat-file --batch", { cwd: dir, input: rows.map(r => `${r.sha}:${VERSIONS_REL}`).join("\n") + "\n", maxBuffer: 512 * 1024 * 1024, timeout: GIT_TIMEOUT, stdio: ["pipe", "pipe", "ignore"] });
  } catch { for (const r of rows) r.state = "unreadable"; return { rows, read: false }; }
  let pos = 0;
  for (const r of rows) {
    const nl = buf.indexOf(10, pos);
    if (nl < 0) { r.state = "unreadable"; continue; }
    const head = buf.subarray(pos, nl).toString("utf8"); pos = nl + 1;
    const m = head.match(/^\S+ blob (\d+)$/);
    if (!m) { r.state = "deleted"; continue; }       // "<sha>:<path> missing" = the file isn't in this commit
    const size = +m[1]; const raw = buf.subarray(pos, pos + size).toString("utf8"); pos += size + 1;
    try { r.data = JSON.parse(raw); r.state = structureError(r.data) ? "broken" : "ok"; } catch { r.state = "broken"; }
  }
  return { rows, read: true };
}
// When git gives no history: true when there is none (no repository here, or one without a commit yet), false when it is there and could not be read.
// Whether there is a repository is looked up without git: a .git in the folder or in one above it
function hasNoCommits(dir) {
  try { run("git rev-parse --git-dir", dir); } catch {
    for (let d = resolve(dir); ; d = dirname(d)) { if (existsSync(join(d, ".git"))) return false; if (d === dirname(d)) return true; }
  }
  try { run("git rev-parse -q --verify HEAD", dir); return false; } catch { return true; }
}
function isIgnored(dir) {
  try { execSync(`git check-ignore -q '${VERSIONS_REL}'`, { cwd: dir, stdio: "ignore", timeout: GIT_TIMEOUT }); return true; } catch { return false; }
}

// ---- Normalizing ----
const normVal = (x) => Array.isArray(x) ? x.map(clean) : (typeof x === "boolean" ? x : (x == null ? null : clean(x)));
const normItem = (it) => ({
  id: clean(it.id), title: clean(it.title), status: clean(it.status || "todo"), accept: Array.isArray(it.accept) ? it.accept.map(clean) : [], optional: !!it.optional,
  paths: Array.isArray(it.paths) ? it.paths.map(clean) : [], added_on: clean(it.added_on), done_on: clean(it.done_on), accepted_on: clean(it.accepted_on),
  evidence: clean(it.evidence), accept_source: clean(it.accept_source), note: clean(it.note),
  checks: Array.isArray(it.checks) ? it.checks.map(clean).filter(Boolean) : [], issues: Array.isArray(it.issues) ? it.issues.map(clean).filter(Boolean) : [],
  depends_on: Array.isArray(it.depends_on) ? it.depends_on.map(clean).filter(Boolean) : [], needs: Array.isArray(it.needs) ? it.needs.map(clean).filter(Boolean) : [], moscow: clean(it.moscow),
});
const normChange = (c) => ({
  on: clean(c.on), kind: clean(c.kind), item: clean(c.item), field: clean(c.field), new_value: c.new_value === undefined ? null : normVal(c.new_value),
  new_deadline: clean(c.new_deadline), reason: clean(c.reason), by: clean(c.by), source: clean(c.source), to: clean(c.to), online_state: clean(c.online_state), finding: clean(c.finding),
});
// When a version has state (the 9 states) but no status, the state is mapped to the four of status as in version-rules.md, section 11, and the other rules stay the same;
// when both are written, status wins (a mismatch is reported red separately). A version with only status is taken as written
// "Paused or withdrawn" comes in two kinds: stopped partway through rollout = not finished shipping, counted as active; withdrawn only after release (a library marked YANKED, an app pulled) = a released version, counted as released.
// Otherwise the allowed move "released → paused or withdrawn" would be reported red as "status changed after approval". It checks whether history ever reached released
const stateStatus = (v) => {
  const st = clean(v && v.state);
  if (st === "paused" && Array.isArray(v.history) && v.history.some(h => h && clean(h.state) === "released")) return "released";
  return STATE_TO_STATUS[st] || st;
};
const effStatus = (v) => clean(v && v.status) || stateStatus(v);
const normVersion = (v) => ({
  id: clean(v.id), title: clean(v.title), goal: clean(v.goal), status: effStatus(v), state: clean(v.state), hotfix: v.hotfix === true, approved_on: clean(v.approved_on), start: clean(v.start), deadline: clean(v.deadline),
  not_doing: Array.isArray(v.not_doing) ? v.not_doing.map(clean) : [], risks: Array.isArray(v.risks) ? v.risks.map(clean) : [],
  items: (v.items || []).map(normItem), changes: (v.changes || []).map(normChange),
  review: v.review && typeof v.review === "object" ? { through: Number.isInteger(v.review.through) ? v.review.through : 0, on: clean(v.review.on), source: clean(v.review.source) } : null,
  release: v.release && typeof v.release === "object" ? { on: clean(v.release.on), tag: clean(v.release.tag), notes: clean(v.release.notes) } : null, retro: clean(v.retro),
});
const topOf = (data) => ({ rules: JSON.stringify(sortKeys(data.rules || {})), mode: ["building", "maintenance", "paused"].includes(data.mode) ? data.mode : "building" });
const findV = (data, id) => (data && Array.isArray(data.versions) ? data.versions.find(x => x && clean(x.id) === id) : null);
const recKey = (c) => JSON.stringify([c.on, c.kind, c.item, c.field, c.new_value, c.new_deadline, c.reason, c.by, c.source, c.to, c.online_state, c.finding]);
// Confirmation code: the id of the commit where the violation happened (first 7 characters) + the kind of violation. A violation not yet committed has no code, so a confirmation can only come after the violation;
// because the code carries that commit, an AI can't write a confirmation in advance to "waive" a violation that happens later
const h6 = (str) => { let h = 5381; for (let i = 0; i < str.length; i++) h = ((h * 33) ^ str.charCodeAt(i)) >>> 0; return h.toString(36).padStart(6, "0").slice(-6); };
const ackKey = (sha, ...parts) => (sha && sha !== "WORKTREE") ? [sha.slice(0, 7), ...parts.filter(Boolean)].join("-") : "";
const UNREAD = "UNREAD"; // stands where a commit's id would, when the history could not be read
const legal = (c) => !!(c.by && c.source);
const isApproved = (v) => v && isDate(clean(v.approved_on)) && ["active", "released"].includes(effStatus(v));
const fmtVal = (x) => Array.isArray(x) ? x.join(" / ") : (typeof x === "boolean" ? (x ? "是" : "否") : (x || "空"));

// Quality-gate fields may only be added to, never removed from: adding an automatic check or a linked serious problem tightens things and needs no approval from you; only removing or changing one needs an edit record
// The same goes for dependencies and environment prerequisites: waiting on one more thing is tightening; removing a dependency amounts to allowing an early start, so it needs your approval
const TIGHTEN_ONLY = new Set(["checks", "issues", "depends_on", "needs"]);
const tightened = (f, now, prev) => TIGHTEN_ONLY.has(f) && Array.isArray(now) && (prev == null || (Array.isArray(prev) && prev.every(x => now.includes(x))));
// Whether an item counts as delivered: done needs evidence; accepted needs evidence + the owner's own words
const itemDone = (it) => (it.status === "done" && !!it.evidence) || (it.status === "accepted" && !!it.evidence && !!it.accept_source);

// ---- Commit-by-commit comparison: previous → this one; a changed clause needs a matching change record ----
function stepDiff(prevTop, p, top, c, newRecs, at, F0) {
  const date = at.date;
  // Everything the commit-by-commit comparison finds is "a past violation that can't be undone": each carries a confirmation code, and once the owner confirms it, it is no longer marked red
  const F = (level, kind, text, item, sub) => F0(level, kind, text, item, ackKey(at.sha, kind, item, sub));
  const wasActive = p.status === "active";
  if (c.start !== p.start) F("bad", "start", `开工日被改了 (${p.start || "空"} → ${c.start || "空"}, ${date})`);
  if (c.deadline !== p.deadline) F("bad", "deadline", `到期日被直接改了 (${p.deadline || "空"} → ${c.deadline || "空"}, ${date}); 到期日只能用「延期」记录改, 原日期要保留`);
  if (c.approved_on !== p.approved_on) F("bad", "approved_on", `定版日被改了 (${p.approved_on} → ${c.approved_on || "空"}, ${date})`);
  if (wasActive && top.rules !== prevTop.rules) F("bad", "rules", `版本进行中改了规则 (${date}); 规则要改, 请改在下一版`);
  if (wasActive && c.status === "active" && top.mode !== prevTop.mode) F("bad", "mode", `版本进行中把项目改成了「${zh("mode", top.mode)}」(${date}); 要停下这一版, 请用「取消这一版」记录`);
  if (c.status !== p.status) {
    if (c.status === "cancelled") { if (!c.changes.some(x => x.kind === "cancel" && legal(x))) F("bad", "status", `被改成「已取消」, 没有你批准的取消记录 (${date})`); }
    else if (c.status === "released") { if (!c.changes.some(x => x.kind === "release" && legal(x))) F("bad", "status", `被改成「已发布」, 没有你批准的发布记录 (${date})`); }
    else F("bad", "status", `状态从「${zh("status", p.status)}」改成了「${zh("status", c.status)}」(${date}), 定版后不能这样改`);
  }
  // A released / cancelled version is a historical record: changing its items afterwards (say, turning an unfinished one into accepted) amounts to rewriting history
  if (["released", "cancelled"].includes(p.status) && !eqv(c.items, p.items))
    F("bad", "frozen", `这一版已经${zh("status", p.status)}, ${date} 又改了里面的项; 结束了的版本不能再改`);
  const covered = (item, field, value) => newRecs.some(x => x.kind === "edit" && legal(x) && x.item === item && x.field === field && eqv(x.new_value, value));
  for (const f of VERSION_FIELDS) if (!eqv(c[f], p[f]) && !covered("", f, c[f])) F("bad", "clause", `这一版的${zh("field", f)}被改了, 没有你批准的改条款记录 (${date})`, "", f);
  const pm = new Map(p.items.map(x => [x.id, x])), cm = new Map(c.items.map(x => [x.id, x]));
  for (const [id, pi] of pm) if (!cm.has(id)) F("bad", "removed", `${id}「${pi.title}」从清单里删掉了 (${date}); 不做了要标「砍掉」并记录, 不能删`, id);
  for (const [id, ci] of cm) {
    const pi = pm.get(id); if (!pi) continue;
    const wasDone = pi.status === "done" || pi.status === "accepted";
    // "Loosening the acceptance steps + marking done" in the same commit also counts as finished: otherwise the clause change would only be yellow and the marking done would go through unnoticed
    const finished = wasDone || ci.status === "done" || ci.status === "accepted";
    for (const f of ITEM_FIELDS) if (!eqv(ci[f], pi[f]) && !tightened(f, ci[f], pi[f]) && !covered(id, f, ci[f])) F(finished ? "bad" : "warn", "clause", `${id} 的${zh("field", f)}被改了, 没有你批准的改条款记录 (${date})${finished ? "; 这一项已经标了完成" : ""}`, id, f);
    if (wasDone && ["todo", "doing", "blocked"].includes(ci.status) && !newRecs.some(x => x.kind === "reopen" && x.item === id && legal(x)))
      F("warn", "reopen", `${id} 从「${zh("item", pi.status)}」改回了「${zh("item", ci.status)}」, 没有你的打回记录 (${date})`, id);
  }
  for (const x of newRecs) if (x.kind === "edit" && LOCKED_FIELDS.includes(x.field)) F("bad", "locked", `用「改条款」记录改了${zh("field", x.field)} (${date}); 这一条不能这样改`, "", x.field);
}

// ---- One version: snapshot + commit-by-commit comparison + progress ----
function analyzeVersion(vid, seq, rules, todayStr, parkingIds) {
  const findings = [];
  const F = (level, kind, text, item, key) => findings.push({ level, kind, text, item: item || "", key: key || "" });
  const snapIdx = seq.findIndex(r => isApproved(findV(r.data, vid)));
  if (snapIdx < 0) return null;
  const snapRow = seq[snapIdx];
  // The history could not be read: the file as it is now stands for the approval snapshot, and only what the file itself shows is judged
  const unread = snapRow.sha === UNREAD;
  let base = normVersion(findV(snapRow.data, vid));
  if (base.approved_on > todayStr) F("bad", "approved_future", `定版日写成了 ${base.approved_on}, 比今天还晚; 定版日只能是你真正批准的那一天`);
  for (const f of ["deadline", "start"]) if (base[f] && !isDate(base[f])) F("bad", "bad_date", `${zh("field", f)}「${trunc(base[f], 20)}」不是日历上真实存在的日期`, "", ackKey(snapRow.sha, "bad_date", f));
  // Approval not committed / committed late; neither is known when the history could not be read
  if (snapRow.worktree && !unread) {
    const lag = dayNum(todayStr) - dayNum(base.approved_on);
    if (lag <= 1) F("warn", "uncommitted", "定版还没提交; 定版要单独一个提交, 当天提交");
    else F("bad", "uncommitted", `定版 ${lag} 天了还没提交, 看板没法核对定版时的条款`);
  } else if (!unread && dayNum(snapRow.date) - dayNum(base.approved_on) > 1) {
    F("warn", "late", `定版晚提交 ${dayNum(snapRow.date) - dayNum(base.approved_on)} 天 (定版日 ${base.approved_on}, 提交 ${snapRow.date}); 定版要当天提交`, "", ackKey(snapRow.sha, "late"));
  }
  const firstSeen = new Map(); const firstSha = new Map(); const ever = new Set(base.changes.map(recKey));
  for (const c of base.changes) { firstSeen.set(recKey(c), snapRow.date); firstSha.set(recKey(c), snapRow.sha); }
  let rebaselines = 0; let baseDate = snapRow.date;
  let prev = base, prevTop = topOf(snapRow.data), cur = base;
  // Review: only a review with your own words and a date counts; what it covers is "those records themselves" (by content) that were the first `through` records at that commit,
  // not a position number, so neither writing a large number in advance nor inserting new records at the front can cover up new records
  let reviewed = new Set(), lastRev = "";
  const takeReview = (v) => {
    const r = v.review; if (!r || !r.source || !isDate(r.on)) return;
    const k = JSON.stringify(r); if (k === lastRev) return; lastRev = k;
    reviewed = new Set(v.changes.slice(0, Math.max(0, Math.min(r.through, v.changes.length))).map(recKey));
  };
  takeReview(base);
  // How things stood at the moment of the extension: "every remaining item has a reopen record" is judged as of the extension day, not after the AI has finished things later
  let extSnap = base.changes.some(x => x.kind === "extend" && legal(x)) ? { v: base, date: snapRow.date, sha: snapRow.sha } : null;
  // The first commit in which it appears as "released": the confirmation code for "released before everything was in" hangs on it
  let relSha = base.status === "released" ? snapRow.sha : "";
  let goneOn = "";
  for (let i = snapIdx + 1; i < seq.length; i++) {
    const row = seq[i]; const raw = findV(row.data, vid);
    // This version is missing from some commit in between (say its id was changed and then changed back): record red, skip that commit, and compare the next one with the state before it vanished
    if (!raw) { if (!goneOn) { goneOn = row.date; F("bad", "vanished", `${vid} 在 ${row.date} 的提交里从合同中消失过, 后来又出现; 定过版的版本不能拿掉或改编号`, "", ackKey(row.sha, "vanished")); } continue; }
    const cv = normVersion(raw); const top = topOf(row.data);
    const prevKeys = new Set(prev.changes.map(recKey));
    const newRecs = cv.changes.filter(x => !prevKeys.has(recKey(x)));
    for (const x of newRecs) { const k = recKey(x); if (!firstSeen.has(k)) { firstSeen.set(k, row.date); firstSha.set(k, row.sha); } ever.add(k); }
    stepDiff(prevTop, prev, top, cv, newRecs, row, F);
    if (!relSha && cv.status === "released") relSha = row.sha;
    if (newRecs.some(x => x.kind === "rebaseline" && legal(x))) { rebaselines++; base = cv; baseDate = row.date; }
    if (!extSnap && newRecs.some(x => x.kind === "extend" && legal(x))) extSnap = { v: cv, date: row.worktree ? "还没提交的这次修改" : row.date, sha: row.sha };
    takeReview(cv);
    prev = cv; prevTop = top; cur = cv;
  }
  const curKeys = new Set(cur.changes.map(recKey));
  const lost = [...ever].filter(k => !curKeys.has(k));
  if (lost.length) F("bad", "lost", `删掉了 ${lost.length} 条旧的改动记录; 改动记录只增不删`);

  // Denominator = the items at approval (or at the latest valid re-baseline) + items added with approval
  const baseIds = new Set(base.items.map(x => x.id));
  const addIds = new Set(cur.changes.filter(x => x.kind === "add" && legal(x)).map(x => x.item));
  const unapprovedAdds = cur.items.filter(x => !baseIds.has(x.id) && !addIds.has(x.id));
  for (const x of unapprovedAdds) F("bad", "unapproved", `定版后加了 ${x.id}「${x.title}」, 没有你的批准记录`, x.id);
  const scope = cur.items.filter(x => baseIds.has(x.id) || addIds.has(x.id));
  const cutRecs = cur.changes.filter(x => x.kind === "cut");
  const legalCut = (id) => cutRecs.some(x => x.item === id && legal(x));
  const draftIds = new Set(parkingIds.drafts);
  const cutDetail = [];
  for (const x of cur.items.filter(y => y.status === "cut")) {
    if (!legalCut(x.id)) { F("bad", "cut", `${x.id}「${x.title}」标成了砍掉, 没有你批准的砍项记录; 这一项仍算没完成`, x.id); continue; }
    const rec = cutRecs.filter(y => y.item === x.id && legal(y)).pop();
    const toOk = rec.to && (draftIds.has(rec.to) || parkingIds.parking.has(rec.to));
    if (!rec.to || !toOk) F("warn", "cut_to", `${x.id} 砍掉后挪去哪没写清 (${rec.to ? `「${rec.to}」不是现有的草稿版本或停车场编号` : "没写"})`, x.id);
    if (!rec.online_state) F("warn", "cut_online", `${x.id} 砍掉时没写线上状态 (没上线 / 已撤回 / 藏起来了 / 已上线但不完整)`, x.id);
    else if (!ONLINE_STATES.includes(rec.online_state)) F("warn", "cut_online", `${x.id} 砍掉时写的线上状态「${trunc(rec.online_state, 20)}」看不懂; 只能是 没上线 / 已撤回 / 藏起来了 / 已上线但不完整`, x.id);
    cutDetail.push({ id: x.id, to: rec.to, online_state: rec.online_state });
  }
  const isOut = (x) => x.status === "cut" && legalCut(x.id);
  const delivered = scope.filter(x => !isOut(x) && itemDone(x));
  const unfinished = scope.filter(x => !isOut(x) && !itemDone(x));
  for (const x of cur.items.filter(y => y.status === "accepted" && (!y.evidence || !y.accept_source)))
    F("bad", "accept", `${x.id} 标成了已验收, 但${!x.evidence ? "没有证据" : ""}${!x.evidence && !x.accept_source ? "、" : ""}${!x.accept_source ? "没有记下你验收时的原话" : ""}; 只有你能验收`, x.id);
  for (const x of cur.items.filter(y => !ZH.item[y.status])) F("warn", "status_unknown", `${x.id} 的状态「${trunc(x.status, 20)}」看不懂; 只能是 未开始 / 在做 / AI 说做完了 / 已验收 / 卡住 / 已砍掉`, x.id);
  const noEvidence = cur.items.filter(x => x.status === "done" && !x.evidence);
  const awaiting = cur.items.filter(x => x.status === "done" && x.evidence);
  const blocked = cur.items.filter(x => x.status === "blocked");
  const live = cur.items.filter(x => !isOut(x));

  // Extension: only through extend; once per version; at most max_extend_days days; every remaining unfinished item needs a reopen record
  const extends_ = cur.changes.filter(x => x.kind === "extend");
  let deadline = base.deadline;
  if (extends_.length) {
    const shaOf = (x) => firstSha.get(recKey(x)) || "";
    for (const x of extends_.filter(y => !legal(y))) F("bad", "extend", `延期到 ${x.new_deadline || "?"} 没有你的批准记录 (缺批准人或原话)`, "", ackKey(shaOf(x), "extend", "unsourced", x.new_deadline));
    if (extends_.length > 1) F("bad", "extend", `延期了 ${extends_.length} 次; 一个版本只能延一次`, "", ackKey(shaOf(extends_[extends_.length - 1]), "extend", "count", String(extends_.length)));
    const first = extends_.find(y => legal(y) && isDate(y.new_deadline));
    if (first) {
      const days = isDate(base.deadline) ? dayNum(first.new_deadline) - dayNum(base.deadline) : 0;
      if (days > rules.max_extend_days) F("bad", "extend", `延期 ${days} 天, 超过上限 ${rules.max_extend_days} 天`, "", ackKey(shaOf(first), "extend", "over", String(days)));
      // Judged as of the moment of the extension: every item unfinished at that time needs your reopen record. Finishing it afterwards can't make a non-compliant extension compliant
      const sv = extSnap ? extSnap.v : cur;
      const addAt = new Set(sv.changes.filter(y => y.kind === "add" && legal(y)).map(y => y.item));
      const cutAt = (id) => sv.changes.some(y => y.kind === "cut" && y.item === id && legal(y));
      const openAt = sv.items.filter(y => (baseIds.has(y.id) || addAt.has(y.id)) && !(y.status === "cut" && cutAt(y.id)) && !itemDone(y));
      const reopenIds = new Set(sv.changes.filter(y => y.kind === "reopen" && legal(y)).map(y => y.item));
      const noReopen = openAt.filter(y => !reopenIds.has(y.id));
      if (noReopen.length && !unread) F("bad", "extend", `延期时 (${extSnap ? extSnap.date : "现在"}) ${noReopen.map(y => y.id).join("、")} 还没完成, 也没有你的打回记录; 只能为你打回的返工延期, AI 自己没做完的只能收尾`, "", ackKey(extSnap ? extSnap.sha : "", "extend", "noreopen"));
      deadline = first.new_deadline;
    }
  }

  // Change records → for the owner to review
  let rbN = 0;
  const changesView = cur.changes.map((x, i) => {
    let state = "ok";
    if (!CHANGE_KINDS.includes(x.kind)) state = "unknown";
    else if (!legal(x)) state = "unsourced";
    else if (x.kind === "edit" && LOCKED_FIELDS.includes(x.field)) state = "locked";
    else if (x.kind === "edit" && !KNOWN_FIELDS.has(x.field)) state = "badfield";
    const n = x.kind === "rebaseline" ? ++rbN : 0;
    let what = "";
    if (x.kind === "extend") what = `到期日 → ${x.new_deadline || "?"}`;
    else if (x.kind === "edit") what = KNOWN_FIELDS.has(x.field) ? `${zh("field", x.field)} → ${fmtVal(x.new_value)}` : `改的是看不懂的字段「${trunc(x.field || "空", 20)}」`;
    else if (x.kind === "cut") what = [x.to ? `挪到 ${x.to}` : "", x.online_state ? `线上: ${ONLINE_STATES.includes(x.online_state) ? x.online_state : "看不懂"}` : ""].filter(Boolean).join(" · ");
    return { i, on: x.on, kind: x.kind, kind_zh: zh("kind", x.kind) + (n ? ` (第 ${n} 次)` : ""), item: x.item, what, reason: x.reason, by: x.by, source: x.source, state,
      finding: x.finding, pending: !reviewed.has(recKey(x)), first_seen: firstSeen.get(recKey(x)) || "" };
  });
  const nondefault = nondefaultOf(rules);

  const snapCount = base.items.length;
  const addedCount = scope.length - base.items.filter(x => cur.items.some(y => y.id === x.id)).length;
  const progress = {
    done: delivered.length, total: scope.length, delivered: delivered.length, denom: scope.length, snapCount, addedCount, rebaselines, baseDate,
    cut: cur.items.filter(isOut).length, unfinished: unfinished.length, live: live.length,
    accepted: scope.filter(x => !isOut(x) && x.status === "accepted" && itemDone(x)).length,
    noEvidence: noEvidence.map(x => x.id), awaiting: awaiting.map(x => ({ id: x.id, title: x.title })), blocked: blocked.map(x => x.id),
    unapproved: unapprovedAdds.map(x => ({ id: x.id, title: x.title })), cutDetail,
    open: [...unfinished, ...awaiting.filter(x => scope.includes(x))].map(x => ({ id: x.id, title: x.title, status_zh: zh("item", x.status) })),
  };
  // Can be wrapped up: everything is delivered and the contract has no red violations (with violations the progress itself can't be trusted, so wrapping up isn't suggested)
  // ---- You confirmed ----
  // Released with things still missing: after release the items are frozen and can't be changed back; the code hangs on the first commit in which it appears as "released"
  const relKey = (cur.status === "released" && progress.open.length) ? ackKey(relSha, "release_open") : "";
  const relText = `标成了已发布, 但还有 ${progress.open.length} 项没完成或没验收`;
  // The record itself is wrong (unknown kind / missing the owner's words / doesn't match): records are only added, never removed, so a wrong one stays forever, and it too carries a confirmation code
  // The code is computed from the record's content (not its position): swapping two wrong records can't let the unconfirmed one take the place of the confirmed one
  const recKeyOf = (row) => { const k = recKey(cur.changes[row.i]); return ackKey(firstSha.get(k) || "", "rec", h6(k)); };
  const known = new Set(findings.map(f => f.key).filter(Boolean)); if (relKey) known.add(relKey);
  const recWarn = (row) => row.state === "unknown" || row.state === "badfield" || (row.state === "unsourced" && !["cut", "extend", "add"].includes(row.kind));
  for (const row of changesView) if (recWarn(row)) known.add(recKeyOf(row));
  // With the history unread the commit in a code can't be compared: a confirmation is matched by the rest of its code, and one that matches nothing may belong to a violation only the commits show
  const codeOf = (row) => unread ? UNREAD + row.finding.slice(7) : row.finding;
  for (const row of changesView) if (row.kind === "ack" && row.state === "ok" && !unread && !known.has(row.finding)) row.state = "ack_miss";
  for (const x of changesView.filter(y => y.state === "unknown")) F("warn", "kind", `有一条看不懂的改动记录 (类型「${trunc(x.kind, 20)}」)`, "", recKeyOf(x));
  for (const x of changesView.filter(y => y.state === "badfield")) F("warn", "kind", `有一条「改条款」记录改的字段看不懂, 不算数`, "", recKeyOf(x));
  for (const x of changesView.filter(y => y.state === "unsourced" && !["cut", "extend", "add"].includes(y.kind))) F("warn", "unsourced", `「${x.kind_zh}」记录 (${x.on || "无日期"}) 缺批准人或你的原话, 不算数`, "", recKeyOf(x));
  for (const x of changesView.filter(y => y.state === "ack_miss")) F("warn", "ack_miss", `有一条「你确认过」记录 (${x.on || "无日期"}) 对不上任何违规 (确认编号「${trunc(x.finding || "空", 40)}」), 不算数`, "", recKeyOf(x));
  // Taking effect: a confirmation with your own words and a matching code → that violation drops to "you confirmed" (kept in the data at level info; the board no longer lists it or counts it as red or yellow)
  const acks = new Map();
  for (const row of changesView) if (row.kind === "ack" && row.state === "ok" && !acks.has(codeOf(row))) acks.set(codeOf(row), { on: row.on, by: row.by, source: row.source });
  for (const f of findings) if (f.key && acks.has(f.key)) { f.acked = acks.get(f.key); f.was = f.level; f.level = "info"; }
  const relAcked = relKey && acks.has(relKey) ? acks.get(relKey) : null;
  for (const row of changesView) if (row.kind === "ack") {
    const tf = findings.find(f => f.key && f.key === codeOf(row));
    row.what = tf ? tf.text : (relKey && codeOf(row) === relKey ? relText : `确认编号「${trunc(row.finding || "空", 40)}」`);
  }
  if (unread) for (const f of findings) f.key = ""; // a code without a commit is no code to confirm with
  const pending = changesView.filter(y => y.pending);
  progress.closable = scope.length > 0 && unfinished.length === 0 && awaiting.length === 0
    && !findings.some(f => f.level === "bad" || f.kind === "cut_to" || f.kind === "cut_online");
  // Burn-up chart: at each commit (and the working tree), the scope line on the denominator basis + the delivered line
  const scopeIds = new Set(scope.map(x => x.id));
  const pts = new Map();
  for (let i = snapIdx; i < seq.length; i++) {
    const v = findV(seq[i].data, vid); if (!v) continue;
    const items = (v.items || []).map(normItem).filter(x => scopeIds.has(x.id));
    pts.set(seq[i].date, { date: seq[i].date, scope: items.length, done: items.filter(x => !(x.status === "cut" && legalCut(x.id)) && itemDone(x)).length });
  }
  const burnup = [...pts.values()].sort((a, b) => a.date < b.date ? -1 : 1);
  return { vid, v: cur, base, snapDate: snapRow.date, deadline, findings, progress, changesView, relKey: unread ? "" : relKey, relText, relAcked,
    review: { total: cur.changes.length, through: cur.changes.length - pending.length, pending: pending.length, on: cur.review ? cur.review.on : "", source: cur.review ? cur.review.source : "" }, nondefault, burnup };
}

// Rules that differ from the defaults (labeled on the page; unknown rules are flagged as they are, so they never take effect silently)
function nondefaultOf(rules) {
  return Object.keys(rules).filter(k => DEFAULT_RULES[k] === undefined || rules[k] !== DEFAULT_RULES[k])
    .map(k => ({ key: k, label: ZH.rule[k] || `看不懂的规则「${trunc(k, 20)}」(看板不会用它)`, value: rules[k], default: DEFAULT_RULES[k] === undefined ? "—" : DEFAULT_RULES[k] }));
}

// ---- One item at a time + quality gate ----
// "Done" isn't just the AI saying so: a linked serious problem still open → not done (a stopgap or awaiting your sign-off doesn't count as closed);
// an item in progress / done with no automatic check → yellow; the project's latest automatic check run (CI) failed → don't accept the done items yet;
// more than 1 item in progress at once → yellow; ≥4 items touched within 7 days → red (a little of everything, nothing finished)
export const ISSUE_CLOSED = "closed";
function qualityGate(an, mix, quality, todayStr) {
  const out = []; const F = (level, kind, text, item) => out.push({ level, kind, text, item: item || "" });
  const items = an.v.items.filter(x => x.status !== "cut");
  const issues = quality && quality.issues ? quality.issues : null; // Map: problem id → { tier, tier_zh }
  const failed = new Set();
  for (const x of items) {
    if (["doing", "done"].includes(x.status) && !x.checks.length) // accepted items aren't chased any more: your acceptance is the last gate
      F("warn", "nocheck", `${x.id} 没写自动检查 (测试命令或 CI; 确实不需要的写「不适用: 理由」), 没法判断做扎实了没有`, x.id);
    if (!x.issues.length) continue;
    if (!issues) { F("warn", "issue_nolist", `${x.id} 关联了严重问题 ${x.issues.join("、")}, 但这个项目没有严重问题清单, 看板没法核对`, x.id); continue; }
    const missing = x.issues.filter(id => !issues.has(id));
    if (missing.length) F("warn", "issue_missing", `${x.id} 关联的严重问题 ${missing.join("、")} 在问题清单里找不到`, x.id);
    const open = x.issues.filter(id => issues.has(id) && issues.get(id).tier !== ISSUE_CLOSED);
    if (open.length && itemDone(x)) {
      failed.add(x.id);
      const tiers = [...new Set(open.map(id => issues.get(id).tier_zh))];
      F("bad", "gate_issue", `${x.id} 标了完成, 但关联的 ${open.length} 个严重问题还没关 (${tiers.join("、")}), 不算完成`, x.id);
    }
  }
  const ci = quality && quality.ci;
  if (ci && ci.state === "fail") {
    const doneIds = items.filter(x => x.status === "done").map(x => x.id);
    F("warn", "ci_fail", `项目的自动检查最近一次没通过 (${(ci.failed || []).join("、") || "有检查失败"}${ci.date ? " · " + ci.date : ""})${doneIds.length ? `; ${doneIds.join("、")} 先别验收` : ""}`);
  }
  const doing = items.filter(x => x.status === "doing");
  if (doing.length > WIP_MAX) F("warn", "wip", `同时在做 ${doing.length} 项 (${doing.map(x => x.id).join("、")}); 规则: 一次只做一项, 上一项达标再开下一项`);
  const t = dayNum(todayStr); const per = (mix && mix.perItem) || {};
  const touched = Object.keys(per).filter(id => items.some(x => x.id === id) && per[id].some(c => t - dayNum(c.date) < 7)).sort();
  if (touched.length >= SCATTER_ITEMS) F("bad", "scatter", `最近 7 天动了 ${touched.length} 项 (${touched.join("、")}), 每样做一点; 规则: 一项达标再开下一项`);
  const p = { ...an.progress, gateFailed: [...failed] };
  if (failed.size) {
    p.delivered -= failed.size; p.done = p.delivered; p.unfinished += failed.size; p.closable = false;
    p.accepted -= an.v.items.filter(x => failed.has(x.id) && x.status === "accepted").length;
    p.open = [...p.open.filter(o => !failed.has(o.id)), ...an.v.items.filter(x => failed.has(x.id)).map(x => ({ id: x.id, title: x.title, status_zh: "关联的严重问题没关" }))];
  }
  return { findings: out, progress: p };
}

function versionHealth(an, mix, staleness, rules, todayStr) {
  const reasons = []; let level = "ok";
  const bump = (l, r, kind, extra) => { reasons.push({ level: l, text: r, kind: kind || "", ...(extra || {}) }); level = worse(level, l); };
  for (const f of an.findings) bump(f.level, f.text, f.kind, { key: f.key || "", acked: f.acked || null });
  const p = an.progress, dl = an.deadline, v = an.v;
  const t = dayNum(todayStr);
  let daysLeft = null, timeFrac = null;
  if (isDate(dl)) {
    daysLeft = dayNum(dl) - t;
    if (isDate(v.start)) { const span = Math.max(1, dayNum(dl) - dayNum(v.start)); timeFrac = Math.min(1, Math.max(0, (t - dayNum(v.start)) / span)); }
  } else bump("warn", "没有到期日", "deadline");
  const inPlay = p.denom - p.cut;
  const doneFrac = inPlay ? p.delivered / inPlay : 0;
  if (daysLeft != null && daysLeft < 0 && p.unfinished > 0) bump("bad", `已过到期日 ${-daysLeft} 天, 还有 ${p.unfinished} 项没完成`, "overdue");
  if (p.live > rules.max_items) bump("warn", `项数 ${p.live} 超过上限 ${rules.max_items}`, "max_items");
  if (mix && mix.relevant7 >= DRIFT_MIN_COMMITS) {
    // The window is the last 7 days, cut at the version's start; merge commits count with the rest.
    const days = isDate(mix.since) ? t - dayNum(mix.since) + 1 : 7;
    const said = `${days < 7 ? `这一版开始 ${days} 天来` : "最近 7 天"} ${Math.round(mix.drift7 * 100)}% 的功能提交不属于这一版 (合并提交也算)`;
    if (mix.drift7 > DRIFT_BAD) bump("bad", said, "drift");
    else if (mix.drift7 > DRIFT_WARN) bump("warn", said, "drift");
  }
  if (timeFrac != null && timeFrac > 0.3 && doneFrac < timeFrac - 0.25) bump("warn", `时间过了 ${Math.round(timeFrac * 100)}%, 交付 ${p.delivered}/${inPlay}`, "behind");
  if (p.noEvidence.length) bump("warn", `${p.noEvidence.length} 项标了完成但没有证据, 不算完成`, "evidence");
  if (p.blocked.length) bump("warn", `${p.blocked.length} 项卡住`, "blocked");
  if (an.review.pending) bump("warn", `定版后有 ${an.review.pending} 条改动你还没过目`, "review");
  if (staleness && staleness.stale) bump("warn", `版本合同 ${staleness.days} 天没更新, 之后有 ${staleness.commitsSince} 次提交`, "stale");
  reasons.sort((a, b) => (LV[b.level] || 0) - (LV[a.level] || 0));
  return { level, reasons, daysLeft, deadline: dl, timeFrac, doneFrac };
}

function stalenessOf(dir, todayStr) {
  const sha = sh(`git log -1 --first-parent --format='%H' -- '${VERSIONS_REL}'`, dir).replace(/'/g, "");
  if (!sha) return { committed: false, updated: "", commitsSince: 0, days: 0, stale: false };
  const updated = sh(`git log -1 --first-parent --format='%cd' --date=format:'%Y-%m-%d' -- '${VERSIONS_REL}'`, dir).replace(/'/g, "");
  const commitsSince = parseInt(sh(`git rev-list --count ${sha}..HEAD`, dir) || "0", 10);
  const days = dayNum(todayStr) - dayNum(updated);
  return { committed: true, updated, commitsSince, days, stale: days >= STALE_DAYS && commitsSince >= STALE_COMMITS };
}

// How many of the violations are "past violations that can't be undone" (with a confirmation code): tells the owner they can be confirmed; ones that can still be fixed now get no such hint
const ackHint = (list) => {
  const n = list.filter(x => x.key).length; if (!n) return "";
  return `${n === list.length ? (n === 1 ? "这一条是" : "这些都是") : `其中 ${n} 条是`}改不回来的历史记录: 看过觉得可以接受, 就跟 AI 说「这几条我知道了」, 原样记下你这句话后不再标红, 但会一直留在版本页上。`;
};
const viewItem = (x) => ({ id: x.id, title: x.title, status: x.status, status_zh: zh("item", x.status), accept: x.accept, optional: x.optional, paths: x.paths,
  added_on: x.added_on, done_on: x.done_on, accepted_on: x.accepted_on, evidence: x.evidence, accept_source: x.accept_source, note: x.note, checks: x.checks, issues: x.issues });
const viewDraft = (v) => ({ id: v.id, title: v.title, goal: v.goal, start: v.start, deadline: v.deadline, not_doing: v.not_doing, risks: v.risks, items: v.items.map(viewItem) });

// Shapes the planning-layer result the way the board and hooks need it: what can be done next, what is waiting, what needs you, how many lines, the forecast
function planningView(data, r) {
  const items = new Map(); for (const v of data.versions) for (const x of (v.items || [])) items.set(clean(x.id), x);
  const pre = new Map((Array.isArray(data.prereqs) ? data.prereqs : []).filter(e => e && typeof e === "object").map(e => [clean(e.id), e]));
  const cur = r.derived.find(d => d.version === r.current) || null;
  const name = (id) => trunc(items.has(id) ? items.get(id).title : id, 40);
  const counts = { bad: 0, warn: 0, info: 0 }; for (const f of r.findings) counts[f.level] = (counts[f.level] || 0) + 1;
  return {
    counts, findings: r.findings.map(f => ({ level: f.level, where: trunc(f.where, 30), text: trunc(f.text, 200) })),
    current: r.current,
    next: cur ? cur.ready.map(id => ({ id, title: name(id) })) : [],
    waiting: cur ? cur.waiting.map(w => ({ id: w.id, title: name(w.id),
      why: w.draft ? "这一版还没定版" : w.ahead ? `前面的版本 ${w.ahead} 先做完` : [...w.deps.map(d => `条目 ${d}`), ...w.needs.map(n => `${n}「${trunc((pre.get(n) || {}).title, 30)}」`)].join("、") })) : [],
    for_you: [...pre.values()].filter(e => clean(e.status) !== "ready").map(e => ({ id: clean(e.id), title: trunc(e.title, 40), owner: clean(e.owner), lead_days: Number.isFinite(e.lead_days) ? e.lead_days : null })),
    lines: data.versions.filter(v => clean(v.state) && (clean(v.state) === "dev" || FLIGHT_STATES.includes(clean(v.state))))
      .map(v => ({ id: clean(v.id), title: trunc(v.title, 30), state: clean(v.state), state_zh: STATE_ZH[clean(v.state)] || clean(v.state), hotfix: v.hotfix === true })),
    queue: r.queue.slice(0, 20), chain: r.globalChain, forecasts: r.forecasts,
  };
}

// Main entry: reads a repository's version contract and works out everything the board needs. No file and never committed → { present:false }.
// quality (optional, passed in by the board): { issues: Map problem id → { tier, tier_zh }, ci: { state, failed, date } }
export function loadVersions(dir, todayStr, windowDays = 14, quality = null) {
  const f = join(dir, VERSIONS_REL);
  const winStart = localDateMinus(todayStr, windowDays);
  const baseMix = () => commitMix(dir, winStart, new Set(), todayStr);
  const { rows: hist, read } = readHistory(dir);
  const fail = (extra) => ({ present: true, level: "bad", problems: [], mix: baseMix(), ...extra });
  if (!existsSync(f)) {
    if (!hist.length) {
      // The current line of development never had a contract, but another line does: this can't count as "no contract", otherwise working on a branched-off line would get around the contract
      if (sh(`git log --all -1 --format=%H -- '${VERSIONS_REL}'`, dir))
        return fail({ deleted: true, elsewhere: true, error: "现在所在的开发线上没有版本合同, 合同在另一条开发线上; 这条线上做的事, 看板没法核对属于哪一版" });
      return { present: false, mode: "none", mix: baseMix() };
    }
    const lastOk = [...hist].reverse().find(r => r.state === "ok");
    const delRow = hist[hist.length - 1].state === "deleted" ? hist[hist.length - 1] : null;
    return fail({ deleted: true, error: delRow ? `版本合同在 ${delRow.date} 的提交里被删除了` : `版本合同文件不见了 (上次提交是 ${lastOk ? lastOk.date : hist[hist.length - 1].date})` });
  }
  let raw; try { raw = readFileSync(f, "utf8"); } catch { return fail({ broken: true, error: "文件读不出来" }); }
  let data; try { data = JSON.parse(raw); } catch (e) { return fail({ broken: true, error: jsonErrorText(raw, e) }); }
  const se = structureError(data); if (se) return fail({ broken: true, error: `格式不对: ${se}` });

  const rules = { ...DEFAULT_RULES, ...(data.rules || {}) };
  const mode = topOf(data).mode;
  const problems = [];
  const P = (level, text, detail) => problems.push({ level, text, detail: detail || [] });
  if (isIgnored(dir)) P("bad", "版本合同被 .gitignore 忽略了 —— 它进不了 git, 看板没法核对历史。把它从 .gitignore 里去掉并提交。");
  if (!read) P("warn", "提交历史没读到, 定版以后的改动这次没核对");
  for (const k of Object.keys(data.rules || {})) if (!(k in DEFAULT_RULES)) P("warn", `规则里有一条看不懂的「${trunc(k, 20)}」, 看板不会用它; 只认 一版默认天数 / 一版最多几项 / 延期最多几天`);
  const seq = hist.filter(r => r.state === "ok");
  if (!seq.length || JSON.stringify(seq[seq.length - 1].data) !== JSON.stringify(data)) seq.push({ sha: read ? "WORKTREE" : UNREAD, date: todayStr, data, state: "ok", worktree: true });

  const versions = data.versions.map(normVersion);
  const curIds = new Set(versions.map(v => v.id));
  const everApproved = new Set(); for (const r of seq) for (const v of r.data.versions) if (isApproved(v)) everApproved.add(clean(v.id));
  for (const id of everApproved) if (!curIds.has(id)) P("bad", `${id} 定过版, 现在从合同里消失了`);
  const actives = versions.filter(v => v.status === "active");
  // Planning layer: if any version in the contract has a state, "how many lines" follows the 9-state rule (one in development + one on its way to release + one hotfix),
  // reported by plan-check; a contract written with status only keeps "at most 1 active"
  const stateMode = data.versions.some(v => clean(v.state));
  if (!stateMode && actives.length > 1) P("bad", `同时有 ${actives.length} 个进行中的版本 (规范: 最多 1 个)`);
  if (stateMode) for (const raw of data.versions) {
    const st = clean(raw.state), s0 = clean(raw.status);
    if (st && s0 && STATE_TO_STATUS[st] && stateStatus(raw) !== s0)
      P("bad", `${clean(raw.id)} 的 status 写的是「${zh("status", s0)}」, state 写的是「${STATE_ZH[st]}」, 两个对不上; 只写 state 就够了, status 删掉或改成对应的值`);
  }
  for (const v of actives) if (!isDate(v.approved_on)) P("bad", v.approved_on
    ? `${v.id} 是进行中, 但定版日「${trunc(v.approved_on, 20)}」不是真实日期; 看板没法核对`
    : `${v.id} 是进行中, 但没有定版日; 没定版就开工, 看板没法核对`);
  const parkingIds = { parking: new Set((data.parking_lot || []).map(x => clean(x && x.id)).filter(Boolean)), drafts: versions.filter(v => v.status === "draft").map(v => v.id) };

  // The version the board mainly shows: with status only = the only active one; with state = the one in development (hotfixes don't count), failing that the one on its way to release, and failing that the hotfix
  const active = !stateMode ? (actives[0] || null)
    : (actives.find(v => !v.hotfix && (v.state === "dev" || !v.state)) || actives.find(v => !v.hotfix && FLIGHT_STATES.includes(v.state)) || actives[0] || null);
  const analyses = {};
  for (const v of versions) { const an = analyzeVersion(v.id, seq, rules, todayStr, parkingIds); if (an) analyses[v.id] = an; }
  // Versions not in progress (released / cancelled): report violations; changes such as cancelling or releasing must be put in front of you too;
  // marked released with things still missing → say how many are missing (version-rules.md, section 7: every item must be accepted, or cut with your approval)
  const pendLine = (c) => `${c.on || "无日期"} ${c.kind_zh}${c.item ? " " + c.item : ""}${c.what ? " · " + c.what : ""}${c.state !== "ok" ? " · 不算数" : ""}`;
  for (const v of versions) {
    const an = analyses[v.id]; if (!an || (stateMode ? v === active : v.status === "active")) continue;
    const bads = an.findings.filter(x => x.level === "bad");
    if (bads.length) P("bad", `${v.id}「${v.title}」(${stZh(v)}) 有 ${bads.length} 处违反版本规则。${ackHint(bads)}`, bads.map(x => x.text));
    if (v.status === "released" && an.progress.open.length && !an.relAcked)
      P("warn", `${v.id}「${v.title}」标成了已发布, 但还有 ${an.progress.open.length} 项没完成或没验收, 也没经你批准砍掉 (交付 ${an.progress.delivered}/${an.progress.denom})`,
        an.progress.open.map(x => `${x.id} ${x.title} (${x.status_zh})`));
    if (an.review.pending)
      P("warn", `${v.id}「${v.title}」${stZh(v)}; 定版后有 ${an.review.pending} 条改动你还没过目。在版本页看一遍, 没问题就跟 AI 说「看过了」`,
        an.changesView.filter(c => c.pending).map(pendLine));
  }
  const staleness = stalenessOf(dir, todayStr);
  const activeIds = new Set(active ? active.items.map(x => x.id) : []);
  const allIds = new Set(); for (const v of versions) for (const x of v.items) allIds.add(x.id);
  const since = active && isDate(active.start) ? (active.start > winStart ? active.start : winStart) : winStart;
  const mix = commitMix(dir, since, activeIds.size ? activeIds : allIds, todayStr);
  let cur = null;
  if (active && analyses[active.id]) {
    const an0 = analyses[active.id];
    const gate = qualityGate(an0, mix, quality, todayStr);
    const an = { ...an0, progress: gate.progress, findings: [...an0.findings, ...gate.findings] };
    const health = versionHealth(an, mix, staleness, rules, todayStr);
    // The day an in-progress item started: the first commit carrying its id (empty when there is none)
    const sinceOf = (id) => { const l = mix.perItem[id] || []; return l.length ? l[l.length - 1].date : ""; };
    const items = an.v.items.map(x => ({ ...viewItem(x), commits: (mix.perItem[x.id] || []).slice(0, 6), since: x.status === "doing" ? sinceOf(x.id) : "",
      flags: an.findings.filter(fd => fd.item === x.id).map(fd => ({ level: fd.level, text: fd.text, acked: fd.acked || null })) }));
    cur = { id: an.v.id, title: an.v.title, goal: an.v.goal, start: an.v.start, deadline_original: an.base.deadline, approved_on: an.v.approved_on, snapDate: an.snapDate,
      not_doing: an.v.not_doing, risks: an.v.risks, items, changes: an.changesView, review: an.review, nondefault: an.nondefault, progress: an.progress, health, burnup: an.burnup,
      doing: items.filter(x => x.status === "doing").map(x => ({ id: x.id, title: x.title, since: x.since })) };
  } else if (active) {
    // Active but with no approval date: already reported red in problems above; this gives a minimal view
    cur = null;
  }
  const released = versions.filter(v => v.status === "released").map(v => {
    const an = analyses[v.id]; const p = an ? an.progress : null; const dl = an ? an.deadline : v.deadline;
    const late = (v.release && isDate(v.release.on) && isDate(dl)) ? dayNum(v.release.on) - dayNum(dl) : null;
    return { id: v.id, title: v.title, goal: v.goal, on: v.release ? v.release.on : "", tag: v.release ? v.release.tag : "", notes: v.release ? v.release.notes : "", late,
      changes: v.changes.length, delivered: p ? p.delivered : null, denom: p ? p.denom : null, cut: p ? p.cut : 0, open: p ? p.open.length : 0,
      pending: an ? an.review.pending : 0, retro: v.retro };
  });
  // Cancelled versions: stay on the page just like released ones, with the cancel record (who approved it, your own words), and never vanish silently
  const cancelled = versions.filter(v => v.status === "cancelled").map(v => {
    const an = analyses[v.id]; const p = an ? an.progress : null;
    const rec = v.changes.filter(x => x.kind === "cancel").pop() || null;
    return { id: v.id, title: v.title, goal: v.goal, on: rec ? rec.on : "", reason: rec ? rec.reason : "", by: rec ? rec.by : "", source: rec ? rec.source : "",
      approved: !!(rec && legal(rec)), delivered: p ? p.delivered : null, denom: p ? p.denom : null, cut: p ? p.cut : 0, pending: an ? an.review.pending : 0, changes: v.changes.length };
  });
  // Past violations the owner can confirm (with a confirmation code), listed for every version: the AI writes a "you confirmed" record using the code; confirmed ones stay listed here too
  const ackable = [];
  for (const v of versions) {
    const an = analyses[v.id]; if (!an) continue;
    for (const f of an.findings) if (f.key) ackable.push({ vid: v.id, key: f.key, level: f.was || f.level, text: f.text, acked: f.acked || null });
    if (an.relKey) ackable.push({ vid: v.id, key: an.relKey, level: "warn", text: an.relText, acked: an.relAcked || null });
  }
  const drafts = versions.filter(v => v.status === "draft");
  // Planning layer: when the contract uses phases, dependencies, prerequisites or the 9 states, run plan-check; reds and yellows are each rolled into one entry that goes into "needs your decision" and the health level
  // A contract with no planning-layer field skips this whole block, and the return value has no planning
  let planning = null;
  if (usesPlanning(data)) {
    try {
      const deadlines = {}; for (const [id, an] of Object.entries(analyses)) if (an.deadline) deadlines[id] = an.deadline;
      planning = planningView(data, checkPlan(data, { today: todayStr, contract: true, deadlines }));
      const bads = planning.findings.filter(x => x.level === "bad"), warns = planning.findings.filter(x => x.level === "warn");
      const line = (x) => `${x.where}  ${x.text}`;
      if (bads.length) P("bad", `规划有 ${bads.length} 处排不通或违反开工规则 (依赖、环境前提、阶段、版本状态)`, bads.map(line));
      if (warns.length) P("warn", `规划有 ${warns.length} 处要补或要留意`, warns.map(line));
    } catch (e) {
      P("bad", `规划部分读不懂 (${trunc(e && e.message, 60)}), 依赖和前提没法检查; 照 versions.schema.json 改正`);
      planning = { error: true };
    }
  }
  let level = "ok"; for (const p of problems) level = worse(level, p.level); if (cur) level = worse(level, cur.health.level);
  return {
    present: true, mode, mode_zh: zh("mode", mode), rules, nondefault: nondefaultOf(rules), product_goal: clean(data.product_goal), level, active: cur, cancelled,
    draft: drafts[0] ? { ...viewDraft(drafts[0]), count: drafts.length } : null, drafts: drafts.map(viewDraft),
    lastRelease: released.filter(r => isDate(r.on)).map(r => r.on).sort().pop() || "", released,
    parking: (data.parking_lot || []).map(p => ({ id: clean(p.id), on: clean(p.on), idea: clean(p.idea), from: clean(p.from), taken_into: clean(p.taken_into) })),
    mix, staleness, problems, ackable, committed: read ? hist.length > 0 : null,
    ...(planning ? { planning } : {}),
  };
}

