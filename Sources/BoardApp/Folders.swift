import SwiftUI
import AppKit

/// The first time the installed app opens with no projects folder set, it asks for one before the board loads.
/// Asked once: cancelling leaves it unset, and the folder can be chosen later in Settings.
@MainActor enum FirstRun {
    private static let askedKey = "projectsFolder.asked"

    static func askForProjectsFolder() {
        guard LoginItem.isInstalledBundle, Paths.setting(.projectsFolder) == nil,
              !UserDefaults.standard.bool(forKey: askedKey) else { return }
        UserDefaults.standard.set(true, forKey: askedKey)
        _ = NSApplication.shared
        NSApp.activate(ignoringOtherApps: true)
        if let path = FolderSettings.choose(message: L("选择放项目的文件夹：看板会列出直接放在里面的每个 git 仓库，不往更深的子文件夹里找。"), prompt: L("就用这个文件夹")) {
            Paths.set(.projectsFolder, path)
        }
    }
}

/// Settings › the three folders: where the projects are, where the board keeps its own data, and the folder of extra
/// Claude accounts. A change is used the next time the board opens: everything that watches a folder starts with it.
struct FolderSettings: View {
    @State private var projects = Paths.setting(.projectsFolder)
    @State private var data = Paths.setting(.dataFolder)
    @State private var profiles = Paths.setting(.profilesFolder)
    @State private var changed = false

    var body: some View {
        Section {
            row(L("项目文件夹"), projects, empty: L("还没选"), key: .projectsFolder) { projects = $0 }
            row(L("数据文件夹"), data, empty: Paths.shown(Paths.data), key: .dataFolder) { data = $0 }
            row(L("多账号文件夹"), profiles, empty: L("没设"), key: .profilesFolder) { profiles = $0 }
            if changed {
                Text(L("改了以后，重新打开看板才用上。"))
                    .font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func row(_ title: String, _ value: String?, empty: String, key: Paths.Setting, update: @escaping (String?) -> Void) -> some View {
        LabeledContent(title) {
            HStack(spacing: 6) {
                Text(verbatim: value.map(Paths.shown) ?? empty)
                    .foregroundStyle(value == nil ? .secondary : .primary)
                    .lineLimit(1).truncationMode(.middle)
                Button(L("选择…")) {
                    guard let p = Self.choose(message: title, prompt: L("就用这个文件夹")) else { return }
                    Paths.set(key, p); update(p); changed = true
                }
                if value != nil, key != .projectsFolder {
                    Button(L("清除")) { Paths.set(key, nil); update(nil); changed = true }
                }
            }
        }
    }

    /// A folder picked in the system's open panel; nil when cancelled.
    @MainActor static func choose(message: String, prompt: String) -> String? {
        let p = NSOpenPanel()
        p.canChooseDirectories = true; p.canChooseFiles = false; p.allowsMultipleSelection = false
        p.canCreateDirectories = true
        p.message = message; p.prompt = prompt
        return p.runModal() == .OK ? p.url?.path : nil
    }
}
