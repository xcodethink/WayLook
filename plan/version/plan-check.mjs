#!/usr/bin/env node
// ============================================================
// plan-check.mjs — planning-layer checker
// ------------------------------------------------------------
// Checks whether an "overall → phase → version → item" plan can actually be carried out in order. The rules checked:
//   Phase layer: are all five things there (inputs/outputs/owner/approver/acceptance); does every input have a source; is any output unused;
//           does the phase order match "who uses whose output"; is there a cycle of phases waiting on each other
//   Prerequisite layer: does each environment prerequisite (account/key/payment/domain/external review) say who handles it, how many days ahead, how to verify it
//   Item layer: does every item a dependency points to exist; are there cycles; did anything start before its dependencies were done;
//           which items can start now, and what the waiting ones are waiting for; does the list order match the dependencies; the longest dependency chain
//   Version layer: the 9 states and the allowed paths; one in development + one on its way to release + one hotfix; public version number, build numbers, rollout, rollback
//
// Two ways to use it:
//   1. Called by the contract library: versions-lib.mjs calls checkPlan(contract, { today, contract: true, deadlines }) when a contract uses planning-layer fields
//   2. Run on a plan by itself: node plan-check.mjs <plan.json> [--json]
// Every field is optional; for a contract with only the basic fields (status, items), the contract library never calls it (see usesPlanning).
// No dependencies.
// ============================================================
import { readFileSync, realpathSync } from "node:fs";
import { pathToFileURL } from "node:url";

export const KIND_ZH = { once: "只做一次", per_batch: "每批走一遍", loop: "循环" };
export const GATE_ZH = { pass: "过了", conditional: "带条件过", rework: "返工", stop: "停" };
// Version states in plain words: draft → in development → release candidate → [in review (apps only)] → rolling out → released → end of life; side branches: paused or withdrawn, cancelled
export const STATE_ZH = { draft: "草稿", dev: "开发中", rc: "候选（冻结）", review: "审核中", rollout: "放量中", released: "已发布", paused: "暂停或撤回", eol: "停止维护", cancelled: "已取消" };
// How these map to the four values of status (version-rules.md, section 11): release candidate, in review, rolling out and paused haven't finished shipping, so they count as "active" (scope frozen, changes must be recorded)
export const STATE_TO_STATUS = { draft: "draft", dev: "active", rc: "active", review: "active", rollout: "active", paused: "active", released: "released", eol: "released", cancelled: "cancelled" };
export const FLIGHT_STATES = ["rc", "review", "rollout", "paused"];

// Planning-layer fields: the contract library runs the checks here only when a contract has at least one of them; a contract without any gets only the basic checks
export const PLAN_FIELDS = {
  top: ["product_type", "success", "stop_if", "assumptions", "scope", "phases", "prereqs", "throughput", "growth"],
  version: ["phase", "state", "history", "frozen_on", "public_version", "builds", "rollout", "rollback", "hotfix", "fixes", "flags", "migrations", "deprecations"],
  item: ["module", "source", "depends_on", "needs", "moscow", "cod", "hard_date", "after", "waiver", "started_on"],
};
const has = (o, k) => o && typeof o === "object" && !Array.isArray(o) && o[k] !== undefined;
export function usesPlanning(data) {
  if (!data || typeof data !== "object") return false;
  if (PLAN_FIELDS.top.some(k => has(data, k))) return true;
  for (const v of Array.isArray(data.versions) ? data.versions : []) {
    if (PLAN_FIELDS.version.some(k => has(v, k))) return true;
    for (const it of (v && Array.isArray(v.items)) ? v.items : []) if (PLAN_FIELDS.item.some(k => has(it, k))) return true;
  }
  return false;
}

const dn = (s) => Math.round(new Date(s + "T00:00:00").getTime() / 86400000);
const DONE = new Set(["done", "accepted"]);

// opts.today: today (YYYY-MM-DD); if not given, plan.today, and failing that the system date
// opts.contract: called from the contract library. The two rules the library already checks itself (one item at a time; finished work needs evidence) are not reported again here
// opts.deadlines: { version id: effective due date }. In a contract, extensions are written in the change record, so the due date the contract library works out is the one that counts
export function checkPlan(plan, opts = {}) {
  const contract = !!opts.contract;
  const F = []; // findings
  const add = (level, where, text) => F.push({ level, where, text });

  const phases = Array.isArray(plan.phases) ? plan.phases : [];
  const prereqs = Array.isArray(plan.prereqs) ? plan.prereqs : [];
  const versions = (Array.isArray(plan.versions) ? plan.versions : []).map(v => Array.isArray(v.items) ? v : { ...v, items: [] });
  const phaseById = new Map(phases.map(p => [p.id, p]));
  const prereqById = new Map(prereqs.map(e => [e.id, e]));
  const TODAY = opts.today || plan.today || new Date().toISOString().slice(0, 10);
  const deadlineOf = (v) => (opts.deadlines && opts.deadlines[v.id]) || v.deadline;
  const isPassed = (ph) => ph.gate && ["pass", "conditional"].includes(ph.gate.result) && !!ph.gate.source;

  // ---------- 1. Phase layer ----------
  const producers = new Map(); // output name → [phase ids]
  for (const p of phases) for (const o of p.outputs || []) {
    if (!producers.has(o)) producers.set(o, []);
    producers.get(o).push(p.id);
  }
  for (const p of phases) {
    const miss = ["inputs", "outputs", "owner", "approver", "exit"].filter(k => !p[k] || (Array.isArray(p[k]) && !p[k].length));
    if (miss.length) add("bad", p.id, `缺 ${miss.map(k => ({ inputs: "输入", outputs: "输出", owner: "负责", approver: "审批", exit: "验收" })[k]).join("、")}`);
    if (!KIND_ZH[p.kind]) add("warn", p.id, "没写阶段类型（只做一次 / 每批走一遍 / 循环）");
    if (p.kind === "loop" && !p.stop_when) add("warn", p.id, "循环阶段没写什么时候停或回头");
    if (!p.tolerance) add("warn", p.id, "没写容差：偏差到多少必须停下来报告");
    if (p.rework_to) {
      const t = phaseById.get(p.rework_to);
      if (!t) add("bad", p.id, `回退到的阶段 ${p.rework_to} 不存在`);
      else if (phases.indexOf(t) >= phases.indexOf(p)) add("bad", p.id, `回退到的 ${p.rework_to} 不在它前面`);
    }
    const g = p.gate;
    if (g && g.result) {
      if (!GATE_ZH[g.result]) add("bad", p.id, `阶段门结局「${g.result}」不认识（只有 过了 / 带条件过 / 返工 / 停）`);
      if (!g.source) add("bad", p.id, `阶段门写了「${GATE_ZH[g.result] || g.result}」，但没有负责人原话`);
      if (g.result === "conditional") {
        if (!g.fix_by) add("bad", p.id, "带条件过，但没写几号前补齐");
        else if (dn(g.fix_by) < dn(TODAY) && !g.fixed_on) add("bad", p.id, `带条件过的补齐期限 ${g.fix_by} 已过，还没补齐`);
      }
    }
  }

  // Edges between phases: A → B means B uses A's output
  const edges = []; // {from, to, what, back}
  const used = new Set();
  for (const p of phases) {
    const myIdx = phases.indexOf(p);
    for (const inp of p.inputs || []) {
      const name = typeof inp === "string" ? inp : inp.name;
      const from = typeof inp === "string" ? undefined : inp.from;
      const tag = inp.hidden ? "（写在步骤里、没写进输入）" : "";
      if (from === "given") continue; // given by the owner when planning started
      if (from && prereqById.has(from)) continue; // an environment prerequisite
      if (from && !phaseById.has(from)) { add("bad", p.id, `输入「${name}」指向的 ${from} 不存在（既不是阶段，也不是环境前提）`); continue; }
      let src = from ? [from] : (producers.get(name) || []);
      // An optional input (there only from the second round on; the work can be done without it) needs a reason, otherwise "optional" becomes a way around the source check
      if (inp.optional && !inp.note) add("warn", p.id, `输入「${name}」标了可选，但没写为什么可选、什么时候才有（note）`);
      if (from && !(phaseById.get(from).outputs || []).includes(inp.as || name))
        add("warn", p.id, `输入「${name}」说来自 ${from}，但 ${from} 的输出里没有这个名字${inp.as ? `（对照「${inp.as}」）` : ""}`);
      else if (from && inp.as && inp.as !== name)
        add("warn", p.id, `同一样东西两个叫法：这里叫「${name}」，${from} 的输出叫「${inp.as}」，请统一成一个叫法`);
      if (!src.length) {
        add(inp.optional ? "info" : "bad", p.id, `输入「${name}」${tag}在任何阶段的输出里都找不到，也没标成负责人给定或环境前提${inp.optional ? "（标了可选）" : ""}${inp.note ? "。" + inp.note : ""}`);
        continue;
      }
      for (const s of src) {
        used.add(`${s}::${inp.as || name}`);
        const back = phases.indexOf(phaseById.get(s)) >= myIdx;
        const declaredLoop = (phaseById.get(s).loops_to || []).includes(p.id);
        edges.push({ from: s, to: p.id, what: name, back, declaredLoop, hidden: !!inp.hidden, optional: !!inp.optional });
        if (back && !declaredLoop && !inp.optional)
          add("bad", p.id, `顺序反了：要用「${name}」${tag}，但它是后面的 ${s}（${phaseById.get(s).title}）才产出的`);
        else if (inp.hidden)
          add("warn", p.id, `「${name}」是 ${s} 的输出，${tag}，依赖关系看不出来`);
      }
    }
  }
  for (const p of phases) for (const o of p.outputs || []) {
    if (!used.has(`${p.id}::${o}`) && !(p.final_outputs || []).includes(o))
      add("info", p.id, `输出「${o}」没写给谁用（后面没有阶段把它列为输入，也没标成终点产物）`);
  }
  // Says "go back to X when done", but nothing in X's inputs comes from here = the loop isn't connected
  for (const p of phases) for (const t of p.loops_to || []) {
    if (!phaseById.has(t)) { add("bad", p.id, `写了回到 ${t}，但没有这个阶段`); continue; }
    if (!edges.some(e => e.from === p.id && e.to === t))
      add("warn", p.id, `写了结束后回到 ${t}（${phaseById.get(t).title}），但 ${t} 的输入里没有来自 ${p.id} 的东西，循环没接上`);
  }
  // Cycles (not counting declared loop-back edges)
  const fwd = edges.filter(e => !e.declaredLoop && !e.optional);
  const cyc = findCycle(phases.map(p => p.id), fwd.map(e => [e.from, e.to]));
  if (cyc) add("bad", "阶段", `互相等：${cyc.join(" → ")}`);

  // ---------- 2. Environment prerequisites ----------
  for (const e of prereqs) {
    const miss = [];
    if (!e.owner) miss.push("谁办");
    if (e.lead_days == null) miss.push("提前几天");
    if (!e.verify) miss.push("怎么验证办好了");
    if (miss.length) add("warn", e.id, `前提「${e.title}」没写${miss.join("、")}`);
    const needers = phases.filter(p => (p.inputs || []).some(i => i.from === e.id)).map(p => p.id);
    const itemNeeders = versions.flatMap(v => v.items.filter(it => (it.needs || []).includes(e.id)).map(it => it.id));
    if (!needers.length && !itemNeeders.length) add("info", e.id, `前提「${e.title}」没有阶段或条目用到`);
  }

  // A prerequisite that was handled but has expired (tokens, authorizations and certificates all expire): ready + checked_on + valid_days
  const prereqExpired = (e) => e.status === "ready" && e.valid_days != null && e.checked_on && dn(e.checked_on) + e.valid_days < dn(TODAY);
  const prereqOk = (e) => e.status === "ready" && !prereqExpired(e);
  for (const e of prereqs) if (prereqExpired(e)) {
    const users = versions.flatMap(v => v.items.filter(it => (it.needs || []).includes(e.id) && !DONE.has(it.status)).map(it => it.id));
    add("warn", e.id, `「${e.title}」${e.checked_on} 核过，有效 ${e.valid_days} 天，已过期要复核${users.length ? `；在等它的：${users.join("、")}` : ""}`);
  }

  // ---------- 2b. Ids are unique across the whole plan ----------
  {
    const seen = new Map();
    const reg = (id, what) => { if (seen.has(id)) add("bad", id, `编号重复：${seen.get(id)} 和 ${what} 都叫 ${id}`); else seen.set(id, what); };
    phases.forEach(p => reg(p.id, "阶段")); prereqs.forEach(e => reg(e.id, "前提")); (plan.scope || []).forEach(m => reg(m.id, "范围"));
    versions.forEach(v => reg(v.id, "版本"));
    versions.forEach(v => v.items.forEach(it => reg(it.id, `版本 ${v.id} 的条目`)));
  }

  // ---------- 2c. The 100% scope rule: every block of the overall scope must land on some item, and every item must belong to some block ----------
  if (plan.scope) {
    const sids = new Set(plan.scope.map(m => m.id));
    for (const m of plan.scope) {
      const cov = versions.flatMap(v => v.items.filter(it => it.module === m.id).map(it => it.id));
      if (!cov.length) add("bad", m.id, `总体范围里有「${m.title}」，但没有任何版本条目做它`);
    }
    for (const v of versions) for (const it of v.items) {
      if (!it.module) add("warn", it.id, `条目「${it.title}」没写属于总体范围的哪一块`);
      else if (!sids.has(it.module)) add("bad", it.id, `条目写的范围块 ${it.module} 不在总体范围里`);
    }
  }

  // ---------- 3c. Priority: MoSCoW set at approval + three levels of cost of delay + inheritance through dependencies ----------
  // moscow: M must / S should / C could / W not in this version (filled in when the version is approved); cod: cost of delay 3 blocks users or has an external hard date / 2 clear improvement / 1 nice to have
  // An item that others depend on inherits the highest level among the items that depend on it (anything an M item needs is itself ranked as M)
  const MR = { M: 0, S: 1, C: 2, W: 3 }, MZ = { M: "必须", S: "应该", C: "可以", W: "这版不做" };
  const PALL = versions.flatMap((v, vi) => v.items.map((it) => ({ ...it, vi, gi: 0 })));
  PALL.forEach((x, i) => x.gi = i);
  const PBY = new Map(PALL.map(x => [x.id, x]));
  const DEPENDENTS = new Map(PALL.map(x => [x.id, []]));
  for (const it of PALL) for (const d of it.depends_on || []) if (DEPENDENTS.has(d)) DEPENDENTS.get(d).push(it.id);
  const usesPriority = PALL.some(x => x.moscow != null || x.cod != null || x.hard_date != null);
  const upstreamOf = (id, acc = new Set()) => { for (const d of (PBY.get(id) || {}).depends_on || []) if (PBY.has(d) && !acc.has(d)) { acc.add(d); upstreamOf(d, acc); } return acc; };
  const downstreamOf = (id, acc = new Set()) => { for (const k of DEPENDENTS.get(id) || []) if (!acc.has(k)) { acc.add(k); downstreamOf(k, acc); } return acc; };
  const effRank = (id) => Math.min(MR[(PBY.get(id) || {}).moscow] ?? 9, ...[...downstreamOf(id)].map(k => MR[PBY.get(k).moscow] ?? 9));
  const prioKey = (id) => { // version order first; when priority fields are used, items that can start at the same moment go by inherited level → hard date → cost of delay → how many items they unblock → list order
    const x = PBY.get(id); if (!x) return [9e9];
    if (!usesPriority) return [x.vi, x.gi];
    return [x.vi, effRank(id), x.hard_date ? dn(x.hard_date) : 9e9, -(x.cod || 0), -downstreamOf(id).size, x.gi];
  };
  const cmpKey = (a, b) => { const ka = prioKey(a), kb = prioKey(b); for (let i = 0; i < Math.max(ka.length, kb.length); i++) if ((ka[i] ?? 0) !== (kb[i] ?? 0)) return (ka[i] ?? 0) - (kb[i] ?? 0); return 0; };
  const topo = (items) => { // Kahn; items that can start at the same moment are ordered by prioKey (without priority fields that is version order + list order)
    const ids = items.map(x => x.id), indeg = new Map(ids.map(i => [i, 0])), out = new Map(ids.map(i => [i, []]));
    for (const it of items) for (const d of it.depends_on || []) if (ids.includes(d)) { indeg.set(it.id, indeg.get(it.id) + 1); out.get(d).push(it.id); }
    const q = ids.filter(i => !indeg.get(i)), res = [];
    q.sort(cmpKey);
    while (q.length) { const n = q.shift(); res.push(n); for (const m of out.get(n)) { indeg.set(m, indeg.get(m) - 1); if (!indeg.get(m)) q.push(m); } q.sort(cmpKey); }
    return res.length === ids.length ? res : [...res, "（有环，排不完）"];
  };
  for (const it of PALL) {
    if (it.moscow != null && !(it.moscow in MR)) add("bad", it.id, `优先级「${it.moscow}」不认识，只能填 M、S、C、W`);
    if (it.cod != null && ![1, 2, 3].includes(it.cod)) add("bad", it.id, `延误代价「${it.cod}」不认识，只能填 1、2、3`);
    if (it.moscow === "M" || it.moscow === "S") for (const u of upstreamOf(it.id)) {
      const up = PBY.get(u);
      if (up.moscow === "C" || up.moscow === "W")
        add(it.moscow === "M" ? "bad" : "warn", it.id, `降级冲突：这一项是「${MZ[it.moscow]}」，它要等的 ${u} 却标成「${MZ[up.moscow]}」，请负责人二选一：把 ${u} 升档，或把这一项降档`);
    }
  }
  for (const v of versions) {
    const tagged = v.items.filter(x => x.moscow in MR);
    const must = tagged.filter(x => x.moscow === "M");
    if (tagged.length >= 3 && must.length / tagged.length > 0.6) add("warn", v.id, `「必须」占了 ${must.length}/${tagged.length} 项，超过六成，没给意外留余地（DSDM 的做法是必须项一般不超过六成）`);
  }

  // ---------- 3. Item layer ----------
  // Current version: the one in development (hotfixes don't count); for versions written with status only, the active one; failing both, the first entry in the list that still has unfinished items
  const curIdx = (() => { const d = versions.findIndex(v => v.state === "dev" && !v.hotfix); if (d >= 0) return d;
    const a = versions.findIndex(v => v.status === "active"); if (a >= 0) return a;
    return versions.findIndex(v => v.items.some(it => !DONE.has(it.status) && it.status !== "cut")); })();
  const allItems = new Map();
  versions.forEach((v, vi) => v.items.forEach((it, ii) => allItems.set(it.id, { ...it, v: v.id, vi, ii })));
  const derived = [];
  for (const [vi, v] of versions.entries()) {
    const ids = v.items.map(x => x.id);
    const unfrozen = v.state === "draft" || v.status === "draft";
    const ahead = curIdx >= 0 && vi > curIdx && !v.hotfix; // comes after the current version
    // 2 or more items in progress at once → yellow (version-rules.md, section 3). The contract library's health check already covers this, so it isn't reported again when called from a contract
    const doingNow = v.items.filter(x => x.status === "doing").map(x => x.id);
    if (!contract && !v.hotfix && doingNow.length >= 2) add("warn", v.id, `同时在做 ${doingNow.length} 项（${doingNow.join("、")}），一次只做一项`);
    for (const it of v.items) {
      const started = ["doing", "done", "accepted"].includes(it.status);
      const finished = DONE.has(it.status);
      // Waiver: the owner approved starting early (it must say which rule is broken, what risk is accepted, and the owner's own words); red drops to yellow
      const w = it.waiver;
      if (w && (!w.by || !w.source || !w.risk)) add("bad", it.id, "写了豁免，但缺批准人、负责人原话或接受的风险");
      const wr = w ? (Array.isArray(w.rule) ? w.rule : String(w.rule || "").split(/[\s,，、;；]+/)).filter(Boolean) : [];
      const waived = (key) => w && w.by && w.source && w.risk && wr.includes(key); // compares whole ids, so ids sharing a prefix (X12 and X1) don't waive each other
      const breach = (key, text) => waived(key) ? add("warn", it.id, `${text}（负责人批准了豁免：${w.risk}）`) : add("bad", it.id, text);
      // Work only on the current version, and only once it is approved
      if (it.status === "doing") {
        if (unfrozen) breach("定版", `这一版还没定版就开工了`);
        else if (ahead) breach("版本", `提前做后面的版本：当前版本 ${versions[curIdx].id} 还没做完`);
      }
      for (const d of it.depends_on || []) {
        const dep = allItems.get(d);
        if (!dep) { add("bad", it.id, `依赖的条目 ${d} 不存在`); continue; }
        if (dep.status === "cut" && it.status !== "cut") add("bad", it.id, `依赖的 ${d} 已经砍掉了，这一项要么一起砍，要么改依赖（要负责人批准）`);   // cut together: nothing left to fix
        if (dep.vi > allItems.get(it.id).vi) add("bad", it.id, `依赖的 ${d} 排在后面的版本 ${dep.v}，这一版做不了`);
        if (dep.vi === allItems.get(it.id).vi && dep.ii > allItems.get(it.id).ii) add("warn", it.id, `列表里排在它依赖的 ${d} 前面（顺序和依赖不一致）`);
        if (started && !DONE.has(dep.status)) {
          if (finished) add("warn", it.id, `前项 ${d}（${dep.title}）被重开了，这一项已经做完，要复查还成不成立`);
          else breach(d, `没等依赖就开工：${d}（${dep.title}）还没做完`);
        } else if (started && it.started_on && dep.done_on && dn(dep.done_on) > dn(it.started_on))
          breach(d, `抢跑：${it.started_on} 开工时，${d} 还没做完（${dep.done_on} 才做完）`);
      }
      // Order agreements (soft dependencies): a reason is required; breaking one is marked yellow, not blocked
      for (const a of it.after || []) {
        const dep = allItems.get(a.id);
        if (!dep) { add("bad", it.id, `顺序约定指向的 ${a.id} 不存在`); continue; }
        if (!a.why) add("warn", it.id, `约定排在 ${a.id} 后面，但没写理由（偏好顺序要写为什么，否则改成硬依赖或删掉）`);
        else if (started && !DONE.has(dep.status)) add("warn", it.id, `没按约定顺序：约定 ${a.id} 先做（${a.why}）`);
      }
      for (const n of it.needs || []) {
        const e = prereqById.get(n);
        if (!e) { add("bad", it.id, `要的前提 ${n} 不存在`); continue; }
        if (started && !finished && !prereqOk(e)) breach(n, `前提没办好就开工：${n}（${e.title}）${e.status === "ready" ? "已过期" : ""}`);
      }
    }
    const c = findCycle(ids, v.items.flatMap(it => (it.depends_on || []).filter(d => ids.includes(d)).map(d => [d, it.id])));
    if (c) add("bad", v.id, `条目互相等：${c.join(" → ")}`);
    // Can start / waiting
    const ready = [], waiting = [];
    for (const it of v.items.filter(x => x.status === "todo")) {
      if (unfrozen) { waiting.push({ id: it.id, deps: [], needs: [], draft: true }); continue; }
      if (ahead) { waiting.push({ id: it.id, deps: [], needs: [], ahead: versions[curIdx].id }); continue; }
      const wd = (it.depends_on || []).filter(d => !DONE.has((allItems.get(d) || {}).status));
      const wn = (it.needs || []).filter(n => !prereqOk(prereqById.get(n) || {}));
      if (!wd.length && !wn.length) ready.push(it.id);
      else waiting.push({ id: it.id, deps: wd, needs: wn });
    }
    derived.push({ version: v.id, phase: v.phase || "", order: topo(v.items), ready, waiting });
    if (v.phase && phaseById.has(v.phase)) {
      const ph = phaseById.get(v.phase);
      const upstream = edges.filter(e => e.to === ph.id && !e.back && !e.optional).map(e => e.from);
      const notPassed = [...new Set(upstream)].filter(u => phaseById.get(u).kind === "once" && !isPassed(phaseById.get(u)));
      if (notPassed.length && v.items.some(x => ["doing", "done", "accepted"].includes(x.status)))
        add("warn", v.id, `这一版属于 ${ph.id}，但它要用的 ${notPassed.join("、")} 还没过阶段门`);
    }
  }
  // Across versions: all items go into one overall queue, by version order + dependencies; the longest dependency chain is also counted across versions
  const everyItem = versions.flatMap(v => v.items);
  const queue = topo(everyItem).filter(id => allItems.has(id) && !DONE.has(allItems.get(id).status) && allItems.get(id).status !== "cut");
  const globalChain = longestChain(everyItem);
  {
    const cur = versions.find(v => v.state === "dev" && !v.hotfix) || versions.find(v => v.status === "active") || versions.find(v => v.items.some(it => !DONE.has(it.status) && it.status !== "cut"));
    const d = cur && derived.find(x => x.version === cur.id);
    if (d && !d.ready.length && !cur.items.some(it => it.status === "doing") && d.waiting.length)
      add("warn", cur.id, `这一版没有能开工的：全部卡在${[...new Set(d.waiting.flatMap(w => w.draft ? ["还没定版"] : w.needs.length ? ["环境前提"] : ["前面的条目"]))].join("和")}上`);
  }
  // Handle ahead of time, anchored to the version time box: prerequisites that the current or next version needs and that nobody has started on yet
  if (curIdx >= 0) {
    const cur = versions[curIdx], dl = deadlineOf(cur), left = dl ? dn(dl) - dn(TODAY) : null;
    for (const [vi, label] of [[curIdx, "这一版"], [curIdx + 1, "下一版"]]) {
      const v = versions[vi]; if (!v) continue;
      for (const it of v.items) for (const n of it.needs || []) {
        const e = prereqById.get(n);
        if (!e || e.status !== "missing") continue;
        const late = vi === curIdx && left != null && e.lead_days != null && e.lead_days > left;
        add(late ? "bad" : "warn", n, late
          ? `来不及了：「${e.title}」要提前 ${e.lead_days} 天办，${v.id} 只剩 ${left} 天，${it.id} 要用它`
          : `该去办了：「${e.title}」还没开始办，${label}（${v.id}）的 ${it.id} 要用它${e.lead_days ? `（要提前 ${e.lead_days} 天）` : ""}`);
      }
    }
  }

  // ---------- 3d. Traceability: requirement → item → acceptance (item → commit and item → release need git, so the contract library does those) ----------
  // Checked only for versions written with a state that are already approved; a draft version only needs titles (rolling-wave planning)
  for (const v of versions.filter(v => v.state && !["draft", "cancelled"].includes(v.state))) for (const it of v.items) {
    if (it.status === "cut") continue;
    if (!it.source) add("warn", it.id, "没写来源：总体规划里的哪一条需求，或负责人原话加日期");
    if (!(it.accept || []).length) add("warn", it.id, "没写验收步骤（负责人不看代码，照着做一遍就能判断成没成）");
    // The contract library already reports "done without evidence" on its own, so it isn't repeated when called from a contract
    if (!contract && DONE.has(it.status) && !it.evidence) add("warn", it.id, "做完了，但没写验收证据（测试名，或负责人验收的原话加日期）");
  }

  // ---------- 3e. Forecast: items aren't estimated; a Monte Carlo run uses how many items were finished each day in the past ----------
  // plan.throughput = { from: "YYYY-MM-DD", daily: [items finished on each calendar day, 0 for days with none] }; plan.growth = { low, high }, the share of items added after approval
  const forecasts = [];
  if (plan.throughput && Array.isArray(plan.throughput.daily) && curIdx >= 0) {
    const daily = plan.throughput.daily.map(Number), n = daily.reduce((a, b) => a + b, 0);
    const cur = versions[curIdx];
    const left = (pred) => cur.items.filter(x => !DONE.has(x.status) && x.status !== "cut" && x.moscow !== "W" && pred(x)).length; // "not in this version" doesn't count as remaining
    let seed = 42; const rnd = () => { seed |= 0; seed = seed + 0x6D2B79F5 | 0; let t = Math.imul(seed ^ seed >>> 15, 1 | seed); t = t + Math.imul(t ^ t >>> 7, 61 | t) ^ t; return ((t ^ t >>> 14) >>> 0) / 4294967296; };
    const g = plan.growth || { low: 0, high: 0 };
    const sim = (R) => { const out = []; for (let k = 0; k < 10000; k++) { let r = Math.ceil(R * (1 + g.low + rnd() * (g.high - g.low))), d = 0; while (r > 0 && d < 3650) { r -= daily[Math.floor(rnd() * daily.length)]; d++; } out.push(d); } return out.sort((a, b) => a - b); };
    const pct = (arr, p) => arr[Math.min(arr.length - 1, Math.ceil(arr.length * p) - 1)];
    const day = (k) => new Date((dn(TODAY) + k) * 86400000).toISOString().slice(0, 10);
    // Stability: split the days at random into two halves; if their daily averages differ by more than 25%, the data is unstable (the method of the Magennis forecasting spreadsheets)
    const idx = daily.map((_, i) => i).sort(() => rnd() - 0.5), h1 = idx.slice(0, idx.length >> 1), h2 = idx.slice(idx.length >> 1);
    const m1 = h1.reduce((a, i) => a + daily[i], 0) / (h1.length || 1), m2 = h2.reduce((a, i) => a + daily[i], 0) / (h2.length || 1);
    const unstable = Math.abs(m1 - m2) / Math.max(m1, m2, 1e-9) > 0.25;
    const R = left(() => true), RM = left(x => x.moscow === "M");
    if (!n) add("info", cur.id, "历史每天做完的数全是 0，没法预测");
    else if (R) {
      const all = sim(R);
      if (n < 12 || unstable) {
        forecasts.push({ version: cur.id, range: [day(all[0]), day(all[all.length - 1])] });
        add("info", cur.id, `只给区间：最快 ${day(all[0])}，最慢 ${day(all[all.length - 1])} 做完剩下 ${R} 项（${n < 12 ? `历史只做完 ${n} 项，不到 12 项` : "历史数据前后不稳定"}，不报把握）`);
      } else {
        const due = deadlineOf(cur);
        const pDue = due ? all.filter(d => d <= dn(due) - dn(TODAY)).length / all.length : null;
        const f = { version: cur.id, p50: day(pct(all, 0.5)), p85: day(pct(all, 0.85)), due, pDue };
        let txt = `有 85% 的把握 ${f.p85} 前做完剩下 ${R} 项（50% 的把握是 ${f.p50}）`;
        const pTxt = pDue >= 0.995 ? "99% 以上" : pDue <= 0.005 ? "不到 1%" : `${Math.round(pDue * 100)}%`;
        if (due) txt += `；按到期日 ${due} 做完的概率是 ${pTxt}`;
        if (RM && RM < R) { const m = sim(RM); f.mustP85 = day(pct(m, 0.85)); txt += `；只做「必须」的 ${RM} 项，有 85% 的把握 ${f.mustP85} 前做完`; }
        forecasts.push(f);
        add(due && pDue < 0.5 ? "warn" : "info", cur.id, txt + (due && pDue < 0.5 ? "。按到期日做完的把握不到一半，请你定：砍掉一部分（先保「必须」），还是拆成两版（定版后到期日不顺延）" : ""));
      }
    }
  }

  // ---------- 3b. Version management: states, how many lines, public version number, build numbers, rollout, release records ----------
  const PT = plan.product_type; // app_ios | app_mac | app_android | web | api | lib | internal
  // Allowed paths (see version-rules.md, section 11): an app must go through release candidate first; websites, APIs, libraries and internal tools may skip it and go straight to rollout or release
  const NEXT = { draft: ["dev", "cancelled"], dev: ["rc", "cancelled"], rc: ["review", "rollout", "dev", "cancelled"], review: ["rollout", "rc", "cancelled"],
    rollout: ["released", "paused"], paused: ["rollout", "released", "eol"], released: ["eol", "paused"], eol: [], cancelled: [] };
  if (!(PT || "").startsWith("app")) NEXT.dev = [...NEXT.dev, "rollout", "released"];
  const PUBLIC_RE = { app_ios: /^\d+\.\d+\.\d+$/, app_mac: /^\d+\.\d+\.\d+$/, app_android: /^.+$/, api: /^\d+\.\d+\.\d+(-[0-9A-Za-z.-]+)?$/, lib: /^\d+\.\d+\.\d+(-[0-9A-Za-z.-]+)?$/ };
  // In a contract the release details are in release { tag, notes }; in a standalone plan file they are on the version itself
  const tagOf = (v) => v.tag || (v.release && v.release.tag);
  const notesOf = (v) => v.changelog || (v.release && v.release.notes);
  // Lines are counted by effective state: status active counts as in development (the mapping in version-rules.md, section 11), so nothing is missed when some versions use status and others state
  const stOf = (v) => v.state || (v.status === "active" ? "dev" : "");
  if (versions.some(v => v.state)) {
    if (!PT) add("warn", "版本", "没写产品类型（App / 网站 / 接口 / 库 / 内部工具），对外版本号和发布流程没法核对");
    // A hotfix version (hotfix: true) goes on the maintenance line: for websites, APIs, libraries and internal tools it takes no place on the development or release line;
    // apps are limited by the store (Apple: the next version can be created only once the current one reaches Ready for Distribution), so there a hotfix also takes the release line
    const isApp = (PT || "").startsWith("app");
    const counts = (v) => !v.hotfix || isApp;
    const inDev = versions.filter(v => stOf(v) === "dev" && !v.hotfix), shipping = versions.filter(v => FLIGHT_STATES.includes(v.state) && counts(v));
    const hot = versions.filter(v => v.hotfix && (stOf(v) === "dev" || FLIGHT_STATES.includes(v.state)));
    if (inDev.length > 1) add("bad", "版本", `同时有 ${inDev.length} 个版本在开发中（${inDev.map(v => v.id).join("、")}），最多一个`);
    if (shipping.length > 1) add("bad", "版本", `同时有 ${shipping.length} 个版本在发布路上（${shipping.map(v => v.id).join("、")}），最多一个${isApp ? "（App 商店同一时间只收一个版本，热修要么并进正在审核的那版，要么先撤回它）" : ""}`);
    if (hot.length > 1) add("bad", "版本", `同时有 ${hot.length} 个热修版没发完（${hot.map(v => v.id).join("、")}），维护线一次只走一个`);
    for (const v of versions.filter(x => x.hotfix)) if (!v.fixes) add("warn", v.id, "热修版没写修的是哪个已发布版本的什么问题");
    let prevMajor = null, deprecated = false, lastBuild = null;
    for (const v of versions) {
      if (!v.state) continue; // versions written with status only aren't checked in this section
      if (!STATE_ZH[v.state]) { add("bad", v.id, `版本状态「${v.state}」不认识`); continue; }
      // States may only follow the allowed paths
      const h = Array.isArray(v.history) ? v.history : [];
      for (let i = 1; i < h.length; i++) if (!(NEXT[h[i - 1].state] || []).includes(h[i].state))
        add("bad", v.id, `状态从「${STATE_ZH[h[i - 1].state] || h[i - 1].state}」直接跳到「${STATE_ZH[h[i].state] || h[i].state}」，不允许`);
      if (h.length && h[h.length - 1].state !== v.state) add("bad", v.id, "状态和状态记录的最后一条对不上");
      if (["rc", "review", "rollout", "paused", "released", "eol"].includes(v.state) && !h.length) add("warn", v.id, "没有状态记录（history），看不出这一版是怎么走到这一步的，跳步也查不了");
      if (v.state === "review" && PT && !PT.startsWith("app")) add("warn", v.id, "只有 App 有「审核中」这一步");
      // Public version number
      if (["rc", "review", "rollout", "paused", "released", "eol"].includes(v.state)) {
        if (!v.public_version && PT !== "web" && PT !== "internal") add("bad", v.id, "到了发布阶段还没有对外版本号");
        else if (v.public_version && PUBLIC_RE[PT] && !PUBLIC_RE[PT].test(v.public_version)) add("bad", v.id, `对外版本号「${v.public_version}」不符合 ${PT} 的格式`);
      }
      // Build numbers: only go up within a version; on Mac and Android they must also go up across versions
      const b = (v.builds || []).map(x => Number(x.number));
      for (let i = 1; i < b.length; i++) if (!(b[i] > b[i - 1])) add("bad", v.id, `构建号没有往上加：${b[i - 1]} → ${b[i]}`);
      if (["app_mac", "app_android"].includes(PT) && b.length && lastBuild != null && b[0] <= lastBuild) add("bad", v.id, `构建号要比上一版大（上一版到 ${lastBuild}，这一版从 ${b[0]} 起）`);
      if (b.length) lastBuild = b[b.length - 1];
      // Rollout only goes up, never down
      const r = (v.rollout || []).map(x => Number(x.percent));
      for (let i = 1; i < r.length; i++) if (r[i] < r[i - 1]) add("bad", v.id, `放量比例往回降了：${r[i - 1]}% → ${r[i]}%（要停就写「暂停」，不能改小）`);
      // Release records
      if (["released", "eol"].includes(v.state)) {
        if (!tagOf(v)) add("bad", v.id, "已发布但没有标签");
        if (!notesOf(v)) add("bad", v.id, "已发布但更新日志里没有这一版");
      }
      if (["rollout", "paused", "released", "eol"].includes(v.state) && !v.rollback) add("bad", v.id, "开始发布了，却没写回滚方案");
      // Two freezes: approval (entering development) freezes the scope, after which adding an item needs an owner-approved add record (the rule the contract library checks); entering release candidate freezes features, after which no item may be added at all
      const devOn = (h.find(x => x.state === "dev") || {}).on;
      if (devOn) for (const it of v.items) if (it.added_on && dn(it.added_on) > dn(devOn) && !(v.frozen_on && dn(it.added_on) > dn(v.frozen_on))
        && !(v.changes || []).some(c => c.kind === "add" && c.item === it.id && c.by && c.source))
        add("bad", it.id, `${v.id} ${devOn} 定版，${it.added_on} 又加了这一项，没有负责人批准的加项记录（changes 里的 add）`);
      // No items may be added after the freeze
      if (v.frozen_on) for (const it of v.items) if (it.added_on && dn(it.added_on) > dn(v.frozen_on)) add("bad", it.id, `${v.id} ${v.frozen_on} 已冻结，${it.added_on} 又加了这一项`);
      // Feature flags need an expiry date
      for (const f of v.flags || []) {
        if (!f.expires) add("warn", v.id, `功能开关「${f.name}」没写到期日`);
        else if (dn(f.expires) < dn(TODAY) && !f.removed) add("warn", v.id, `功能开关「${f.name}」${f.expires} 到期，还没删`);
      }
      // The database steps "expand first, then migrate, then contract" must not share a version
      const steps = new Set((v.migrations || []).map(m => m.step));
      if (steps.has("expand") && steps.has("contract")) add("bad", v.id, "数据库的「扩」和「收」放在了同一版，旧代码回滚时会出错");
      // Before the major version goes up by one, a deprecation must already have been recorded (APIs and libraries)
      if (["api", "lib"].includes(PT) && v.public_version) {
        const major = Number(v.public_version.split(".")[0]);
        if (prevMajor != null && major > prevMajor && prevMajor > 0 && !deprecated) add("warn", v.id, `主版本号从 ${prevMajor} 升到 ${major}，之前的版本没有登记过弃用`);
        if (prevMajor == null || major > prevMajor) { prevMajor = major; deprecated = false; }
        if ((v.deprecations || []).length) deprecated = true;
      }
    }
  }

  const order = { bad: 0, warn: 1, info: 2 };
  F.sort((a, b) => order[a.level] - order[b.level]);
  return { findings: F, edges, derived, queue, globalChain, forecasts, current: curIdx >= 0 ? versions[curIdx].id : "" };
}

// ---------- Helpers ----------
function findCycle(nodes, es) {
  const adj = new Map(nodes.map(n => [n, []]));
  for (const [a, b] of es) if (adj.has(a)) adj.get(a).push(b);
  const st = new Map(), stack = [];
  const dfs = (n) => {
    st.set(n, 1); stack.push(n);
    for (const m of adj.get(n) || []) {
      if (st.get(m) === 1) return [...stack.slice(stack.indexOf(m)), m];
      if (!st.get(m)) { const r = dfs(m); if (r) return r; }
    }
    st.set(n, 2); stack.pop(); return null;
  };
  for (const n of nodes) if (!st.get(n)) { const r = dfs(n); if (r) return r; }
  return null;
}
function longestChain(items) {
  const ids = items.map(x => x.id), by = new Map(items.map(x => [x.id, x])), memo = new Map();
  const go = (id, seen = new Set()) => {
    if (memo.has(id)) return memo.get(id);
    if (seen.has(id)) return [id];
    seen.add(id);
    let best = [];
    for (const d of (by.get(id).depends_on || []).filter(d => ids.includes(d))) { const c = go(d, seen); if (c.length > best.length) best = c; }
    const r = [...best, id]; memo.set(id, r); return r;
  };
  let best = [];
  for (const id of ids) { const c = go(id); if (c.length > best.length) best = c; }
  return best;
}

// ---------- Text report (used when a plan is run by itself) ----------
export function planText(plan, r, title) {
  const phases = Array.isArray(plan.phases) ? plan.phases : [];
  const prereqById = new Map((Array.isArray(plan.prereqs) ? plan.prereqs : []).map(e => [e.id, e]));
  const L = { bad: "[红]", warn: "[黄]", info: "[提示]" };
  const out = [];
  out.push(`# ${plan.title || title || ""}\n`);
  out.push(`阶段先后（谁用谁的输出）：`);
  for (const p of phases) {
    const ins = r.edges.filter(e => e.to === p.id);
    const ups = [...new Set(ins.filter(e => !e.declaredLoop && !(e.optional && e.back)).map(e => e.from + (e.hidden ? "*" : "")))];
    const opt = [...new Set(ins.filter(e => e.optional && e.back).map(e => e.from))];
    out.push(`  ${p.id} ${p.title}（${KIND_ZH[p.kind] || "?"}）  ← ${ups.join("、") || "无（起点）"}${opt.length ? `（第二轮起可用 ${opt.join("、")} 的数据）` : ""}${(p.loops_to || []).length ? `   结束后回到 ${p.loops_to.join("、")}` : ""}`);
  }
  out.push(`  （* = 依赖写在步骤里，没写进输入）\n`);
  out.push(`全部条目的开工顺序：${r.queue.join(" → ")}`);
  out.push(`最长依赖链（${r.globalChain.length} 项，它决定最少要几轮才能做完）：${r.globalChain.join(" → ")}\n`);
  for (const d of r.derived) {
    out.push(`版本 ${d.version}${d.phase ? `（服务 ${d.phase}）` : ""}`);
    out.push(`  按依赖排的顺序：${d.order.join(" → ")}`);
    out.push(`  现在可以开工：${d.ready.join("、") || "无"}`);
    for (const w of d.waiting) out.push(w.draft ? `  ${w.id} 在等：这一版还没定版` : w.ahead ? `  ${w.id} 在等：前面的版本 ${w.ahead} 先做完` : `  ${w.id} 在等：${[...w.deps.map(x => "条目 " + x), ...w.needs.map(n => `${n}「${(prereqById.get(n) || {}).title || ""}」`)].join("、")}`);
    out.push("");
  }
  const cnt = { bad: 0, warn: 0, info: 0 };
  for (const f of r.findings) cnt[f.level]++;
  out.push(`发现 ${r.findings.length} 条：红 ${cnt.bad} · 黄 ${cnt.warn} · 提示 ${cnt.info}`);
  for (const f of r.findings) out.push(`  ${L[f.level]} ${f.where}  ${f.text}`);
  return out.join("\n");
}

// ---------- Command line ----------
// When run through a symlink: compare real paths, otherwise it can't tell it is the main program
const isMain = (() => { try { return !!process.argv[1] && import.meta.url === pathToFileURL(realpathSync(process.argv[1])).href; } catch { return false; } })();
if (isMain) {
  const file = process.argv[2];
  if (!file || file.startsWith("--")) { console.error("用法: node plan-check.mjs <plan.json> [--json]"); process.exit(2); }
  const plan = JSON.parse(readFileSync(file, "utf8"));
  const r = checkPlan(plan);
  if (process.argv.includes("--json")) {
    const { findings, edges, derived, queue, globalChain, forecasts } = r;
    process.stdout.write(JSON.stringify({ findings, edges, derived, queue, globalChain, forecasts }, null, 1));
  } else console.log(planText(plan, r, file));
}
