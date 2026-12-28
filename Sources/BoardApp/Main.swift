import SwiftUI
import AppKit

/// Asks for the projects folder the first time, then starts the app.
@main
enum Entry {
    static func main() {
        FirstRun.askForProjectsFolder()
        BoardApp.main()
    }
}

struct BoardApp: App {
    @State private var model = AppModel.shared
    @NSApplicationDelegateAdaptor(BoardAppDelegate.self) private var delegate

    var body: some Scene {
        Window(Text(verbatim: "WayLook"), id: "main") {   // the app's name, the same in every language
            RootView()
                .environment(model)
                .pageLanguage()
                .modifier(StillBesideOtherApps())
                // Minimum size: sidebar ~230 + a page at least 600 wide + the details column at its narrowest (320) = 1150; 720 high
                // keeps 16:10, the screen's own shape. Only the minimum is fixed: the window still resizes freely above it.
                .frame(minWidth: 1150, minHeight: 720)
        }
        .windowResizability(.contentMinSize)
        .defaultSize(width: 1280, height: 860)
        .commands { LayoutCommands(); TranslateCommands() }

        MenuBarExtra {
            BarPanel().environment(model).pageLanguage()
        } label: {
            BarLabel().environment(model)
        }
        .menuBarExtraStyle(.window)

        Settings {
            SettingsView().environment(model).pageLanguage()
        }
    }
}

/// The board's main window: the widest visible one that is not the menu bar's.
enum AppWindow {
    static var main: NSWindow? {
        NSApp.windows.first { $0.isVisible && $0.frame.width > 600 && !($0.className.contains("StatusBar")) }
    }
}
