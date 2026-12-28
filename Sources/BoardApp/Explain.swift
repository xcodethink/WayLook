import SwiftUI

// MARK: - Plain words for the board's terms, on hover
//
// For Feature / Defect / Risk / Debt / Delivery · type pending / Process & records and the board's other terms.
// The system tooltip is slow to come and is a single grey line; this one comes after a third of a second and has room
// for an example. Every text says what the board really counts: the classes follow CommitClass in
// CommitFeed.swift (what the commit message says first, then which files it changed), the plan words follow the plan
// calculator's classifyCommit.

struct Term: Equatable {
    let name: String        // the key: explain() looks a term up by it, in Chinese whatever the page's language
    let title: String       // the name as the page shows it
    let plain: String
    let example: String

    /// Built once for each language, the first time that language wants it, so a hover costs no lookups in the word list.
    /// Read from the main thread only (the pages and their hovers).
    static var all: [Term] {
        let code = Lang.shared.code
        if let t = built[code] { return t }
        let t = list(); built[code] = t
        return t
    }
    private static var built: [String: [Term]] = [:]

    // not UI text: the name at the start of each row is the glossary key; the page shows the words in the L() after it
    private static func list() -> [Term] { [
        Term(name: "特性", title: L("特性"), plain: L("给用户加了新东西，或者让原来的东西更好用。"), example: L("加一个导出按钮；改页面文案、改界面。")),  // not UI text: glossary key
        Term(name: "缺陷", title: L("缺陷"), plain: L("把坏的、错的修好。救火和撤回改动也算这一类。"), example: L("点保存没反应，修好了。")),  // not UI text: glossary key
        Term(name: "风险", title: L("风险"), plain: L("跟安全、隐私、合规有关的改动。现在不做，以后可能出事。"), example: L("补上权限检查；换掉有漏洞的依赖包。")),  // not UI text: glossary key
        Term(name: "债务", title: L("债务"), plain: L("用户看不见的整理：重构、提速、测试、自动检查、升级依赖。欠久了，后面每次改动都更慢、更容易坏。"), example: L("把一个太长的文件拆开；给老功能补测试。")),  // not UI text: glossary key
        Term(name: "交付·类型待定", title: L("交付·类型待定"), plain: L("看不出是哪一类：提交说明没写清，或者没带改动的文件。看板不猜，单独列出来。"), example: L("提交说明只写了「更新」。")),  // not UI text: glossary key
        Term(name: "过程与记录", title: L("过程与记录"), plain: L("没有直接改产品：写计划、调研、审计、交接和发布记录。有用，但占得太多，说明力气没花在产品上。"), example: L("写交接说明、更新发布记录。")),  // not UI text: glossary key
        Term(name: "过程占比", title: L("过程占比"), plain: L("一周的提交里，过程与记录占多少。四根柱子是最近四周，最右边是这一周。一周不到 10 次提交就不算，数太少没有意义。"), example: L("这周 40 次提交，12 次是写记录，占比 30%。")),  // not UI text: glossary key
        Term(name: "计划内", title: L("计划内"), plain: L("提交说明里写了计划条目的编号，所以知道它在做哪一项。"), example: L("「feat(A2): 加导出按钮」对应 A2 这一项。")),  // not UI text: glossary key
        Term(name: "计划外", title: L("计划外"), plain: L("改了代码，但没写对应计划里的哪一项。可能是漏写编号，也可能是做了你没要的事。"), example: L("计划里没有换配色，AI 自己换了。")),  // not UI text: glossary key
        Term(name: "事故处理", title: L("事故处理"), plain: L("紧急救火：线上坏了、撤回改动、最严重的那一档问题。不算计划内，也不算跑偏。"), example: L("网站打不开了，先撤回刚上线的那一版。")),  // not UI text: glossary key
        Term(name: "记录类", title: L("记录类"), plain: L("只写文档、日志、交接和发布记录，没有改功能。"), example: L("「docs: 更新发布记录」。")),  // not UI text: glossary key
        Term(name: "草稿", title: L("草稿"), plain: L("AI 起草的版本计划，你还没点头。条目和范围都可能变，这时候不该开始写代码。"), example: L("看完觉得行，就点「批准定版」。")),  // not UI text: glossary key
        Term(name: "定版", title: L("定版"), plain: L("你批准了这一版做哪几项、做到什么算好、哪天到期。之后范围不动，新想法先放停车场。"), example: L("8 月这一版只做 5 项，定了就不加。")),  // not UI text: glossary key
        Term(name: "停车场", title: L("停车场"), plain: L("做的过程中冒出来的新想法，先记在这里，这一版不做，下一版再挑。"), example: L("做导出时想到「顺便做个打印」，先停在这里。")),  // not UI text: glossary key
        Term(name: "这一版不做", title: L("这一版不做"), plain: L("定版时就写明不碰的东西，免得越做越多。AI 做了这里面的事，就是跑偏。"), example: L("这一版不做手机版。")),  // not UI text: glossary key
        Term(name: "验收", title: L("验收"), plain: L("你照着步骤自己试一遍，决定算不算做完。AI 说做完了不等于验收。"), example: L("打开导出页，点一下，文件真的下载了。")),  // not UI text: glossary key
        Term(name: "证据", title: L("证据"), plain: L("证明这一项真的做完的东西：测试结果、截图或说明，放在项目里能打开。"), example: L("一份写着「24 项测试全过」的记录。")),  // not UI text: glossary key
        // Conversation list, System map, Allowance page
        Term(name: "任务卡", title: L("任务卡"), plain: L("AI 开工时自己登记的一张卡：要解决什么、分几步、在不在计划里。没登记，看板就看不出做到第几步，也不猜。"), example: L("「第 3/7 步」「计划内」都是从这张卡读来的。")),  // not UI text: glossary key
        Term(name: "计划未登记", title: L("计划未登记"), plain: L("AI 登记了任务，但没写这件事在不在计划里，所以看板不下判断。"), example: L("任务卡里「计划」那一栏空着。")),  // not UI text: glossary key
        Term(name: "token", title: "token", plain: L("AI 每读写一小段字就记一次数，额度按这个数扣。"), example: L("让 AI 读一个很长的文件，比问一句话用得多得多。")),
        Term(name: "花在产品上", title: L("花在产品上"), plain: L("这些用量里，有多少落在项目的代码上。其余的是文档、规则、临时文件，和没有改文件的讨论。"), example: L("40% 就是每用 10 份额度，4 份在写代码。")),  // not UI text: glossary key
        Term(name: "AI 写出", title: L("AI 写出"), plain: L("AI 回复里写出来的文字和代码。它读进去的不算在这里。"), example: L("改一个大文件，读进去很多，写出来可能只有几行。")),  // not UI text: glossary key
        Term(name: "子任务", title: L("子任务"), plain: L("这个对话又派出去的 AI 帮手有几个。它们用掉的也算在这个对话头上。"), example: L("让它同时查三件事，它派了 3 个。")),  // not UI text: glossary key
        Term(name: "前端", title: L("前端"), plain: L("用户看得见、点得到的部分。"), example: L("登录页、按钮、弹窗。")),  // not UI text: glossary key
        Term(name: "中端", title: L("中端"), plain: L("按规则干活的部分：接到页面的请求，算好结果，再去存取数据。"), example: L("检查密码对不对、算要付多少钱。")),  // not UI text: glossary key
        Term(name: "后端", title: L("后端"), plain: L("存数据的地方，和读写数据的代码。在这张图里只指这一部分。"), example: L("用户资料表、订单表。")),  // not UI text: glossary key
        Term(name: "外部服务", title: L("外部服务"), plain: L("别人家的、你的代码直接去用的服务。它出问题，你的软件也会受影响。"), example: L("收款、发邮件、地图。")),  // not UI text: glossary key
        Term(name: "测试", title: L("测试"), plain: L("专门检查产品有没有坏的代码。用户用不到它，少了它，改坏了没人知道。"), example: L("自动登录一遍，看能不能进去。")),  // not UI text: glossary key
        Term(name: "工具与部署", title: L("工具与部署"), plain: L("帮忙造软件、把软件放到网上的代码，不是软件本身。"), example: L("打包脚本、发布设置。")),  // not UI text: glossary key
        Term(name: "引用", title: L("引用"), plain: L("一块代码用到了另一块。改了被用的那一块，用它的都可能跟着受影响。块之间的「几处引用」，是每个文件用到另一块里几个名字、导入了几次，加起来；同一个名字在一个文件里只算一处。页头的「文件间引用」数的是文件对：两个文件之间不管用了几处，都算一条。"), example: L("登录页用到「账号」这一块，图上就有一条线。")),  // not UI text: glossary key
        Term(name: "改动次数", title: L("改动次数"), plain: L("最近这段时间里，有多少次提交改过这里的代码文件。一次提交改了这里好几个文件也只算一次。改得多，说明正在做，也可能说明一直没定下来。"), example: L("「改 12」就是 12 次提交碰过它。")),  // not UI text: glossary key
        Term(name: "修复次数", title: L("修复次数"), plain: L("改动里有几次是在修 bug。撤回改动不算，所以跟提交动态里的「缺陷」不是一个数：那边每个提交都算，撤回也算。一块地方反复修，多半是根上的问题没解决。"), example: L("「修 8」：这一块值得先查原因。")),  // not UI text: glossary key
        Term(name: "代码行", title: L("代码行"), plain: L("代码文件里不是空行的行数，注释也算。"), example: L("一个 100 行的文件里有 8 行是空的，算 92 行。")),  // not UI text: glossary key
        Term(name: "安全相关", title: L("安全相关"), plain: L("改动里有几次跟安全、隐私有关。"), example: L("补权限检查、换掉有漏洞的依赖。")),  // not UI text: glossary key
        Term(name: "TODO", title: "TODO", plain: L("代码里写着「以后再补」的地方，现在还有几处。"), example: L("「TODO：这里还没处理断网」。")),
        Term(name: "又坏了", title: L("又坏了"), plain: L("这个问题以前没了，现在又出现。说明上次没有真正解决，先查清为什么没守住，再修。"), example: L("上周修好的登录报错，这周又有人碰到。")),  // not UI text: glossary key
    ] }
    /// The same thing under the label a tight column gives it.
    static let alias = ["次改动": "改动次数", "次修 bug": "修复次数", "次安全相关": "安全相关", "处 TODO（现在）": "TODO", "外部系统": "外部服务"]  // not UI text: all glossary keys
    static func named(_ n: String) -> Term? { let n = alias[n] ?? n; return all.first { $0.name == n } }
}

/// The words inside the bubble. `fact`: what this mark says right now (「Commits: 12 (30%)」).
struct TermNote: View {
    let t: Term
    let fact: String?
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(t.title).font(.system(size: 13, weight: .semibold))
                if let fact { Text(fact).font(T.small).foregroundStyle(.secondary) }
            }
            Text(t.plain).font(T.body).fixedSize(horizontal: false, vertical: true)
            Text(L("例如：") + t.example).font(T.small).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
        .padding(14).frame(width: 290, alignment: .leading)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Color.primary.opacity(0.14)))
    }
}

/// One bubble at a time, in a small panel of its own that takes neither clicks nor the keyboard: hovering a filter
/// button must not cost the user the click on it, which a system popover can.
final class ExplainPanel {
    static let shared = ExplainPanel()
    private var panel: NSPanel?
    private weak var owner: NSView?

    /// Under the word, or above it when there is no room; always inside the screen.
    static func origin(for size: NSSize, under r: NSRect, in screen: NSRect) -> NSPoint {
        let x = min(max(r.minX, screen.minX + 8), screen.maxX - size.width - 8)
        let below = r.minY - size.height - 6
        return NSPoint(x: x, y: below >= screen.minY + 8 ? below : max(screen.minY + 8, min(r.maxY + 6, screen.maxY - size.height - 8)))
    }

    func show(_ t: Term, fact: String?, at v: NSView) { present(AnyView(TermNote(t: t, fact: fact)), at: v) }

    /// Any bubble, in the same panel and place as a term's (the sentences behind a short line: `floatNote`).
    func present(_ content: AnyView, at v: NSView) {
        guard let w = v.window else { return }
        let host = NSHostingView(rootView: content.pageLanguage())
        let size = host.fittingSize
        let p = panel ?? {
            let p = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
            p.isOpaque = false; p.backgroundColor = .clear; p.hasShadow = true
            p.ignoresMouseEvents = true; p.level = .popUpMenu; p.hidesOnDeactivate = true; p.isReleasedWhenClosed = false
            p.animationBehavior = .none
            return p
        }()
        panel = p; owner = v
        p.appearance = v.effectiveAppearance
        p.contentView = host
        let r = w.convertToScreen(v.convert(v.bounds, to: nil))
        p.setFrame(NSRect(origin: Self.origin(for: size, under: r, in: (w.screen ?? NSScreen.main)?.visibleFrame ?? r), size: size), display: true)
        p.orderFront(nil)
    }

    func hide(_ v: NSView) { if owner === v { panel?.orderOut(nil); owner = nil } }
}

/// Sits behind the word, as large as the word, and watches the mouse; it never takes part in clicks.
private struct HoverAnchor: NSViewRepresentable {
    let term: Term
    let fact: String?
    func makeNSView(context: Context) -> ExplainAnchorView { ExplainAnchorView() }
    func updateNSView(_ v: ExplainAnchorView, context: Context) { v.term = term; v.fact = fact }
    static func dismantleNSView(_ v: ExplainAnchorView, coordinator: ()) { v.leave() }
}

final class ExplainAnchorView: NSView {
    var term: Term?
    var fact: String?
    /// A bubble of its own instead of a term's (`floatNote`).
    var note: AnyView?
    private var wait: DispatchWorkItem?

    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeInActiveApp, .inVisibleRect], owner: self))
    }
    override func mouseEntered(with event: NSEvent) { enter() }
    override func mouseExited(with event: NSEvent) { leave() }
    override func viewWillMove(toWindow w: NSWindow?) { if w == nil { leave() } }

    func enter() {
        wait?.cancel()
        let w = DispatchWorkItem { [weak self] in
            guard let self else { return }
            if let note = self.note { ExplainPanel.shared.present(note, at: self) }
            else if let term = self.term { ExplainPanel.shared.show(term, fact: self.fact, at: self) }
        }
        wait = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35, execute: w)
    }
    func leave() { wait?.cancel(); wait = nil; ExplainPanel.shared.hide(self) }
}

extension View {
    /// Hover explanation for one of the board's terms; a word that is not in the list gets none.
    @ViewBuilder func explain(_ name: String, fact: String? = nil) -> some View {
        if let t = Term.named(name) { background(HoverAnchor(term: t, fact: fact)).accessibilityHint(t.plain) } else { self }
    }
}
