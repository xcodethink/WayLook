import SwiftUI

// MARK: - No plan → Plan it
//
// The board starts no work in a project by itself and never picks its version content: the contract is written in
// the project's own conversation, by asking the user one question at a time (the plan rules, §2).
// So "one click" here means: a ready instruction for that project's AI, shown in the confirmation sheet and sent
// where the user chooses. The AI then asks, writes a draft, and writes no code until the user approves the version.

enum PlanStart {
    /// The folder of the plan rules, as the instructions show it (~/…).
    static let spec = Paths.shown(Paths.planDir)

    /// The instruction pasted into the project's own Claude Code session.
    static func prompt(name: String, path: String) -> String {
        LA("""
        给「\(name)」规划第一个版本。

        项目在：\(path)
        这个项目还没有 docs/versions.json（版本合同），WayLook 看不出 AI 做的事是不是我要的。

        请按 \(spec)/版本规范.md 第 2 节来：
        1. 先读这个项目的 README、CLAUDE.md 和最近的提交，弄清它现在做到哪、在往哪走，用几句话告诉我。
        2. 用一问一答的方式问我，一次只问一个问题：这一版的一句话目标（谁能做成什么以前做不成的事）、不超过 7 项（每项是用户看得见的结果）、每项怎么验收、每项的自动检查、每项要关掉的严重问题（项目有 docs/incidents/active-p1-queue.md 时）、这一版不做什么、已知风险、值得花多久（到期日）。每个问题带上你的建议，但版本内容由我定，不要替我挑。
        3. 问完写成 docs/versions.json，status 写 "draft"，格式照 \(spec)/versions.schema.json（示例 \(spec)/versions.example.json）。写完跑 node \(spec)/contract-status.mjs \(path) 看能不能读出来，把结果告诉我。
        4. 我说「批准定版」之前，不写任何代码，也不改其他文件。我说了之后，按第 2 节把 status 改成 "active"、填上 approved_on，单独做一次提交，再开始写代码。
        """)
    }

    static let vscode = URL(fileURLWithPath: "/Applications/Visual Studio Code.app")
    static var hasVSCode: Bool { FileManager.default.fileExists(atPath: vscode.path) }
}

/// The button under the line saying the project has no plan, on the project page.
/// Drafting goes through the same sheet as the other plan actions.
struct PlanStartActions: View {
    let name: String
    let path: String

    static func draft(name: String, path: String) -> SendDraft {
        SendDraft(title: L("起草计划：") + name,
                  what: L("给这个项目规划第一个版本。它先读项目、告诉你现在做到哪，再一次问你一个问题，把你的回答写成草稿。"),
                  scope: L("只写计划文件 docs/versions.json"),
                  size: L("一次对话，要你回答十个左右的问题"),
                  writes: L("只写 docs/versions.json 这一个文件，写成草稿；你说「批准定版」之前不写代码、不改别的文件"),
                  text: PlanStart.prompt(name: name, path: path), repoName: name, repoPath: path,
                  key: PlanAction.key(name, "", "", "start"))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Button { SendCenter.shared.draft = Self.draft(name: name, path: path) } label: { Label(L("让 AI 起草计划"), systemImage: "square.and.pencil") }
                .modifier(PrimaryButton())
                .help(L("先看到指令全文和发到哪，你按「发送」才走"))
            SentNote(key: PlanAction.key(name, "", "", "start"))
            Text(L("点了先看到指令全文、发到哪，你按「发送」才走。它会先说清项目现在做到哪，再一个一个问你，写成草稿；你说「批准定版」之前它不写代码。草稿写好后这里会自己变成计划。"))
                .font(T.small).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// System button styles: Liquid Glass on macOS 26+ (HIG: "Leverage new button styles" instead of custom glass).
struct PrimaryButton: ViewModifier {
    func body(content: Content) -> some View {
        if #available(macOS 26.0, *) { content.buttonStyle(.glassProminent).controlSize(.large) }
        else { content.buttonStyle(.borderedProminent).controlSize(.large) }
    }
}

struct SecondaryButton: ViewModifier {
    func body(content: Content) -> some View {
        if #available(macOS 26.0, *) { content.buttonStyle(.glass).controlSize(.large) }
        else { content.buttonStyle(.bordered).controlSize(.large) }
    }
}
