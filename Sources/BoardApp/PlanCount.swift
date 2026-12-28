import SwiftUI

/// 「items done / items in all」 for the version being worked on. The only place in the app that turns the plan into that
/// number: the overview, the plan page and the structure page all read it from here.
///
/// Done = the calculator's delivered count (done with evidence, or accepted with the user's words; an item whose linked
/// serious problem is still open does not count). Total leaves out the items the user agreed to cut: they are no
/// longer part of this version, and the calculator's own 「x/y delivered」 sentence on the plan page counts the same way.
struct PlanCount: Equatable {
    let done: Int
    let total: Int
    let cut: Int
    /// The calculator did not answer just now, so this is what it said the time before. An old number is not shown as
    /// if it were fresh: the plan page, the overview, the structure page and the menu bar panel all mark it.
    let stale: Bool

    init(_ p: ContractStatus.Progress, stale: Bool) {
        self.stale = stale
        cut = p.cut ?? 0
        total = max(0, p.denom - cut)
        done = min(p.delivered, total)
        accepted = min(p.accepted, done)
    }

    var left: Int { total - done }
    /// Of the items done, the ones the user accepted.
    let accepted: Int
    /// Where an approved version stands, in a few words: still being worked on, every item done and waiting for the
    /// user, or every item accepted.
    var stage: String {
        left > 0 ? L("已定版，在做") : accepted >= total ? L("已定版，都验收了，可以收尾") : L("已定版，都做完了，等你验收")
    }
    var share: Double { Double(done) / Double(max(1, total)) }
    var text: String { "\(done)/\(total)" }
    /// For a line of words: the number, marked when it is an old one.
    var shown: String { stale ? text + L("（之前算的）") : text }
    var help: String {
        L("这一版一共 \(total) 项，做完 \(done) 项。附了证据才算做完") + (cut > 0 ? L("；你同意砍掉的 \(cut) 项不算在内。") : L("。"))
    }
}

extension RepoState {
    /// Nil while there is no approved version: a draft has not started, so there is nothing to count yet.
    var itemCount: PlanCount? { (contract?.active?.progress).map { PlanCount($0, stale: contractError != nil) } }
    /// Nil without an approved version, or while the plan file and the calculator name different versions.
    var planScope: PlanScope? {
        guard let a = contract?.active, let v = planVersion, v.id == a.id else { return nil }
        return PlanScope(denom: a.progress.denom, version: v, daysLeft: a.daysLeft)
    }
}

/// What the count alone does not say: how the scope moved after approval, and what is left once the deadline passed.
/// The numbers stay the calculator's (its denominator is the items at approval plus the approved additions); the plan
/// file only gives the names.
struct PlanScope: Equatable {
    /// Items at approval: the calculator's denominator less the approved additions.
    let planned: Int
    /// Items added after approval with the user's approval, in the order they were added.
    let added: [PlanFile.Item]
    /// Past the deadline: the items not delivered yet. Empty before the deadline.
    let late: [PlanFile.Item]

    init(denom: Int, version v: PlanFile.Version, daysLeft: Int?) {
        let items = v.items ?? [], changes = v.changes?.all ?? []
        // Additions count from approval, or from the latest approved re-baseline, which took the ones before into its base.
        let from = ([v.approvedOn] + changes.filter { $0.kind == "rebaseline" && $0.approved }.map(\.on)).compactMap { $0 }.max() ?? ""
        var seen = Set<String>()
        added = changes.filter { $0.kind == "add" && $0.approved && ($0.on ?? "") >= from }
            .compactMap { c in items.first { $0.id == c.item } }
            .filter { seen.insert($0.id).inserted }
        planned = max(0, denom - added.count)
        late = (daysLeft ?? 0) < 0 ? items.filter(\.unfinished) : []
    }

    /// How many items were planned and how many were added later, then the added items' ids; nil when nothing was added.
    var addedText: String? {
        added.isEmpty ? nil : L("原定 \(planned) 项，后来加了 \(added.count) 项：\(added.map(\.id).joined(separator: L("、")))")
    }
    /// Each item not delivered by the deadline, with its id, title and state; nil before the deadline or with everything
    /// delivered.
    var lateText: String? {
        late.isEmpty ? nil : L("过期没做完：") + late.map { L("\($0.id) \($0.title)（\($0.stateText)）") }.joined(separator: L("、"))
    }
}
