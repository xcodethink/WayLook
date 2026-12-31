# Version rules

> Rules shared by the AI and the owner. For the data format, see `versions.schema.json` in the same folder. For an example, see `versions.example.json`. For how to write phases, dependencies, prerequisites and the 9 states, see `versions.example.planning.json` and section 11.
> WayLook uses these rules to work out progress, health and drift by itself. Nobody fills in numbers by hand. The code that does the math is in the same folder: `versions-lib.mjs` (reads the contract and its git history), `contract-status.mjs` (one status report for the AI and WayLook to read), `plan-check.mjs` (planning-layer checks).
> WayLook judges by "the snapshot in the approval commit + the diff in every commit after it + whether each diff has a record that you approved it". It does not just look at what the file says now.

## Why this exists

When an AI writes the code, the three most common problems are:

- **No finish line**: features keep getting added, and nobody can say "when does this version count as done".
- **Drift you can't see**: nothing matches "this commit" to "which item in the plan". Many commits may be outside the plan.
- **No scope set before work starts**: there is no scope freeze, no due date and no change record, so new ideas can cut in at any time.

These rules pin all three down with one contract file (`docs/versions.json`). WayLook checks against it and the git history.

## The one-sentence rule

**Each project works on only one version at a time.** A version = a one-sentence goal + at most 7 items + one due date. (When versions use `state`: one in development at a time, and in addition there can be one on its way to release and one hotfix. See section 11.)
- Once the version is approved, its scope is frozen. New ideas go into the parking lot and wait for the next version.
- Every change after approval must have a record that you approved it (who approved + your exact words), and each one is put in front of you for review.
- When the AI marks an item "done", it must attach evidence. It only counts as "signed off" (status `accepted`) after you go through the acceptance steps and say "I've checked it".
- The due date is never pushed back automatically. Either wrap up (move what isn't finished to the next version), or extend once for rework you sent back, by at most 3 days.
- **One item at a time.** Only one item is "in progress" at any time. Don't start the next item until this one meets the bar: its acceptance steps work, its automatic checks pass, and its linked serious issues are really closed.
- **Marked done is not the same as done.** If a linked serious issue is not really closed (temporarily blocked or waiting for your sign-off doesn't count), the item does not count as delivered.

## 1. What a version is and how to number it

- A **version** is a milestone with a finish line. It is not a deployment. If your project keeps deployment records (for example in `docs/releases/`), keep recording them there. One version can include many deployments.
- **Number it `vMajor.Minor`** (e.g. v1.4):
  - Minor = which planned version this is. Add 1 each time one is wrapped up.
  - Major = the product's big stage. The owner decides when to add 1.
  - A third number (v1.4.1) is used only for an urgent fix release between two versions.
- **Why plan numbers don't use SemVer**: SemVer assumes there is a public API, and its numbers say whether things stay compatible. Websites and internal tools have no such meaning.
- **Write the public version number separately** (optional): an app writes its store version number (e.g. 1.2.0) in `public_version` and records the build numbers. For APIs and libraries, `public_version` uses SemVer. The plan number is still `vMajor.Minor`. See section 11.
- **Why not calendar versions (CalVer, e.g. 24.04)**: a calendar number only tells you "when". It doesn't tell you "which goal this is". What we want is a counter that counts goals through to done.
- The git tag made at wrap-up (plain words: a permanent label stuck on the code at one moment in time) has the same name as the version number.

## 2. Opening a version (planning): finish before writing code

The AI interviews the owner, one question at a time, and writes a version with `status: "draft"` that contains these:

| Field | Requirement |
|---|---|
| `goal` | One sentence: after this version is done, **who** can do what they couldn't do before. In the user's words, no tech. |
| `items` | **At most 7 items** (`rules.max_items`). Each item is a result the user can see ("When watering day comes, a reminder shows up on the phone"), not a technical task ("Refactor the notification module"). Mark nice-to-have items `optional: true`. |
| `accept` | 1–3 acceptance steps per item: what to open, what to click, **what you should see**. The owner can tell whether it worked without reading code. |
| `checks` | The automatic checks for each item: a test command (e.g. `npm test`) or a CI name (e.g. `CI: ci.yml`). If it truly can't be checked automatically, write "Not applicable: reason". An item that is in progress or done and has none → yellow. |
| `issues` | The IDs of the serious issues this item must close (IDs from the list of serious issues, `docs/incidents/active-p1-queue.md`; the format is in section 5). Leave it out if there are none. |
| `not_doing` | At least 1 thing that this version clearly won't do. |
| `risks` | Uncertainties known before work starts. If there are none, write "No known risks". |
| `deadline` | Set it at approval, based on how much time this version is worth (first think clearly about how long it is worth; suggested no more than 6 weeks). Not written → yellow: "No due date". Time is fixed; scope can be adjusted. |
| `rules` | Usually not written, so the defaults apply. To use non-default rules, write them before approval, and during planning tell the owner which ones are used. |

The draft shows on WayLook's project page. The owner reads it through there.

**After the owner says "Approve version"**, the AI changes `status` to `active`, fills `approved_on` with that day's date, and **makes this a separate commit, committed the same day**. Only then does it start writing code. WayLook treats this commit as the "approval snapshot" and compares everything after it against it. A project can have at most one `active` at a time (with `state`, write `state: "dev"`; the rules for the lines are in section 11).

- The approval is committed more than 1 day late → yellow. Approved more than 1 day ago and still not committed → red.
- `docs/versions.json` must not be added to `.gitignore`. Otherwise WayLook can't check the history → red.

**Match the spec to the size of the job; don't treat everything the same.** Fixing a bug doesn't need a new version: either put it under an item in the current version, or handle it as an incident (see section 3).

## 3. While the work is in progress

- **Put the item ID in the commit message.** For planned work, write `feat(A2): …` or `fix [A2] …`. WayLook counts every commit without an ID as "Off plan".
  - Fixing a live incident: write `P-1` / `hotfix` / `止血` (stopgap) in the commit message. WayLook files these separately as "Incident response", and they don't count as drift.
  - Pure docs, records and handoffs: use the `docs(…)` prefix. WayLook files these separately as "Records", to show the overhead.
- **One item at a time.** When starting an item, change its status to `doing` and commit. Only one item can be `doing` at a time. Don't touch other items until it meets the bar.
  - 2 or more items in progress at once → yellow. Commits in the last 7 days touched 4 or more items (a little of each) → red.
- **New ideas go into the parking lot, not into this version.** Any "we should also do this while we're at it" that comes up during the work goes into `parking_lot` (numbered P1, P2…). Don't start on it.
- **Update the status in the same commit as the code.** When an item is finished, change it to `done` and fill in `evidence` in that same commit. Progress over time is calculated from this file's git history.
- **Done in two steps:**
  - `done` = the AI says it is finished, and it **must have evidence**: a file path in the repo (a deployment record, screenshot or test output) or an http(s) URL. How to write it: don't use a commit hash as evidence, and don't put temporary tokens in links (WayLook only checks whether `evidence` is filled in, not how it is written). WayLook does not count a `done` without evidence as finished.
  - **Quality gate**: when marking `done`, attach the results of running `checks`. The serious issues in `issues` must be "closed" in the list. If any is still "temporarily blocked", "fixed, waiting for your sign-off" or "still open", the item **does not count as delivered**, and WayLook marks it red: "A2 is marked done, but N linked serious issues are still open".
  - `accepted` = the owner went through the acceptance steps once and confirmed it passes. **Only the owner can accept**: after the owner says "I've checked A2", the AI makes the change on the owner's behalf and writes those exact words into `accept_source`. An `accepted` without evidence or without the exact words → red.

## 4. Changes after approval: only one legal way to make each, and every one is put in front of you

After approval, every change to scope, time or terms must be recorded as one entry in `changes`, with `by` (who approved it) and `source` (the owner's exact words). **If either one is missing, the record does not count.** Records are only ever added, never deleted. Deleting an old record → red.

| What you want to change | The only legal way | If not done this way |
|---|---|---|
| Add an item | An `add` record (`item`) | Red: an item added after approval without a record of your approval |
| Cut an item | Mark the item `cut` and **keep it in the list**. Add a `cut` record that states `to` (which draft version or parking-lot ID it moves to) and `online_state` (`"没上线"` (not live) / `"已撤回"` (withdrawn) / `"藏起来了"` (hidden) / `"已上线但不完整"` (live but incomplete)) | No approval record → red, and the item **still counts as not finished**. Deleted from the list → red |
| An item's automatic checks / linked serious issues | **Add only, never remove**: adding a check or linking one more issue needs no record. Removing or changing one needs an `edit` record | Same as the "item title" row |
| An item's title / acceptance steps / nice-to-have flag / file scope (`paths`) | An `edit` record (`item` + `field` + `new_value`; `new_value` must match the value after the change), written in the same commit | A finished item is changed → red (changing the terms and marking it done in the same commit also counts as finished). An unfinished item is changed → yellow |
| This version's goal / title / not-doing list / risks | An `edit` record (without `item`) | Red |
| Due date | Only an `extend` record (see section 6). The `deadline` field itself is never changed | Changing the field directly, or changing it with `edit` → red |
| Start date, approval date | Must not be changed | Red |
| Rules (`rules`) | Must not be changed while the version is in progress. To change them, change them in the next version | Red |
| Project mode (paused / maintenance) | Must not be changed while a version is in progress. To stop this version, cancel it with a `cancel` record | Red |
| This version's status | Cancel with a `cancel` record; release with a `release` record. Cancelling and releasing are also changes after approval, and you review them | Red |
| Released / cancelled versions | Their items must not be changed any more (they are history) | Red |
| Rework | When the owner says "A2 isn't right", write a `reopen` record (`item` + exact words), then change that item back to `doing` | Changed from done back to in progress with no send-back record → yellow |
| Re-approve | A `rebaseline` record. WayLook takes the commit where this record first appears as the new snapshot, and labels it "re-approve (#N)" | No approver or no exact words → doesn't count, and items added in the meantime count as added without approval |

**Review**: if there are changes after approval that you haven't reviewed, this version turns yellow ("N changes since approval you haven't reviewed"), and the reasons are listed in the version block on WayLook's project page. After the owner reads them and says "reviewed", the AI changes `review.through` to the number of records at that moment, and writes the date and the exact words in `review.on` and `review.source`. **A `review` without exact words or a date does not count.** WayLook goes by the actual records that were at the front of the list in the commit that wrote `review`, not by a position number: if you write a big number in advance, or insert new records at the top, the new records still count as not reviewed. The same goes for cancelled and released versions: unreviewed changes still count in the check results.

**You confirmed (how mistakes already made stop showing red)**: some violations can't be erased by editing the file. For example: the due date was changed and then changed back, terms were changed, an extension went over the limit, the approval was committed late, a change record was written wrong, or the version was marked released before everything was in. These keep the version red (or yellow) for good. When a red light stays on for good, people learn not to look at it. So after you look at them and say "I know about these", the AI writes one `ack` record (WayLook shows it as "you confirmed"), fills `finding` with the confirmation code, and includes your exact words. That violation then no longer counts as red or yellow, and WayLook stops listing it. The `ack` record in the contract keeps your date and exact words. Rules:

- Only past violations that can't be undone have a confirmation code. Problems that can still be fixed now, such as an item added without approval, an acceptance missing the exact words, a cut missing its record, or a deleted old record, must be fixed by adding the matching record or changing it back. A confirmation can't clear them. An approval date written as later than today has no confirmation code either: once that day comes, it stops counting as red by itself.
- A confirmation code starts with the ID of the commit where the violation happened (like `1a2b3c4-deadline`). A violation that isn't committed yet has no code. So a confirmation can only be written after the violation, and the AI can't write one in advance to excuse later violations. Making the same kind of mistake again later is a new violation, and it is red again. The number of extensions is part of the code too: the 3rd extension and the 2nd extension are two different violations.
- An `ack` without your exact words, or one whose code doesn't match any violation, does not count. The second kind is also marked yellow: "matches no violation".
- An `ack` is itself a change after approval, and you review it. Until you review it, the version is yellow. It only turns green after your review.
- The confirmation code is for the AI: in the `ackable` list that `loadVersions` in `versions-lib.mjs` returns, each entry has a `key`. WayLook doesn't show this code. When the AI needs to write a confirmation, it calls `loadVersions` itself to read the code. You only need to say "I know about these".

**Denominator**: in the calculator, y = the number of items at approval + the number of items you approved adding, and cutting items never makes y smaller (an item cut without your approval still counts as unfinished). The progress count shown in the app, and the reminder that delivery is behind the time used, use y minus the items you approved cutting.

## 5. Health (WayLook works it out)

| Level | Triggers (any one) |
|---|---|
| **Off track** (red) | Past the due date with items still unfinished · marked done but a linked serious issue isn't closed · commits in the last 7 days touched 4 or more items · any "red" in section 4 · an extension that breaks the rules (section 6) · signed off but missing evidence or your exact words · off-plan commits over 50% in the last 7 days (only judged when there are at least 5 feature commits) · the contract file is broken, deleted, ignored, or approved more than 1 day ago and not committed · two items (or two versions) use the same ID · a date that doesn't exist on the calendar · an approval date written as later than today · an approved version disappeared from the contract at some point (including changing its ID and then changing it back) · a released / cancelled version had its items changed again · the branch you're on now has no contract, but another branch has one |
| **At risk** (yellow) | 2 or more items in progress at once · an item in progress or done with no automatic check · a linked serious issue isn't in the issue list, or the project has no list of serious issues · the project's automatic checks failed last time (only when CI results are passed in) · more than 30% of the time has passed, and the delivered share is 25 percentage points behind the time share · off-plan commits at 25–50% · a done without evidence · a stuck item · more items than the limit · changes since approval you haven't reviewed · a cut item that doesn't say where it went or its online state · an unfinished item had its terms changed · the approval committed late · the version contract not updated for 7 days while there were ≥15 commits in that time · no due date · a status written as a value WayLook can't understand · an online state, an edited field or a rule name written as a value WayLook can't understand · marked released, but there are still items that are unfinished or not signed off and were not cut with your approval · a cancelled / released version has changes you haven't reviewed |
| **On track** (green) | None of the above |

Red, yellow and green are the levels that `versions-lib.mjs` reports (`bad`, `warn`, `ok`). On the "Plan & commits" tab of WayLook's project page, the reasons at both red and yellow are listed with the same orange warning mark.

These thresholds are the default starting point.

**Where quality is read from** (WayLook reads it automatically; it doesn't rely on the AI's own report):

- **Serious issues**: it reads `docs/incidents/active-p1-queue.md` and looks only at the `状态` (status) cell. There are six levels: closed / fixed, waiting for your sign-off / you agreed not to fix it for now / temporarily blocked / still open / status unclear. **Only "closed" counts as solved.** "Status unclear" counts as still open. When in doubt, it picks the stricter level. How it reads them is in `../system/p1-tiers.mjs`.
  - Format of the list: one Markdown table whose header row has a `状态` (or status) column. One row per issue. The first cell is the ID, starting with `P1` or `P-1` and not followed directly by an English letter, a digit 0–9 or `_` (e.g. `P1-03`). Rows written any other way are not read, and the IDs written in `issues` will then show as not in the issue list.
  - How WayLook reads the `状态` cell: it drops `*`, `[`, `]` and backticks, looks at the first 60 characters, ignores upper and lower case, and goes down this list; the first rule that matches decides. "Starts with" skips whatever comes before the first letter or number in any language, so `尚未 RESOLVED` (not yet resolved) is not closed.
    1. Starts with `CLOSED` / `RESOLVED` / `WONTFIX` / `已关闭` (closed) / `已关单` (ticket closed) → closed.
    2. Has, in its first 60 characters, `复盘已写` (post-mortem written) / `待负责人` (pending the owner) / `待你签字` (pending your signature) / `等你签字` (waiting for your signature) / `签字关单` (sign to close the ticket) / `修复已上线并验证` (fix is live and verified) / `修复已上线并核对` (fix is live and checked) / `关单条件…满足` (conditions for closing met, at most 8 characters between the two parts) → fixed, waiting for your sign-off.
    3. Has, in its first 60 characters, `RISK-ACCEPT` (the two words may be joined by `-`, `_`, one ordinary space or nothing) / `接受风险` (risk accepted) → you agreed not to fix it for now.
    4. Has, in its first 60 characters, `STOPGAP` / `MITIGATED` (any word starting with `MITIGAT`) → temporarily blocked.
    5. Starts with `OPEN` / `Active` / `IN PROGRESS` (the two words may be joined by any one whitespace character, full-width spaces and tabs included, or by `_`, `-` or nothing) / `TRIAGE` / `进行中` (in progress) / `在修` (being fixed) / `未关闭` (not closed) / `未修复` (not fixed) → still open. The rest of this rule reads the whole cell, symbols included and not cut at 60 characters (upper and lower case still don't matter): if the cell also says `待你签字`, `等你签字` or `review 后关单` (close after review), or has `待负责人` (pending the owner) followed by `签字` (signature) with at most 16 characters between the two, or `关单条件…满足` (conditions for closing met, at most 12 characters between the two parts) followed by `待负责人` (pending the owner) with at most 40 characters between it and `满足`, it counts as fixed, waiting for your sign-off; otherwise, if the cell mentions `止血` (stopgap), `缓解` (mitigated), `STOPGAP` or `MITIGATED` (any word starting with `MITIGAT`), it counts as temporarily blocked.
    6. Has, in its first 60 characters, `止血` (stopgap) / `缓解` (mitigated) → temporarily blocked.
    7. Anything that matches none of these counts as "status unclear".
- **Automatic checks (CI)**: `contract-status.mjs` doesn't go online and doesn't read CI. Only when CI results are passed in (`quality.ci`) when calling `loadVersions` does the extra reminder appear: the project's automatic checks failed last time, so don't sign off the done items yet. CI only affects the reminder, not the delivered count.

## 6. Due-date circuit breaker

If there are unfinished items after the due date, the version turns red, and the version block on WayLook's project page shows how many days overdue it is. At that point there are only two options:

1. **Wrap up (the default)**: mark the unfinished items `cut`, write their `cut` records (moving them to the next version's draft or the parking lot), then wrap up as in section 7.
2. **Extend once**: **an extension is allowed only for rework you sent back.** Write one `extend` record with `new_deadline`, `by` and `source`. Every condition below must hold at the same time; otherwise → red:
   - a version can be extended only once;
   - the new due date is no more than `rules.max_extend_days` (default 3 days) after the original due date;
   - every remaining unfinished item (not started, in progress, blocked, and marked done but without evidence) **has a `reopen` send-back record from you**. "The AI just didn't finish" can't be extended; it can only be wrapped up. WayLook judges this condition **at the moment the extension record was written**: finishing the rest afterwards can't make a non-compliant extension compliant.

After an extension, the `deadline` field stays as it is; WayLook uses the new due date in the `extend` record. If the new due date passes and it still isn't finished, wrap up, and the rest goes to the next version.

## 7. Wrap-up (release) checklist

1. Every item is `accepted`, or is a `cut` you approved (with a `cut` record). You can wrap up when all four of these hold: no unfinished items, no "done but not signed off" items, every cut item is accounted for, and no red violations in the contract.
2. Write `docs/releases/vX.Y.md` in the user's words, "After this version, you can…", matching `items` one by one.
3. Add a `## [vX.Y] - YYYY-MM-DD` section to the CHANGELOG (in the Keep a Changelog style).
4. Create the git tag `vX.Y`. Tagging is a sensitive action, so the AI asks the owner first. **Tagging is not deploying.** Deploy by your project's own process.
5. Write a `release` record (`by` + your exact words), fill in `release`, change `status` to `released`, and write 2–3 sentences in `retro`: Was it on time? How many times did the scope change? What should change in the next version?
6. After the last release goes live, watch it for 24 hours. Mark it `released` only if no new fix was needed.
7. Pick the next version's draft (`status: "draft"`) from the parking lot, and hand it to the owner to approve.

## 8. Maintenance / paused

- `mode: "maintenance"`: only fix problems; don't add features. WayLook doesn't report "no version contract". When new features start piling up, it's time to open a new version.
- `mode: "paused"`: paused. WayLook doesn't nag.
- While a version is in progress, the mode must not be changed directly. First cancel this version with a `cancel` record (or wrap it up), then change the mode.

## 9. How to talk with the owner (plain-words commands)

| You say | What the AI does |
|---|---|
| "Plan the next version for X" | Ask one question at a time as in section 2, write a draft, and wait for your confirmation |
| "Approve version" | Change the status to active and fill in the approval date, as a separate commit, committed the same day |
| "I've checked A2 in X" | Change A2 to `accepted`, fill in `accepted_on`, and write your exact words into `accept_source` |
| "A2 isn't right, …" | Write a reopen record (your exact words), and change A2 back to doing |
| "Put this idea in the parking lot for now" | Write it into parking_lot, with an ID |
| "Add … to this version of X" | First tell you whether it will go over 7 items, then record an add (your exact words) |
| "Drop A3 from this version" | Mark A3 cut and write a cut record: where it moves to, its online state, your exact words |
| "Extend X by 3 days" | Check by section 6 whether it can be extended (whether the remaining items are all ones you sent back). If it can, record an extend; if not, explain why |
| "reviewed" | Change review.through to the current number of changes, and record the exact words |
| "I know about these" (pointing at violations in WayLook) | Using the confirmation codes, write one ack record (your exact words) for each one you pointed at. If it's unclear which ones you mean, ask first. For problems that can still be fixed now, don't write an ack; tell you what needs to be added |
| "Wrap up v1.2 of X" | Go through the section 7 checklist item by item, and ask you before tagging |
| "Walk me through X's serious issues waiting for sign-off" | List, one by one, the issues that are "fixed, waiting for your sign-off", with their evidence. For each one you say "close" to, the AI changes that row in the list to CLOSED and writes in your exact words |
| "Put X into maintenance for now" | If a version is in progress, first ask you: cancel or wrap up. Then change mode to maintenance |

## 10. How this relates to other files in the project

- **Deployment records** (for example `docs/releases/`): they work as they did without a version contract. At version wrap-up, the release notes sum up all the deployments made during this version.
- **CHANGELOG**: one section per wrapped-up version; see section 7.
- **Task lists and to-dos in conversations**: what one conversation delivers = items in the current version. Any "do it later" that comes up in a conversation goes into `parking_lot`, not only into the conversation.

**Known limitation**: git history can be rewritten (for example, slipping a sneaked-in item into the approval commit). WayLook doesn't guard against deliberate faking, only against natural drift.

## 11. Optional planning layer: phases, dependencies, prerequisites, 9 states

**All fields are optional.** When the contract has no planning-layer fields at all, WayLook's calculations and output are exactly the same as without the planning layer. As soon as any planning-layer field appears in the contract, WayLook runs an extra planning check (`plan-check.mjs`).

| Level | Fields | What WayLook checks |
|---|---|---|
| Top | `product_type`, `scope`, `phases`, `prereqs`, `success`, `stop_if`, `assumptions`, `throughput`, `growth` | Whether each phase has all five parts, whether every input has a source, whether the phase order is right, whether any phases wait on each other; whether each prerequisite says who handles it, how many days ahead, and how to verify it; whether every block of the overall scope has items doing it |
| Version | `state`, `history`, `phase`, `frozen_on`, `public_version`, `builds`, `rollout`, `rollback`, `hotfix`, `fixes`, `flags`, `migrations`, `deprecations` | States move only along allowed paths; the lines; the public version number format; build numbers and rollout only go up, never down; starting a rollout needs a way to roll back; flags need an expiry date; database expand and contract are not in the same version |
| Item | `depends_on`, `needs`, `moscow`, `cod`, `hard_date`, `after`, `waiver`, `module`, `source`, `started_on` | Work started without waiting for dependencies or prerequisites; dependencies pointing to items that don't exist, are in a later version, or were cut; items waiting on each other; an item that a "must" item waits for is marked "could" or "not in this version"; a prerequisite can't be handled in time |

**Phases**: each phase has all five parts written: inputs, outputs, who is responsible, who approves, and exit criteria (`inputs`, `outputs`, `owner`, `approver`, `exit`). Every input must have a source that can be found: the output of an earlier phase, an environment prerequisite, or something the owner gave at the start (`from: "given"`). The order must match "who uses whose output".

**How the 9 states fit with `status`**: a version can be written with `status` (four values) or with `state` (nine). WayLook maps `state` onto the four values of `status` using the table below, and the rules that work on `status` (approval snapshot, change records, release records) apply unchanged:

| `state` | Plain words | Counts as `status` |
|---|---|---|
| `draft` | Draft | `draft` |
| `dev` | In development | `active` |
| `rc` / `review` / `rollout` / `paused` | Release candidate (frozen) / In review / Rolling out / Paused or withdrawn | `active` (not fully released yet, so scope is still frozen); one that was paused or withdrawn only after release (its `history` reached released) counts as `released` |
| `released` / `eol` | Released / End of life | `released` (changing to released needs a `release` record you approved) |
| `cancelled` | Cancelled | `cancelled` |

**Allowed moves** (every step in `history` must be in this table; skipping a step → red):

| From | Can go to |
|---|---|
| Draft | In development, Cancelled |
| In development | Release candidate, Cancelled; websites, APIs, libraries and internal tools can also go straight to Rolling out or Released |
| Release candidate | In review, Rolling out, back to In development, Cancelled |
| In review | Rolling out, back to Release candidate, Cancelled |
| Rolling out | Released, Paused |
| Paused or withdrawn | Rolling out, Released, End of life |
| Released | End of life, Paused |

An app must go to release candidate first. It must not go straight from in development to rolling out or released. Only apps have "in review": a version that has `product_type` written, is not an app, and whose current state is "in review" → yellow.

- Both `status` and `state` written, and they don't match → red. One of the two is enough; `state` alone will do.
- **Lines**: if any version in the contract has `state` written, "at most one in progress at a time" becomes "one in development + one on its way to release + one hotfix, with no limit on drafts". Going over → red. An app's hotfix also takes up the release line (the store accepts only one version at a time). When some versions use `status` and others `state`, a `status` of `active` counts as in development.
- **The version WayLook mainly looks at**: the one in development (not counting hotfixes). If there is none, the one on its way to release. If there is none of those either, the hotfix. For the other versions not yet fully released, violations still count in the check results, described in the terms of the 9 states.
- **Changing dependencies, prerequisites or priority after approval**: `depends_on` and `needs` can only be added to, never removed from (adding makes things stricter). Removing one, or changing `moscow`, needs an `edit` record, which WayLook shows as "edit terms" (`field` set to `depends_on` / `needs` / `moscow`, with your exact words).
- **Planning check results**: the reds are rolled into one entry and the yellows into another, and they go into health and the list of reasons. The output of `contract-status.mjs` gains a `planning` section: what can be done next, what is being waited on, prerequisites you need to handle, the lines, a predicted finish date, and the 5 most urgent reds and yellows. A broken planning part → red, but it won't make the whole contract unreadable.
- **Check one plan on its own**: `node plan-check.mjs <plan.json>` (add `--json` for machine-readable output).

**Who else reads a version's status.** `board-card`, which registers task cards, and WayLook, wherever it shows a version, fold `state` into `status` by the table under "How the 9 states fit with `status`", the same way the calculator does, so a version written with `state` alone is treated the same in both. When both are written, `status` wins in both, and the calculator reports the mismatch red.

## What we borrowed

- Scrum Guide 2020: Sprint Goal (a one-sentence goal), Definition of Done.
- Shape Up: fixed time, variable scope; the circuit breaker at the due date; things clearly not being done; nice-to-have items.
- PRINCE2: tolerances and exceptions (how far off things can get before you must stop and report).
- Keep a Changelog: how to write release notes.
- Anthropic, "Effective harnesses for long-running agents": a feature list, one item at a time, the AI doesn't change the acceptance criteria by itself.
