import SwiftUI
import ServiceManagement
import AppKit

/// Open at login: supported, on by default, and the user can turn it off.
/// - The default is applied once, the first time the installed app starts. After that the app never turns it
///   back on by itself: turning it off here, or in System Settings › General › Login Items, sticks.
/// - Only an app bundle (…/WayLook.app) registers. A bare binary never touches the login items.
@MainActor @Observable
final class LoginItem {
    static let shared = LoginItem()
    private static let appliedKey = "loginItem.defaultApplied"
    private static let offKey = "loginItem.turnedOffByUser"

    private(set) var status: SMAppService.Status = SMAppService.mainApp.status
    private(set) var lastError: String?

    var isOn: Bool { status == .enabled }
    var needsApproval: Bool { status == .requiresApproval }

    static let isInstalledBundle = Bundle.main.bundlePath.hasSuffix(".app")

    func refresh() { status = SMAppService.mainApp.status }

    /// At launch: turn it on once, unless the user has turned it off before.
    func applyDefault() {
        guard Self.isInstalledBundle else { return }
        let d = UserDefaults.standard
        defer { refresh() }
        guard !d.bool(forKey: Self.appliedKey) else { return }
        d.set(true, forKey: Self.appliedKey)
        if !d.bool(forKey: Self.offKey) && SMAppService.mainApp.status != .enabled {
            do { try SMAppService.mainApp.register() } catch { lastError = error.localizedDescription }
        }
    }

    func set(_ on: Bool) {
        guard Self.isInstalledBundle else { lastError = L("只有装好的看板能设开机启动"); return }
        do {
            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
            UserDefaults.standard.set(!on, forKey: Self.offKey)
            lastError = nil
        } catch { lastError = error.localizedDescription }
        refresh()
    }

    func openSystemSettings() { SMAppService.openSystemSettingsLoginItems() }
}

/// The switch shown in Settings (the menu bar panel has its own).
struct LoginItemToggle: View {
    @State private var item = LoginItem.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Toggle(L("开机自动启动"), isOn: Binding(get: { item.isOn || item.needsApproval }, set: { item.set($0) }))
                .font(.body)
            if item.needsApproval {
                Button { item.openSystemSettings() } label: { Text(L("还要在系统设置的「登录项」里允许一下")).roomy() }
                    .buttonStyle(.link).font(.system(size: 11))
            } else if let e = item.lastError {
                Text(L("没设成：\(e)")).font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
        .onAppear { item.refresh() }
    }
}

/// Settings (⌘,): the few switches the app has.
struct SettingsView: View {
    @Environment(AppModel.self) private var m
    var body: some View {
        Form {
            // No appearance switch: the main window and the menu bar panel are drawn dark only, and this window keeps
            // the system's look. A light main window would need colours of its own: the system's second ink on white
            // is under the 4.5 : 1 contrast line.
            LoginItemToggle()
            Toggle(L("等你超过 15 分钟时发系统通知"), isOn: Binding(get: { m.notifyOn }, set: { m.setNotify($0) }))
            Toggle(L("一个对话一直在开进程时发系统通知"), isOn: Binding(get: { ProcWatch.shared.notifyOn }, set: { ProcWatch.shared.setNotify($0) }))
            DepsCheckToggle()
            TeachSettings()
            UpdateSettings()
            LanguagePicker()
            FolderSettings()
        }
        .formStyle(.grouped)
        .frame(width: 420)
        .padding(.vertical, 8)
    }
}

/// The two things the board asks online (the npm advisory database; GitHub for a project's automated checks) share this
/// switch. On by default; off, the board never goes online by itself.
struct DepsCheckToggle: View {
    @AppStorage(Diag.depsOffKey) private var off = false
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Toggle(L("联网查依赖漏洞和自动检查"), isOn: Binding(get: { !off }, set: { off = !$0 }))
            Text(L("只把依赖清单（package.json 里的名字、版本、各类依赖、workspaces 和 overrides，加上锁文件）发给 npm 漏洞库，不发代码。打开项目的「系统结构」页时自动查，每个项目每天最多一次；点那里的「现在检查」会马上再查一次。关掉以后，看板自己不会联网。"))
                .font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            Text(L("这个开关也管自动检查：项目里有 .github/workflows 的，用这台电脑上的 gh 问 GitHub 这条开发线上每项检查最近一次的结果，只问仓库名和分支，不发代码。打开 WayLook 后第一次看某个项目的「系统结构」页时问一次，之后每个项目每小时最多一次；点那里的「现在检查」会马上再问。"))
                .font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// Use system setting, or one of the nine languages, each by its own name and with how far its words were checked.
/// The board's own words change at once; the few macOS draws itself on reopening.
struct LanguagePicker: View {
    @State private var lang = Lang.shared
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            // The button holds only the language's name: with how far it is checked beside it, a long language does not
            // fit this window (「Français · Traduit automatiquement, non r…」). The menu still lists each language with
            // that, and the line under it says it for the language the pages are in.
            LabeledContent(L("语言")) {
                Menu {
                    Picker(L("语言"), selection: $lang.choice) {
                        Text(L("跟随系统")).tag(Lang.Choice.system)
                        ForEach(Lang.Choice.allCases.filter { $0 != .system }) { c in
                            Text(verbatim: c.name + "  ·  " + Self.checked(c)).tag(c)
                        }
                    }
                    .pickerStyle(.inline).labelsHidden()
                } label: {
                    Text(verbatim: lang.choice == .system ? L("跟随系统") : lang.choice.name)
                }
                .fixedSize()
            }
            if let shown = Lang.Choice(rawValue: lang.code) {
                Text(verbatim: shown.name + "  ·  " + Self.checked(shown))
                    .font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Text(L("菜单栏和窗口按钮里系统自带的几个字，重新打开看板后才换。"))
                .font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }

    /// The Chinese is the original; every other language is machine translated until `Lang.reviewed` lists it.
    static func checked(_ c: Lang.Choice) -> String {
        if c == .zh { return L("原文") }
        if Lang.reviewed[c.rawValue] != nil { return L("已有人校对") }
        return L("机器翻译，未经校对")
    }
}
