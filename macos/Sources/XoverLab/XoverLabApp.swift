import AppKit
import SwiftUI

@main
struct XoverLabApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @State private var model = AppModel()

    var body: some Scene {
        WindowGroup("XoverLab") {
            ContentView()
                .environment(model)
                .frame(minWidth: 960, minHeight: 640)
        }
        .windowResizability(.contentMinSize)
        .commands {
            CommandGroup(replacing: .newItem) {}
            HelpCommands()
        }

        Window("Disclaimer & Supported Models", id: "disclaimer") {
            DisclaimerView(readOnly: true)
        }
        .windowResizability(.contentSize)
    }
}

struct HelpCommands: Commands {
    @Environment(\.openWindow) private var openWindow

    var body: some Commands {
        CommandGroup(replacing: .help) {
            Button("Disclaimer & Supported Models") { openWindow(id: "disclaimer") }
        }
    }
}

/// Makes the app a regular foreground app with a Dock icon, also when started
/// with `swift run` (outside an .app bundle).
final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}
