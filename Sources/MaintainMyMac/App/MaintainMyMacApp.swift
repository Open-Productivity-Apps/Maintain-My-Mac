import SwiftUI
import AppKit

@main
enum Main {
    @MainActor static func main() {
        #if DEBUG
        if ScreenshotRenderer.isActive { ScreenshotRenderer.run() }
        #endif
        MaintainMyMacApp.main()
    }
}

struct MaintainMyMacApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    // Plain references, not @StateObject: the App must not observe these. If it did, every
    // change (scan progress, a toast) would re-evaluate all scenes and redraw the menu bar icon,
    // which made the menu bar panel slow to open. The views observe them instead.
    private let state = AppState.shared
    private let permissions = PermissionsManager.shared

    var body: some Scene {
        // One main window. Closing it leaves the app in the menu bar (see WindowRouter).
        Window("Maintain My Mac", id: AppWindow.main) {
            RootView()
                .environmentObject(state)
                .environmentObject(permissions)
                .environmentObject(state.memory)
                .environmentObject(state.analyzer)
                .environmentObject(state.battery)
                .environmentObject(state.disk)
                .frame(minWidth: WindowRouter.minimumSize.width, minHeight: WindowRouter.minimumSize.height)
        }
        // No system title bar or toolbar: RootView draws its own sidebar and page header on the canvas.
        .windowStyle(.hiddenTitleBar)
        .defaultSize(WindowRouter.minimumSize)
        .defaultPosition(.center)
        .windowResizability(.contentSize)
        .commands {
            CommandGroup(replacing: .newItem) {}
            CommandGroup(replacing: .appInfo) {
                OpenWindowButton(title: "About Maintain My Mac", id: AppWindow.about)
            }
            CommandGroup(replacing: .appSettings) {
                Button("Settings…") {
                    WindowRouter.showMain()
                    AppState.shared.showSettings = true
                }
                .keyboardShortcut(",", modifiers: .command)
            }
        }

        Window("About Maintain My Mac", id: AppWindow.about) {
            Themed { AboutView() }
        }
        .windowStyle(.hiddenTitleBar)
        .windowResizability(.contentSize)
        .defaultPosition(.center)
        .commandsRemoved()   // opened from the app menu and the sidebar, not listed under Window

        MenuBarExtra {
            Themed {
                MenuBarView()
                    .environmentObject(state)
                    .environmentObject(state.memory)
                    .environmentObject(state.stats)
                    .environmentObject(state.battery)
            }
        } label: {
            // The icon is always there, so it's where the window opener is picked up for
            // notifications and the panel.
            Image(systemName: "sparkles").modifier(CaptureWindowOpener())
        }
        .menuBarExtraStyle(.window)
    }
}

/// Makes the SwiftPM executable behave like a normal foreground app, and keeps it running in the
/// menu bar once the window is closed (unless that's switched off in Settings).
final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        // Opened by macOS at login: start quietly in the menu bar, without the window.
        let atLogin = Self.launchedAsLoginItem && BackgroundPrefs.keepRunning
        WindowRouter.hideFirstWindow = atLogin
        NSApp.setActivationPolicy(atLogin ? .accessory : .regular)
        ThemeStore.shared.applyMode()   // light, dark or the system's, as chosen in Settings
        Notifier.configure()
        AppState.shared.startMonitoring()
        if !atLogin { NSApp.activate(ignoringOtherApps: true) }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        !BackgroundPrefs.keepRunning
    }

    /// Opening the app again (Finder, Spotlight, the Dock) while it runs in the background.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag { WindowRouter.showMain() }
        return false
    }

    /// macOS marks the launch event when it opens an app as a login item.
    private static var launchedAsLoginItem: Bool {
        guard let event = NSAppleEventManager.shared().currentAppleEvent,
              event.eventID == kAEOpenApplication else { return false }
        return event.paramDescriptor(forKeyword: keyAEPropData)?.enumCodeValue == keyAELaunchedAsLogInItem
    }
}
