#!/usr/bin/env node
// ============================================================
// contract-status.mjs — where a project's version contract stands, as JSON
// ------------------------------------------------------------
// Used by the board; it can also be wired into an AI session's start and end hooks: the boundaries show at the start, a progress line prints at the end.
// The calculation is the board's own (versions-lib.mjs + system/p1-tiers.mjs), so the numbers in the conversation match the board's exactly.
// GitHub checks are not queried (that needs the network and is too slow); they only affect reminders, not the delivered count.
//
// Usage: node contract-status.mjs <project folder> [--today YYYY-MM-DD] [--classify "commit message"]
//   --classify: also classifies that commit message by the board's rules (which item / docs / incident response / off plan); the result is in the commit field
// On error it still only prints {"ok":false,"error":...} and exits 0, so that the board or hook calling it doesn't get stuck on an error.
// ============================================================
import { loadVersions, classifyCommit } from "./versions-lib.mjs";
import { p1IssueMap } from "../system/p1-tiers.mjs";

const args = process.argv.slice(2);
const dir = args.find((a, i) => !a.startsWith("--") && !["--today", "--classify"].includes(args[i - 1])) || process.cwd();
const ti = args.indexOf("--today");
const ci = args.indexOf("--classify");
const subject = ci >= 0 ? String(args[ci + 1] || "") : null;
const d = new Date();
const today = ti >= 0 && args[ti + 1] ? args[ti + 1]
  : `${d.getFullYear()}-${String(d.getMonth() + 1).padStart(2, "0")}-${String(d.getDate()).padStart(2, "0")}`;
const dayNum = (s) => Math.round(new Date(s + "T00:00:00").getTime() / 86400000);
const out = (o) => process.stdout.write(JSON.stringify(o) + "\n");
// What can be done next, what is waiting, what needs you, how many lines, the forecast, plus the 5 most urgent reds and yellows
const planningOut = (pl) => pl.error ? { error: true } : {
  red: pl.counts.bad || 0, yellow: pl.counts.warn || 0, current: pl.current,
  next: pl.next.slice(0, 5), waiting: pl.waiting.slice(0, 6), for_you: pl.for_you.slice(0, 5), lines: pl.lines,
  forecast: pl.forecasts[0] || null,
  top: pl.findings.filter(f => f.level !== "info").slice(0, 5).map(f => ({ level: f.level, text: `${f.where} ${f.text}` })),
};

try {
  const issues = p1IssueMap(dir);
  const vs = loadVersions(dir, today, 14, { issues, ci: null });
  if (!vs.present) { out({ ok: true, present: false, commit: subject == null ? null : classifyCommit(subject, new Set()) }); process.exit(0); }
  if (vs.broken || vs.deleted) { out({ ok: true, present: true, broken: true, error: vs.error || "版本合同读不出来" }); process.exit(0); }
  const a = vs.active;
  let active = null;
  if (a) {
    const p = a.progress, h = a.health;
    // Every reason, with the calculator's own code for it (kind), so a reader decides by the code, never by the text.
    const reasons = [...vs.problems.map(x => ({ level: x.level, text: x.text })), ...h.reasons.filter(r => !r.acked).map(r => ({ level: r.level, text: r.text, kind: r.kind || undefined }))]
      .filter(r => r.level === "bad" || r.level === "warn")
      .sort((x, y) => (x.level === "bad" ? 0 : 1) - (y.level === "bad" ? 0 : 1));
    const byId = new Map(a.items.map(x => [x.id, x]));
    active = {
      id: a.id, title: a.title, goal: a.goal, start: a.start, deadline: h.deadline || "", daysLeft: h.daysLeft,
      level: h.level,
      progress: { delivered: p.delivered, denom: p.denom, accepted: p.accepted, unfinished: p.unfinished, cut: p.cut || 0 },
      gateFailed: (p.gateFailed || []).map(id => ({ id, title: (byId.get(id) || {}).title || "" })), // marked done, but a linked serious problem isn't closed
      doing: a.doing.map(x => {
        const it = byId.get(x.id) || {};
        return { id: x.id, title: x.title, since: x.since, day: x.since ? dayNum(today) - dayNum(x.since) + 1 : null,
          accept: it.accept || [], checks: it.checks || [], issues: it.issues || [] };
      }),
      todo: a.items.filter(x => x.status === "todo").map(x => ({ id: x.id, title: x.title })),
      awaiting: a.items.filter(x => x.status === "done" && !(p.gateFailed || []).includes(x.id)).map(x => ({ id: x.id, title: x.title })), // an item that failed its quality gate is not counted as awaiting acceptance
      not_doing: a.not_doing || [],
      itemIds: a.items.map(x => x.id),
      reasons,
    };
  }
  const dr = vs.draft;
  const commit = subject == null ? null : classifyCommit(subject, new Set(active ? active.itemIds : []));
  out({
    commit,
    ok: true, present: true, mode: vs.mode, mode_zh: vs.mode_zh, level: vs.level,
    active,
    draft: dr ? { id: dr.id, title: dr.title, goal: dr.goal, deadline: dr.deadline, items: dr.items.length, itemIds: dr.items.map(x => x.id), not_doing: dr.not_doing || [] } : null,
    lastRelease: vs.lastRelease || "",
    parking: (vs.parking || []).filter(x => !x.taken_into).length,
    problemList: !!issues,
    // Planning layer: present only when the contract uses phases, dependencies, prerequisites or the 9 states; otherwise the key is left out
    ...(vs.planning ? { planning: planningOut(vs.planning) } : {}),
  });
} catch (e) {
  out({ ok: false, error: String(e && e.message || e).slice(0, 300) });
}
