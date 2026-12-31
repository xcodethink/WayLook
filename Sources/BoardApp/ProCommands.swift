import Foundation

// MARK: - Common instructions (high-standard prompts)
//
// Five main ones, then three smaller ones. What each of the five fixes in writing, so that a report can't claim more
// than was checked:
//   · what counts as done: a list of entry points, criteria or people comes first, and is the denominator of the report;
//   · what counts as a finding: it was reproduced, or the code proves it. The rest is a doubt and does not count;
//   · what may not happen: no file changes, no live system, no real data;
//   · what comes back: one line in plain words first, then evidence, then what was not checked.
// Text only: nothing runs until the user sends it in SendSheet.swift.

enum ArchCommand: String, CaseIterable, Identifiable {
    case accept = "验收", bugs = "查 bug", simulate = "模拟测试", security = "安全审计", gap = "找差距"  // not UI text: the instruction's code (a Diagnostics source, the send record's key); shown through title
    case fix = "修 bug", read = "读懂这一块", plan = "写进计划建议"  // not UI text: same as above
    var id: String { rawValue }

    /// Its name on the page. rawValue is the code: it goes into Diagnostics records and send keys, the same in any language.
    var title: String {
        switch self {
        case .accept: return L("验收")
        case .bugs: return L("查 bug")
        case .simulate: return L("模拟测试")
        case .security: return L("安全审计")
        case .gap: return L("找差距")
        case .fix: return L("修 bug")
        case .read: return L("读懂这一块")
        case .plan: return L("写进计划建议")
        }
    }

    static let main: [ArchCommand] = [.accept, .bugs, .simulate, .security, .gap]
    static let more: [ArchCommand] = [.fix, .read, .plan]

    var symbol: String {
        switch self {
        case .accept: return "checkmark.seal"
        case .bugs: return "ladybug"
        case .simulate: return "person.2"
        case .security: return "lock.shield"
        case .gap: return "chart.bar.xaxis"
        case .fix: return "wrench.and.screwdriver"
        case .read: return "book"
        case .plan: return "text.badge.plus"
        }
    }

    /// When to use it: the question it answers.
    var when: String {
        switch self {
        case .accept: return L("做完了吗，能不能收")
        case .bugs: return L("还有没有没发现的错")
        case .simulate: return L("真人用起来顺不顺")
        case .security: return L("别人能不能钻空子")
        case .gap: return L("比成熟产品差在哪")
        case .fix: return L("已经知道哪里坏了")
        case .read: return L("想弄明白它怎么工作")
        case .plan: return L("下一版做什么")
        }
    }

    /// The line under its name in the menu: when to use it, and what comes back, in a few words.
    var menuLine: String {
        let back: String
        switch self {
        case .accept: back = L("逐条判定表")
        case .bugs: back = L("能重现的 bug 清单")
        case .simulate: back = L("谁卡在哪一步")
        case .security: back = L("漏洞清单和怎么堵")
        case .gap: back = L("对照表和该补的几条")
        case .fix: back = L("诊断，你确认后才改")
        case .read: back = L("一份大白话说明")
        case .plan: back = L("1–3 条建议")
        }
        return when + L(" → 给你") + back
    }

    var what: String {
        switch self {
        case .accept: return L("照验收标准一条一条真的操作，正常用一次、故意用错一次，再看有没有带坏老功能")
        case .bugs: return L("先列出全部入口，每个入口查输入、顺序、失败、状态、计算、说法六类，疑点要真的重现")
        case .simulate: return L("扮成 3–4 种真实用户，各走完一件事，再加上填错、断网、退出重来这些意外")
        case .security: return L("按 OWASP Top 10:2025、角色权限、业务规则三条线查，每个漏洞写清谁能拿到什么")
        case .gap: return L("和一个成熟产品、一个开源项目、一份公开标准逐项对照，对方的做法都要有出处")
        case .fix: return L("先重现、找到根因、给你诊断，等你确认后才改；改完补一个测试：改之前会失败、改之后能通过")
        case .read: return L("用大白话讲清这一块：对外提供什么、谁在用、一次操作经过哪些文件和函数、依赖谁、新人容易踩的坑，每条写依据")
        case .plan: return L("提 1–3 条值得排进后续版本的改进，写清紧急程度、工作量、怎么验收、依赖什么")
        }
    }

    /// What comes back.
    var gives: String? {
        switch self {
        // Signing off is also what the user does on the plan page. This one is the AI's check before that, and says so:
        // the AI's verdict that it can be accepted leaves the item waiting for the user's sign-off.
        case .accept: return L("能不能收，一共几条标准、过了几条；没过的差什么；哪几处要你亲自看。这是 AI 先替你查一遍：看完报告，回「计划与提交」逐条打勾、点「通过」才算验收")
        case .bugs: return L("按严重排好的 bug，每个都能照着重现；哪些入口查了、哪些没查")
        case .simulate: return L("几种人里几种能办成事；最该先改的三处；每一步的截图或输出")
        case .security: return L("现在能不能放心给人用；每个漏洞怎么堵；十类覆盖表和权限表")
        case .gap: return L("对照表；最多 5 条该补的；我们能做得更好的；不用跟的和理由")
        case .fix: return L("修好了、修了一部分还是没修好，带测试结果")
        case .read, .plan: return nil
        }
    }

    var writes: String {
        switch self {
        case .accept, .bugs, .simulate, .security: return L("不改项目里的任何文件；确认的问题会记到这个项目「系统结构」页下面的「诊断」")
        case .read: return L("不改任何文件")
        case .gap: return L("不改代码，只出对比和建议")
        case .fix: return L("会改代码，但要等你确认诊断之后")
        case .plan: return L("不改计划文件，也不开工，只写建议给你挑")
        }
    }

    /// Rough size of the job, from how many code files the AI would have to read.
    static func cost(_ files: Int) -> String {
        if files <= 30 { return L("小：大约要读 \(files) 个代码文件") }
        if files <= 300 { return L("中：大约要读 \(files) 个代码文件，会用掉一段额度") }
        return L("大：这一块有 \(num(files)) 个代码文件，建议先拆开到下一层，对具体的小块发")
    }
}

// MARK: - What the text is about

/// What the board knows about the target, turned into sentences before it reaches an instruction.
struct CommandTarget {
    enum Surface { case web, apple, none }
    var place: String                   // where: the project, the block's name and its path
    var facts: [String] = []
    var head: String? = nil             // commit the facts were read from
    var scope = ""                      // scope_paths for the task card; empty: whole project
    var surfaces: [Surface] = []        // empty: the board does not know
    var usesAI = false
    /// arch_scan.mjs's category for AI model services: a code in the scan's output, the same whatever the board shows.
    static let aiKind = "AI 模型"  // not UI text: a category code in arch_scan.mjs's output
    var files = 0
    var fixes = 0
    var days = 0
    var criteria: String? = nil         // from docs/versions.json, word for word
    var accepted: [String] = []         // items the user accepted before: candidates for the broken-along-the-way list

    static func surfaces(_ root: ArchNode?) -> [Surface] {
        guard let root else { return [] }
        let all = max(1, root.langs.reduce(0) { $0 + $1.loc })
        func share(_ names: Set<String>) -> Double { Double(root.langs.filter { names.contains($0.name) }.reduce(0) { $0 + $1.loc }) / Double(all) }
        var out: [Surface] = []
        if share(["Swift", "Objective-C"]) > 0.2 { out.append(.apple) }
        if share(["TypeScript", "JavaScript", "Vue", "Svelte", "HTML", "CSS"]) > 0.1, (root.mix["F"] ?? 0) > 0 { out.append(.web) }
        return out.isEmpty ? [.none] : out
    }

    /// The items of the version in progress that wait for acceptance, else the one being worked on.
    static func criteria(_ v: PlanFile.Version?) -> (text: String?, accepted: [String]) {
        guard let v, let items = v.items else { return (nil, []) }
        let accepted = items.filter { $0.status == "accepted" }.map { "\($0.id) \($0.title)" }
        let done = items.filter { $0.status == "done" }
        let pick = (done.isEmpty ? items.filter { $0.status == "doing" } : done).filter { !($0.accept ?? []).isEmpty }
        guard !pick.isEmpty else { return (nil, accepted) }
        let text = pick.map { it in "\(it.id) \(it.title)\n" + (it.accept ?? []).enumerated().map { "   \($0.offset + 1). \($0.element)" }.joined(separator: "\n") }.joined(separator: "\n")
        return (LA("计划 \(v.id)「\(v.title ?? "")」里\(done.isEmpty ? LA("正在做") : LA("说做完了、等我验收"))的 \(pick.count) 项，标准是我定的，照原文来：\n") + text, accepted)
    }
}

// MARK: - The text

extension ArchCommand {
    /// Worked out each time, not once: sent after the language changed, it has to be in the new one.
    static var tail: String { LA("（这段话由 WayLook 生成，我看过以后发给你的。）") }

    func text(_ t: CommandTarget) -> String {
        var parts: [String] = []
        switch self {
        case .accept:
            parts.append(LA("请验收\(t.place)：判断它是不是真的做完了、能不能收。我不写代码，会照你的报告决定收不收。"))
            parts.append(known(t))
            parts.append(t.criteria ?? LA("计划里没有写验收标准。先从需求、README、最近的提交里列出这一块答应过用户什么，每条写成「做什么 → 应该看到什么」，注明是你推断的，再照着验。"))
            let before = t.accepted.isEmpty ? "" : LA("（我以前验收过的：\(t.accepted.prefix(5).joined(separator: LA("、")))）")
            parts.append(LA("""
            怎么验：
            1. 先把每条标准变成能判对错的一句话。「稳定」「好看」这类判不了的，写出你打算怎么量；量不了的归到「要我亲自看」。
            2. 从用户的入口开始，一条一条真的操作，用全新的状态（新用户、空数据）。每条做两次：一次照正常用法，一次照最容易出错的用法（填错、留空、连点两次、中途退出再回来，挑跟这条有关的）。\(run(t))测试通过只能当旁证。
            3. 查「看起来做完了」：写死的数据、没接上的按钮、被跳过或改松的测试、吞掉的报错、只在演示数据上成立的结果。
            4. 看这次改动碰了哪些公用的代码，挑最可能被带坏的 2–3 个老功能各走一遍\(before)。
            5. 代码要是你在这个对话里写的，第 2、3 步换一个没参与的子代理来做：只给它标准，不告诉它你的结论。
            判定只有四种：通过、部分通过、不通过、没验。没有亲眼看到结果的一律算「没验」。
            """))
            parts.append(limits)
            parts.append(LA("""
            交给我的报告：
            第一行是结论，用大白话：可以收 / 还不能收，几条标准里通过几条，最要紧的是什么。
            然后一张表：标准｜怎么试的｜看到了什么｜判定｜证据（命令和输出、截图，或 文件:行）。
            没通过的每条写：差什么、怎么重现、修起来多大（小 / 中 / 大）。
            最后两小段：「要你亲自看的」（审美、手感、业务判断，每条给我一分钟内能照做的步骤）；「没验的」和原因。
            收不收由我定，不要把计划里的状态改成 accepted。
            """))
        case .bugs:
            parts.append(LA("请在\(t.place)里找出还没被发现的 bug。我不写代码，会照你的报告决定先修哪个。"))
            parts.append(known(t))
            parts.append(LA("""
            怎么查：
            1. 先列清单：有哪些入口（页面上的按钮、接口、命令、定时任务），每个入口读写什么数据。这张清单就是「查完没有」的分母。
            2. 排先后：碰到钱、账号、会丢数据的先查，再查改得多、修得多的地方。
            3. 每个入口过这六类，不适用的跳过：
               - 输入：空的、特别长的、0 和负数、中文和符号、跨天跨时区的日期；
               - 顺序：连点两次、两个人同时、做到一半退出、跳过前一步；
               - 失败：断网、超时、对方报错、写不进去。错误有没有被吞掉，界面有没有说实话；
               - 状态：第一次用（什么都没有）、数据很多、旧版本留下的数据、重启以后；
               - 计算：屏幕上和导出里的每个数字都对一遍它是怎么算出来的：金额和小数、四舍五入、一条数据都没有时、有退款或取消时、跨天时、翻页的第一页和最后一页；
               - 说法：界面文案、文档、测试写的，和代码真正做的是不是一回事。
            4. 找到疑点先想办法推翻它：前面是不是已经挡住了？真会有人传进这种值吗？推翻不了，就写最短的重现步骤，真的跑一遍。\(run(t))
            5. 确认一个，就全项目搜一遍同样的写法，同一个原因的合成一条。
            什么算 bug：用户会遇到，而且说得出「本来应该怎样」。跑出来的写「已重现」；环境跑不到、但从代码能确定的写「看代码确定」，说明为什么跑不到；规则没写明的（按哪个时区算今天、含不含最后一天），先找项目自己的说明；说明也没写，就按用户所在地的常理判，写明你按什么判的，不要因此放进疑点。其余放进「疑点」，一行一条，不算数。写法、命名、可以更好的重构不要报。
            清单过完就停，不凑数；没查出来也直接说。
            """))
            parts.append(limits)
            parts.append(LA("""
            交给我的报告：
            第一行是结论，用大白话：几个入口查了几个，确认几个 bug，最要紧的是哪个、用户会碰到什么。
            每个 bug 一段，按严重排：用户会看到什么｜怎么重现（步骤、实际结果、本来应该怎样）｜位置（文件:行）｜原因｜改法和大小（小 / 中 / 大）。
            严重程度：高 = 丢数据、算错钱、主要功能用不了、看到别人的数据；中 = 能绕过去，或只在少数情况出现；低 = 小毛病。
            最后一张覆盖表：入口 × 六类，标出查了、没查、不适用；没查的写原因。
            """))
        case .simulate:
            parts.append(LA("请把自己当成真的用户，把\(t.place)从头到尾用一遍，找出会卡住、看不懂、出错的地方。我不写代码，会照你的报告决定先改哪里。"))
            parts.append(known(t))
            parts.append(LA("""
            怎么测：
            1. 定人：从项目说明和功能里定 3–4 种真实用户（比如第一次来的、天天用的、着急又不熟悉电脑的、管理员），每人写一句「他今天想办成什么事」。
            2. 每人走一条主线：从他真正会进来的地方开始，只靠界面上看得见的东西往下走，不看代码找答案，不直接调接口跳步骤。\(run(t))
            3. 走通以后再加意外，每条主线挑最可能发生的 3 种：填错或留空、断网或对方没反应、刷新或退出再回来、连点两次、什么数据都没有、数据特别多、登录过期或权限不够。
            4. 每一步都记：做了什么 → 以为会怎样 → 真的怎样（截图或输出）→ 等了几秒 → 有没有犹豫、看不懂。
            5. 界面说「成功」不算数，去数据或日志里核对是不是真的成了。
            结果分三种：办成了、办成了但费劲、没办成。问题分五种：走不下去、点了没反应、说的和做的不一样、数据不对、看不懂。
            """))
            parts.append(limits)
            parts.append(LA("""
            交给我的报告：
            第一行是结论，用大白话：几种用户里几种能办成事，最该先改的是哪三处。
            每种用户一张走查表，就是第 4 条那几列。
            问题清单按影响排：谁在哪一步遇到什么｜怎么重现｜截图或输出｜属于哪一种｜改法和大小（小 / 中 / 大）。
            做得好的写 1–3 条，也只写亲自试过的，改的时候别弄丢。
            没走到的路和原因。主线能做成反复跑的脚本就告诉我，要不要留在项目里我来定。
            """))
        case .security:
            parts.append(LA("请站在攻击者那边，给\(t.place)做一次安全审计，找出别人真的能用来拿数据、拿钱、拿权限的漏洞。这是我自己的项目，我授权做这次检查。我不写代码，会照你的报告决定先堵哪个。"))
            parts.append(known(t))
            let lines = t.usesAI ? LA("四") : LA("三")
            let ai = t.usesAI ? LA("；\n   - 用到了 AI：外面进来的内容能不能指挥它、它能动用哪些工具和数据、它的输出有没有被直接当成代码、网页或查询来用") : ""
            parts.append(LA("""
            怎么查：
            1. 先画清楚三样：谁能碰到它（没登录的陌生人、普通用户、管理员、外部服务、能往里塞内容的人）；什么值得偷或破坏（钱、账号、个人资料、密钥、付费额度）；有哪些入口。入口清单就是分母。
            2. 按\(lines)条线查：
               - OWASP Top 10:2025 十类：访问控制、配置错误、依赖和供应链、加密、注入、设计缺陷、登录认证、数据完整性、日志告警、异常处理。每类写查了什么和结论，不适用的写理由；
               - 权限：做一张「角色 × 入口」表，在测试环境真的发请求。重点试 A 用户拿 B 用户的编号、普通用户调管理员入口、没登录直接调；
               - 业务规则：价格和数量能不能自己改、优惠和试用能不能反复领、能不能跳过付款直接到下一步、同时点两次会怎样\(ai)。
            3. 外面传进来的每个参数，看它最后去了哪里：拼进文件路径、网址、网页、查询还是命令。从输入一路追到出事的地方，看中间有没有已经挡住。能用无害的请求证明就证明（只读、编造的数据）。
            4. 用项目自带的工具查依赖漏洞。查密钥：现在的代码，加上全部提交历史，包括后来删掉的文件（删了文件，历史里还在）。搜的时候就只让命令输出文件名、行号和哪次提交，密钥和个人资料的原文不显示、不写进报告。
            5. 写「没有」「挡住了」之前，先用同一个办法去试一个肯定会中的例子，试得出来才算这个办法管用。
            什么算漏洞：说得出「谁、用什么办法、能拿到什么」。证明了的写「已证明」；不能安全地试、但代码上确定的写「看代码确定」；其余写「需验证」，不算数。没有攻击路径的加固建议合成最后一小段。
            """))
            parts.append(limits + LA("不做会压垮服务的测试。"))
            parts.append(LA("""
            交给我的报告：
            第一行是结论，用大白话：现在能不能放心给人用，最危险的一条写成「一个陌生人可以……」。已经泄露出去的密钥放在最前面。
            漏洞按严重排：谁能利用、能拿到什么｜攻击步骤和结果｜位置（文件:行）｜怎么堵｜改动大小（小 / 中 / 大）。
            严重程度：高 = 不用特殊条件就能拿到别人的数据、钱、权限，或者执行代码；中 = 要满足某个条件；低 = 影响很小。
            再给两张表：十类覆盖表、角色 × 入口权限表。最后写没查的和原因。
            """))
        case .gap:
            parts.append(LA("请把\(t.place)和成熟产品、公开标准放在一起比，告诉我差在哪、哪些值得补。我不写代码，会照你的报告决定补哪几条。"))
            parts.append(known(t))
            parts.append(LA("""
            怎么比：
            1. 先说清它给谁用、帮他办成什么事，再定 6–8 个比较项，每项写明怎么量（比如：办成主要的事要几步、出错以后怎么恢复、第一次用多久上手、有多快、键盘和读屏能不能用、数据安不安全、有没有测试）。
            2. 选 3 个对照：一个用户最熟悉的成熟产品，一个还在更新、看得到代码的开源项目，一份公开标准（网页看 WCAG 和 OWASP ASVS，苹果平台看 Apple HIG，接口看对应的规范）。写明为什么选它、看的是哪个版本、哪天看的。
            3. 对方的做法要有出处：官方文档、源码位置，或者亲自操作的截图，附链接。宣传页上的话不算。查不到就写「没查到」，不要写成「他们没有」。
            4. 我们的现状也要有证据：真的用一遍，或写出 文件:行，不凭印象。
            5. 每个差距先问：他们这么做的前提（用户量、团队、行业要求）我们有没有。没有的写「不跟」和理由。
            搜索时只用通用的词，不要把项目名、代码和数据发到外面。
            """))
            parts.append(LA("""
            交给我的报告：
            第一行是结论，用大白话：整体差多少，最该补的是哪一条，补了用户会得到什么。
            对照表：比较项｜他们怎么做（出处）｜我们现在怎样（证据）｜差距｜对用户的影响。一样的、我们做得更好的也写上。
            该补的最多 5 条，影响大、工作量小的排前面：做成什么样算好（能判对错的一句话）｜大小（小 / 中 / 大）｜第一步做什么。
            再给 1–2 条我们有机会做得比他们更好的，说明凭什么。最后列出不跟的和理由。
            只出对比，不改代码，不改计划，也不要开工。
            """))
        case .fix:
            parts.append(LA("请修\(t.place)的 bug。") + (t.fixes >= 3 ? LA("这一块近 \(t.days) 天修了 \(t.fixes) 次 bug，先把修复记录按原因分组，看有没有同一个原因反复出现。") : "") + LA("\n没说清是哪个 bug 的话，先看下面的修复记录和看板「诊断」里的问题，列出来问我修哪个。"))
            parts.append(known(t))
            parts.append(LA("""
            先不改代码：
            1. 重现它，亲眼看到坏的样子。重现不了就停下，写清试过什么、还缺什么信息。
            2. 从出错的地方一路往上追，找到第一个不对的数据是从哪来的，不停在报错那一行。
            3. 全项目搜：同一个原因还在哪里出问题，谁在用这段代码。
            4. 给我诊断：症状｜根因（文件:行 和证据）｜影响范围｜改法（比较两种，说为什么选这个）｜怎么验证。我说可以，再动手。
            动手以后：
            5. 先写一个能重现问题的测试，看它红；改完看它绿；把改动撤掉再看它红一次，证明测试真的管用。
            6. 跑全部测试，报通过了几项、一共几项。
            7. 不改测试去迁就结果，不加掩盖错误的兜底，不顺手重构别的地方。
            同一个问题改了两次还不行，就停下，推翻原来的判断重新分析。
            报告第一行写：修好了 / 修了一部分 / 没修好，以及用户现在会看到什么。
            """))
        case .read:
            parts.append(LA("请只读、不改任何文件，用大白话给我讲清楚\(t.place)是怎么工作的。"))
            parts.append(known(t))
            parts.append(LA("""
            1. 它对外提供什么，谁在调用它，为什么需要它；
            2. 一次典型的请求或操作，在这一块里依次经过哪几个文件、哪几个函数，用一张文字流程图画出来；
            3. 它依赖哪些别的块和外部服务，哪一个出问题会让它整个不能用；
            4. 新人改这里最容易踩的坑。
            每条都写出依据（文件和行号），推断的地方标「推断」。
            """))
        case .plan:
            parts.append(LA("请看\(t.place)，提出 1–3 条值得排进后续版本的改进。"))
            parts.append(known(t))
            parts.append(LA("""
            根据上面的事实和你读代码看到的情况，每条写：
            解决什么问题、影响谁、不做会怎样（紧急程度：必须 / 应该 / 可以）、工作量（小 / 中 / 大）、怎么验收、依赖哪些别的工作。
            按紧急程度排序。只写建议给我挑，不要改 docs/versions.json，也不要开始做。
            """))
        }
        // Past 300 code files, one session cannot read them all, so the instruction asks for the full list and the
        // batches first, checks only the first batch this time and lists the rest as not checked.
        if t.files > 300, [.accept, .bugs, .simulate, .security, .gap].contains(self) {
            parts.insert(LA("这里有 \(num(t.files)) 个代码文件，一次查不完。先给我完整的清单和分几批、先后顺序，这次只把最要紧的第一批查透，其余的列在「没查的」里，下次接着来。"), at: parts.count - 1)
        }
        if let r = record { parts.append(r) }
        parts.append(card(t))
        parts.append(Self.tail)
        return parts.joined(separator: "\n\n")
    }

    private func known(_ t: CommandTarget) -> String {
        guard let h = t.head, !t.facts.isEmpty else { return LA("看板还没分析过它的代码，先自己读一遍。") }
        return (h.isEmpty ? LA("看板读出的事实（这个仓库还没有提交）：\n") : LA("看板按提交 \(h.prefix(7)) 读出的事实：\n"))
            + t.facts.map { "- " + $0 }.joined(separator: "\n")
    }

    /// How to really run this kind of project.
    private func run(_ t: CommandTarget) -> String {
        let web = LA("网页用真的浏览器打开来点，电脑宽度和手机宽度 390 各一遍，顺便看控制台有没有报错。")
        let apple = LA("苹果应用编译后打开真的应用来试（iPhone 应用用模拟器），看截图判断；你点不到的地方写成步骤，让我照着点。")
        let none = LA("没有界面的，站在调用它的人那边真的发请求、跑命令，看返回的和存下来的数据。")
        if t.surfaces.isEmpty { return web + apple + none }
        return t.surfaces.map { $0 == .web ? web : $0 == .apple ? apple : none }.joined()
    }

    private var limits: String {
        LA("边界：这次只检查，不改项目里的任何文件，问题先记下。只在本机或测试环境做，用编造的数据；不碰线上，不用真实用户的数据，不真的付款、发消息，不删东西。要起服务就按项目的规则来，用完关掉；临时文件放系统临时文件夹。跑不起来就写明卡在哪，不要用「看代码应该没问题」代替。")
    }

    /// What a check finds has to come back to the board's Diagnostics panel, or it is lost in the chat.
    private var record: String? {
        guard [.accept, .bugs, .simulate, .security].contains(self) else { return nil }
        let kind = self == .security ? "漏洞" : "bug"  // not UI text: board-finding's kind code; Diagnostics groups by it
        // The kind, the severity (`高` / `中` / `低`, high / medium / low) and the source are codes board-finding takes as they are, in any language.
        return LA("""
        最后把确认了的问题逐条记到看板（不写进项目仓库），我会在「诊断」里挑着修：
        \(Diag.tool) add --kind \(kind) --severity 高|中|低 --title "一句话" --where 文件:行 --detail "怎么重现、影响谁" --source "\(rawValue)"
        「疑点」「需验证」「没验」的不要记。
        """)
    }

    private func card(_ t: CommandTarget) -> String {
        LA("开工时用 \(Diag.cardTool) 登记任务卡，写清工作类型和对应的计划条目")
            + (t.scope.isEmpty ? LA("。") : LA("，范围（scope_paths）写 \(t.scope)，这样看板结构图上这一块会亮，改到范围外也会标出来。"))
    }
}

extension CommandTarget {
    init(node x: ArchNode, graph g: ArchGraph, repo: String, plan: PlanFile.Version?) {
        // Everything here becomes sentences of the instruction (place, facts), never words on a page.
        let layer = ["F": LA("前端（用户看到的）"), "M": LA("中端（接口与业务逻辑）"), "B": LA("后端（数据与存储）"), "T": LA("测试"), "O": LA("工具与部署")][x.layer] ?? x.layer
        // Name each link; say so when only test files use it (the map draws those dashed).
        let testOnly: (ArchEdge?) -> String = { e in (e.map { $0.n > 0 && $0.t >= $0.n } ?? false) ? LA("（只有测试在用）") : "" }
        let callers = x.inn.sorted { $0.value > $1.value }.prefix(4).compactMap { k, _ in g.nodes[k].map { $0.name + testOnly(g.edge(into: x.id, from: k)) } }
        let callees = x.out.sorted { $0.value > $1.value }.prefix(4).compactMap { k, _ in g.nodes[k].map { $0.name + testOnly(g.edge(from: x.id, to: k)) } }
        place = LA("项目 \(repo) 的") + (x.id.isEmpty ? LA("整个系统") : LA("「\(x.name)」这一块（路径 \(x.id)）"))
        facts = [LA("\(num(x.files)) 个代码文件，约 \(num(x.loc)) 行，其中测试文件 \(num(x.tests)) 个") + (x.id.isEmpty ? "" : LA("，按位置和写法归在\(layer)"))]
        if !callers.isEmpty { facts.append(LA("谁在用它：\(callers.joined(separator: LA("、")))")) }
        if !callees.isEmpty { facts.append(LA("它在用谁：\(callees.joined(separator: LA("、")))")) }
        if !x.svc.isEmpty { facts.append(LA("外部服务：\(x.svc.prefix(6).map(\.shownName).joined(separator: LA("、")))")) }
        facts.append(LA("近 \(g.days) 天被 \(num(x.churn)) 次提交改过，其中修 bug \(num(x.fix)) 次、安全相关 \(num(x.sec)) 次") + (x.todo > 0 ? LA("，代码里有 \(num(x.todo)) 处 TODO/FIXME") : ""))
        if !x.fixes.isEmpty { facts.append(LA("最近的修复：\(x.fixTitles(3))")) }
        head = g.head
        scope = x.id.isEmpty ? "" : (x.isFile ? "[\"\(x.id)\"]" : "[\"\(x.id)/**\"]")
        surfaces = Self.surfaces(g.rootNode)
        usesAI = (x.id.isEmpty ? x : g.rootNode ?? x).svc.contains { $0.kind == Self.aiKind }
        files = x.files; fixes = x.fix; days = g.days
        // The plan is about the project; one block of it has no criteria of its own.
        if x.id.isEmpty { (criteria, accepted) = Self.criteria(plan) }
    }

    /// A project the board has not analysed: no facts, the rest is the same.
    init(project: String, path: String, plan: PlanFile.Version?) {
        place = LA("项目 \(project)（\(path)）")
        (criteria, accepted) = Self.criteria(plan)
    }
}
