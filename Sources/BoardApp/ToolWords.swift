import Foundation

// The sentences the board's helper scripts write in Chinese, in the page's language elsewhere.
//
// The structure scanner (arch_scan.mjs) says why a file sits in its layer and how a service is reached; the plan
// calculator (plan/version/versions-lib.mjs, run through contract-status.mjs) gives the reasons on the plan page; the
// plan checker (plan-check.mjs) gives the findings listed before a version is approved. Their sentences come out in
// Chinese; the board puts each into the page's language where it shows it.
//
// Each line of `lines` is one sentence or word as a script writes it, {} where the script fills something in. Its
// word-list key is the line with each {} written %@ (and % as %%), like every other sentence on the pages. A text is
// that sentence when it is exactly the line with something in each {}. What filled a {} goes into the page's language the same way
// when it is one of these sentences or words, or several of them joined with `、` `和` (and) `·` `；` or `。`; otherwise it stays as it
// came (an item's number, a date, a file name, the title you gave an item: your own words are not translated).
// Two {} side by side cannot be told apart, so what fills them lands in the last one; the translation keeps them side by side.
// A text that matches nothing shows as it came, so a sentence a script adds later shows in Chinese until it is listed
// here, with its translations in the word list. In Chinese nothing is looked up.
enum ToolWords {
    // not UI text: the scripts' own sentences, matched against what they write; each one's translations are in the word list
    static let lines = """
    .sql 数据库文件
    Compose 界面
    Flutter 界面
    Python 界面库
    Python 逻辑代码
    Swift 逻辑代码
    SwiftUI / AppKit 界面
    数据与存储（Swift）
    测试文件
    界面文件 {}
    接口目录 {}/
    接口文件 {}
    数据定义 {}
    目录 {}/
    脚本目录 {}/
    配置文件 {}
    默认：{} 代码
    依赖包 {}
    模块 {}
    代码里直接调用这个地址
    开工日被改了 ({} → {}, {})
    到期日被直接改了 ({} → {}, {}); 到期日只能用「延期」记录改, 原日期要保留
    定版日被改了 ({} → {}, {})
    版本进行中改了规则 ({}); 规则要改, 请改在下一版
    版本进行中把项目改成了「{}」({}); 要停下这一版, 请用「取消这一版」记录
    被改成「已取消」, 没有你批准的取消记录 ({})
    被改成「已发布」, 没有你批准的发布记录 ({})
    状态从「{}」改成了「{}」({}), 定版后不能这样改
    这一版已经{}, {} 又改了里面的项; 结束了的版本不能再改
    这一版的{}被改了, 没有你批准的改条款记录 ({})
    {}「{}」从清单里删掉了 ({}); 不做了要标「砍掉」并记录, 不能删
    {} 的{}被改了, 没有你批准的改条款记录 ({}){}
    ; 这一项已经标了完成
    {} 从「{}」改回了「{}」, 没有你的打回记录 ({})
    用「改条款」记录改了{} ({}); 这一条不能这样改
    定版日写成了 {}, 比今天还晚; 定版日只能是你真正批准的那一天
    {}「{}」不是日历上真实存在的日期
    定版还没提交; 定版要单独一个提交, 当天提交
    定版 {} 天了还没提交, 看板没法核对定版时的条款
    提交历史没读到, 定版以后的改动这次没核对
    定版晚提交 {} 天 (定版日 {}, 提交 {}); 定版要当天提交
    {} 在 {} 的提交里从合同中消失过, 后来又出现; 定过版的版本不能拿掉或改编号
    还没提交的这次修改
    删掉了 {} 条旧的改动记录; 改动记录只增不删
    定版后加了 {}「{}」, 没有你的批准记录
    {}「{}」标成了砍掉, 没有你批准的砍项记录; 这一项仍算没完成
    {} 砍掉后挪去哪没写清 ({})
    「{}」不是现有的草稿版本或停车场编号
    {} 砍掉时没写线上状态 (没上线 / 已撤回 / 藏起来了 / 已上线但不完整)
    {} 砍掉时写的线上状态「{}」看不懂; 只能是 没上线 / 已撤回 / 藏起来了 / 已上线但不完整
    {} 标成了已验收, 但{}{}{}; 只有你能验收
    没有证据
    没有记下你验收时的原话
    {} 的状态「{}」看不懂; 只能是 未开始 / 在做 / AI 说做完了 / 已验收 / 卡住 / 已砍掉
    延期到 {} 没有你的批准记录 (缺批准人或原话)
    延期了 {} 次; 一个版本只能延一次
    延期 {} 天, 超过上限 {} 天
    延期时 ({}) {} 还没完成, 也没有你的打回记录; 只能为你打回的返工延期, AI 自己没做完的只能收尾
    延期时 (现在) {} 还没完成, 也没有你的打回记录; 只能为你打回的返工延期, AI 自己没做完的只能收尾
    有一条看不懂的改动记录 (类型「{}」)
    有一条「改条款」记录改的字段看不懂, 不算数
    「{}」记录 ({}) 缺批准人或你的原话, 不算数
    {} (第 {} 次)
    无日期
    有一条「你确认过」记录 ({}) 对不上任何违规 (确认编号「{}」), 不算数
    空
    {} 没写自动检查 (测试命令或 CI; 确实不需要的写「不适用: 理由」), 没法判断做扎实了没有
    {} 关联了严重问题 {}, 但这个项目没有严重问题清单, 看板没法核对
    {} 关联的严重问题 {} 在问题清单里找不到
    {} 标了完成, 但关联的 {} 个严重问题还没关 ({}), 不算完成
    项目的自动检查最近一次没通过 ({}{}){}
    有检查失败
    ; {} 先别验收
    同时在做 {} 项 ({}); 规则: 一次只做一项, 上一项达标再开下一项
    最近 7 天动了 {} 项 ({}), 每样做一点; 规则: 一项达标再开下一项
    没有到期日
    已过到期日 {} 天, 还有 {} 项没完成
    项数 {} 超过上限 {}
    最近 7 天 {}% 的功能提交不属于这一版 (合并提交也算)
    这一版开始 {} 天来 {}% 的功能提交不属于这一版 (合并提交也算)
    时间过了 {}%, 交付 {}/{}
    {} 项标了完成但没有证据, 不算完成
    {} 项卡住
    定版后有 {} 条改动你还没过目
    版本合同 {} 天没更新, 之后有 {} 次提交
    版本合同被 .gitignore 忽略了 —— 它进不了 git, 看板没法核对历史。把它从 .gitignore 里去掉并提交
    版本合同被 .gitignore 忽略了 —— 它进不了 git, 看板没法核对历史
    把它从 .gitignore 里去掉并提交
    规则里有一条看不懂的「{}」, 看板不会用它; 只认 一版默认天数 / 一版最多几项 / 延期最多几天
    {} 定过版, 现在从合同里消失了
    同时有 {} 个进行中的版本 (规范: 最多 1 个)
    {} 的 status 写的是「{}」, state 写的是「{}」, 两个对不上; 只写 state 就够了, status 删掉或改成对应的值
    {} 是进行中, 但定版日「{}」不是真实日期; 看板没法核对
    {} 是进行中, 但没有定版日; 没定版就开工, 看板没法核对
    {}「{}」({}) 有 {} 处违反版本规则。{}
    {}「{}」标成了已发布, 但还有 {} 项没完成或没验收, 也没经你批准砍掉 (交付 {}/{})
    {}「{}」{}; 定版后有 {} 条改动你还没过目。在版本页看一遍, 没问题就跟 AI 说「看过了」
    规划有 {} 处排不通或违反开工规则 (依赖、环境前提、阶段、版本状态)
    规划有 {} 处要补或要留意
    规划部分读不懂 ({}), 依赖和前提没法检查; 照 versions.schema.json 改正
    这一条是改不回来的历史记录: 看过觉得可以接受, 就跟 AI 说「这几条我知道了」, 原样记下你这句话后不再标红, 但会一直留在版本页上
    这些都是改不回来的历史记录: 看过觉得可以接受, 就跟 AI 说「这几条我知道了」, 原样记下你这句话后不再标红, 但会一直留在版本页上
    其中 {} 条是改不回来的历史记录: 看过觉得可以接受, 就跟 AI 说「这几条我知道了」, 原样记下你这句话后不再标红, 但会一直留在版本页上
    {}改不回来的历史记录: 看过觉得可以接受, 就跟 AI 说「这几条我知道了」, 原样记下你这句话后不再标红, 但会一直留在版本页上
    草稿
    进行中
    已发布
    已取消
    未开始
    在做
    AI 说做完了
    已验收
    卡住
    已砍掉
    开发中
    维护期
    暂停
    加项
    砍项
    延期
    改条款
    打回返工
    重新定版
    取消这一版
    发布收尾
    你确认过
    标题
    目标
    不做清单
    风险
    验收步骤
    相关文件
    可有可无标记
    自动检查
    关联的严重问题
    到期日
    开工日
    规则
    项目模式
    状态
    编号
    定版日
    依赖的条目
    要的环境前提
    优先级 (必须 / 应该 / 可以 / 这版不做)
    一版默认天数
    一版最多几项
    延期最多几天
    「必须」占了 {}/{} 项，超过六成，没给意外留余地（DSDM 的做法是必须项一般不超过六成）
    同时在做 {} 项（{}），一次只做一项
    条目互相等：{}
    这一版属于 {}，但它要用的 {} 还没过阶段门
    这一版没有能开工的：全部卡在{}上
    还没定版
    环境前提
    前面的条目
    历史每天做完的数全是 0，没法预测
    只给区间：最快 {}，最慢 {} 做完剩下 {} 项（{}，不报把握）
    历史只做完 {} 项，不到 12 项
    历史数据前后不稳定
    有 85% 的把握 {} 前做完剩下 {} 项（50% 的把握是 {}）
    按到期日 {} 做完的概率是 {}
    只做「必须」的 {} 项，有 85% 的把握 {} 前做完
    按到期日做完的把握不到一半，请你定：砍掉一部分（先保「必须」），还是拆成两版（定版后到期日不顺延）
    99% 以上
    不到 1%
    热修版没写修的是哪个已发布版本的什么问题
    版本状态「{}」不认识
    状态从「{}」直接跳到「{}」，不允许
    状态和状态记录的最后一条对不上
    没有状态记录（history），看不出这一版是怎么走到这一步的，跳步也查不了
    只有 App 有「审核中」这一步
    到了发布阶段还没有对外版本号
    对外版本号「{}」不符合 {} 的格式
    构建号没有往上加：{} → {}
    构建号要比上一版大（上一版到 {}，这一版从 {} 起）
    放量比例往回降了：{}% → {}%（要停就写「暂停」，不能改小）
    已发布但没有标签
    已发布但更新日志里没有这一版
    开始发布了，却没写回滚方案
    功能开关「{}」没写到期日
    功能开关「{}」{} 到期，还没删
    数据库的「扩」和「收」放在了同一版，旧代码回滚时会出错
    主版本号从 {} 升到 {}，之前的版本没有登记过弃用
    候选（冻结）
    审核中
    放量中
    暂停或撤回
    停止维护
    没写
    """

    private struct Shape { let key: String; let re: NSRegularExpression; let weight: Int }

    private static let table: (exact: [String: String], shapes: [Shape]) = {
        var exact: [String: String] = [:], shapes: [Shape] = []
        for line in lines.split(separator: "\n").map(String.init) where !line.isEmpty {
            let pieces = line.components(separatedBy: "{}")
            let key = pieces.map(Words.escape).joined(separator: "%@")
            if pieces.count == 1 { exact[line] = key; continue }
            let pattern = "^" + pieces.map(NSRegularExpression.escapedPattern(for:)).joined(separator: "(.*?)") + "$"
            guard let re = try? NSRegularExpression(pattern: pattern, options: [.dotMatchesLineSeparators]) else { continue }
            shapes.append(Shape(key: key, re: re, weight: pieces.joined().count))
        }
        // The most specific first: the more fixed words, the less is left to the {}.
        return (exact, shapes.sorted { $0.weight > $1.weight })
    }()

    /// What a page shows for a script's sentence: the page's language outside Chinese, else exactly as it came.
    static func shown(_ s: String) -> String {
        guard !Lang.shared.isChinese else { return s }
        return english(s, inside: false) ?? s
    }

    /// A script's sentence or word in the page's language (its translation, else the English); nil when it is none of
    /// them. `inside`: it fills a {} of another sentence, where a word that starts with a capital followed by a small
    /// letter has its first letter made small.
    static func english(_ s: String, inside: Bool) -> String? {
        if !hasChinese(s) { return s }
        if let key = table.exact[s], let e = WordList.shown(key, in: Lang.shared.code) {
            let out = e.replacingOccurrences(of: "%%", with: "%")
            return inside ? small(out) : out
        }
        // Several sentences joined (the plan checker builds its forecast from pieces) before one sentence with {}: a
        // sentence's last fixed words can also end a longer text, and its last {} would then swallow the other pieces.
        // Joined counts only when every piece is one of the sentences, so a {} that holds `、` or `和` (and) is not split here.
        if let e = joined(s, inside: inside) { return e }
        let ns = s as NSString, whole = NSRange(location: 0, length: ns.length)
        for shape in table.shapes {
            guard let m = shape.re.firstMatch(in: s, range: whole), let format = WordList.shown(shape.key, in: Lang.shared.code) else { continue }
            let args = (1..<m.numberOfRanges).map { k -> String in
                let a = ns.substring(with: m.range(at: k))
                return english(a, inside: true) ?? a
            }
            return filled(format, args)
        }
        return nil
    }

    // not UI text: the marks the scripts join their sentences and words with; split on, never shown as they are
    private static let joins = ["。", "；", " · ", "、", "和"]

    /// What each of `joins` becomes on a page in `code`, in the same order.
    private static func glue(_ code: String) -> [String] {
        switch code {
        case "zh-Hant": return ["。", "；", " · ", "、", "和"]  // not UI text: the marks Traditional Chinese joins with
        case "ja": return ["。", "；", " · ", "、", "と"]       // not UI text: the marks Japanese joins with
        case "ko": return [". ", "; ", " · ", ", ", " 및 "]
        case "es": return [". ", "; ", " · ", ", ", " y "]
        case "fr": return [". ", " ; ", " · ", ", ", " et "]
        case "hi": return ["। ", "; ", " · ", ", ", " और "]
        case "ar": return [". ", "؛ ", " · ", "، ", " و"]
        default: return [". ", "; ", " · ", ", ", " and "]
        }
    }

    /// Several sentences or words joined with one mark: each in the page's language, joined its way; nil when any is none.
    private static func joined(_ s: String, inside: Bool) -> String? {
        let glues = glue(Lang.shared.code)
        for (k, mark) in joins.enumerated() where s.contains(mark) {
            var out: [String] = [], ok = true
            for part in s.components(separatedBy: mark) {
                guard let e = english(part, inside: inside && mark != "。") else { ok = false; break }  // not UI text: a new sentence starts after 。
                out.append(e)
            }
            // A text that ends with 。 leaves an empty last piece, and with it a glue at the end: the space is trimmed off.
            if ok { return out.joined(separator: glues[k]).trimmingCharacters(in: .whitespaces) }
        }
        return nil
    }

    /// Whether the string has Chinese characters or Chinese punctuation (CJK ideographs, CJK symbols and punctuation,
    /// full-width forms).
    static func hasChinese(_ s: String) -> Bool {
        s.unicodeScalars.contains { u in
            (0x3400...0x4DBF).contains(u.value) || (0x4E00...0x9FFF).contains(u.value)
                || (0x3000...0x303F).contains(u.value) || (0xFF00...0xFFEF).contains(u.value)
        }
    }

    private static func small(_ s: String) -> String {
        let c = Array(s)
        guard c.count > 1, c[0].isUppercase, c[1].isLowercase else { return s }
        return c[0].lowercased() + String(c.dropFirst())
    }
}
