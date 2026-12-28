import SwiftUI
#if canImport(Sparkle)
import Sparkle
#endif

/// New versions, for the copy downloaded from the website. Only a build with the updater in it (WAYLOOK_UPDATES=1, see
/// Package.swift) whose Info.plist names where versions are published (SUFeedURL) and the key they are signed with
/// (SUPublicEDKey) ever checks; a build packed for download from the website is given both, and turns Sparkle's system
/// profile off (SUEnableSystemProfiling). Sparkle asks once before checking by itself, sends nothing about the Mac, and
/// installs only an archive signed with that key. Settings, data and plans live outside the app, so an update leaves
/// them as they were.
///
/// A check that runs while the app is in the background does not put a window in front of the user: the panel under
/// the menu bar icon shows a line instead, and clicking it opens the update.
@MainActor @Observable
final class Updates: NSObject {
    static let shared = Updates()
    /// The updater is running: this copy checks for new versions.
    private(set) var on = false
    /// Checks by itself, about once a day.
    private(set) var automatic = false
    /// A version found by a check the user did not start, until they open it.
    private(set) var waiting: String?
#if canImport(Sparkle)
    @ObservationIgnored private var controller: SPUStandardUpdaterController?
#endif

    func start() {
#if canImport(Sparkle)
        guard controller == nil, let feed = Bundle.main.object(forInfoDictionaryKey: "SUFeedURL") as? String, !feed.isEmpty else { return }
        let c = SPUStandardUpdaterController(startingUpdater: true, updaterDelegate: nil, userDriverDelegate: self)
        controller = c
        on = true
        automatic = c.updater.automaticallyChecksForUpdates
#endif
    }

    func setAutomatic(_ v: Bool) {
#if canImport(Sparkle)
        controller?.updater.automaticallyChecksForUpdates = v
        automatic = controller?.updater.automaticallyChecksForUpdates ?? false
#endif
    }

    /// Checks now, or brings forward the version already found.
    func check() {
#if canImport(Sparkle)
        controller?.checkForUpdates(nil)
#endif
    }
}

#if canImport(Sparkle)
extension Updates: @preconcurrency SPUStandardUserDriverDelegate {
    var supportsGentleScheduledUpdateReminders: Bool { true }
    /// Sparkle shows a version it found by itself only when the app is in front already; otherwise the panel's line does.
    func standardUserDriverShouldHandleShowingScheduledUpdate(_ update: SUAppcastItem, andInImmediateFocus immediateFocus: Bool) -> Bool {
        immediateFocus
    }
    func standardUserDriverWillHandleShowingUpdate(_ handleShowingUpdate: Bool, forUpdate update: SUAppcastItem, state: SPUUserUpdateState) {
        waiting = handleShowingUpdate || state.userInitiated ? nil : update.displayVersionString
    }
    func standardUserDriverDidReceiveUserAttention(forUpdate update: SUAppcastItem) { waiting = nil }
    func standardUserDriverWillFinishUpdateSession() { waiting = nil }
}
#endif

/// Settings: checking by itself, and checking now. Absent from a copy that does not check.
struct UpdateSettings: View {
    @State private var u = Updates.shared
    var body: some View {
        if u.on {
            VStack(alignment: .leading, spacing: 4) {
                Toggle(L("自动检查新版本"), isOn: Binding(get: { u.automatic }, set: { u.setAutomatic($0) }))
                Text(L("只问一下有没有新版本，不发送这台电脑的任何信息。"))
                    .font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                Button(L("检查更新…")) { u.check() }
            }
        }
    }
}

/// The panel's line for a version found in the background.
struct UpdateLine: View {
    @State private var u = Updates.shared
    var body: some View {
        if let v = u.waiting {
            Button(L("有新版本 \(v)，点这里更新")) { u.check() }
                .buttonStyle(.link).font(.system(size: 12))
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 12).padding(.top, 8)
        }
    }
}
