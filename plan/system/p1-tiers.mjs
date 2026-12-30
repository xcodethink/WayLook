// ============================================================
// p1-tiers.mjs — reads the serious-problem list (docs/incidents/active-p1-queue.md) and sorts each problem into a tier
// ------------------------------------------------------------
// The board and the progress command (version/contract-status.mjs) share this one copy,
// so both answer "is this serious problem closed?" exactly the same way.
//
// Tiers: closed / fixed, awaiting your sign-off / you agreed not to fix it for now / stopgap in place / still open / status unclear. Only "closed" counts as resolved.
// Only the "status" cell is read, its start first. When in doubt, pick the stricter tier: a cell that starts with "stopgap" is not raised to "awaiting sign-off" because later text mentions the owner,
// so that something not fully fixed is never reported as fixed.
// ============================================================
import { readFileSync, existsSync } from "node:fs";
import { join } from "node:path";

export const P1_ZH = { closed: "关了", signoff: "修好了等你签字", accepted: "你同意暂时不修", stopgap: "临时挡住, 还没彻底修好", open: "还开着", unclear: "状态没写清 (按还开着算)" };
export const P1_RANK = ["open", "unclear", "stopgap", "signoff", "accepted"];
const LEAD_SIGNOFF = /复盘已写|待负责人|待你签字|等你签字|签字关单|关单条件.{0,8}满足|修复已上线并(验证|核对)/i;
const BODY_SIGNOFF = /待负责人.{0,16}签字|待你签字|等你签字|关单条件.{0,12}满足.{0,40}待负责人|review 后关单/i;
const clean = (s) => String(s || "").replace(/[<>]/g, "").trim();
// The cells of one table row. A pipe written \| is text inside a cell, not the edge of one.
const cellsOf = (row) => row.split(/(?<!\\)\|/).map(c => c.trim().replace(/\\\|/g, "|"));

export function p1TierOf(cell) {
  const c = String(cell || "").trim();
  const lead = c.replace(/[*\[\]`]/g, "").slice(0, 60);
  const T = (k) => ({ tier: k, tier_zh: P1_ZH[k] });
  // "Starts with" skips only symbols and spaces in front: a letter or digit in any script ends the skip, so a cell
  // that opens with "not yet" in Chinese before RESOLVED is not closed. MITIGAT counts only at the start of a word.
  if (/^[^\p{L}\p{N}]*(CLOSED|RESOLVED|WONTFIX)\b|^[^\p{L}\p{N}]*(已关闭|已关单)/iu.test(lead)) return T("closed");
  if (LEAD_SIGNOFF.test(lead)) return T("signoff");
  if (/RISK[-_ ]?ACCEPT|接受风险/i.test(lead)) return T("accepted");
  if (/STOPGAP|\bMITIGAT/i.test(lead)) return T("stopgap");
  if (/^[^\p{L}\p{N}]*(OPEN|Active|进行中|在修|未关闭|未修复|IN[\s_-]?PROGRESS|TRIAGE)/iu.test(lead)) {
    if (BODY_SIGNOFF.test(c)) return T("signoff");
    if (/止血|STOPGAP|\bMITIGAT|缓解/i.test(c)) return T("stopgap");
    return T("open");
  }
  if (/止血|缓解/.test(lead)) return T("stopgap");
  return T("unclear");
}

// Reads every serious-problem row of the list: { cells, raw, id, t } plus where each column is. No list, or a header it can't recognize → null
export function readP1Table(dir) {
  const f = join(dir, "docs", "incidents", "active-p1-queue.md");
  if (!existsSync(f)) return null;
  let txt; try { txt = readFileSync(f, "utf8"); } catch { return null; }
  const lines = txt.split("\n").filter(l => l.trim().startsWith("|"));
  const headRow = lines.find(r => /(\bStatus\b|状态)/i.test(r));
  if (!headRow) return null;
  const head = cellsOf(headRow).map(c => c.toLowerCase());
  const col = (re) => head.findIndex(c => re.test(c));
  const cols = { title: col(/title|标题|问题/), status: col(/status|状态/), date: col(/detected|发现/), root: col(/根因|root[\s_-]?cause/) };
  const rows = [];
  for (const r of lines) {
    if (!/^\|\s*`?\s*P-?1\b/i.test(r)) continue;
    const cells = cellsOf(r);
    const raw = clean(cells[1] || "").replace(/`/g, "");
    rows.push({ cells, line: r, raw, id: raw.split(/\s/)[0], t: p1TierOf(cols.status > 0 ? cells[cols.status] : r) });
  }
  return { cols, rows };
}

// Problem id → { tier, tier_zh }; the version contract's "linked serious problems" are checked against this
export function p1IssueMap(dir) {
  const tb = readP1Table(dir);
  if (!tb) return null;
  const m = new Map();
  for (const r of tb.rows) if (r.id) m.set(r.id, r.t);
  return m;
}
