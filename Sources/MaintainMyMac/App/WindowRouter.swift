import SwiftUI
import AppKit

/// Brings the main window back from anywhere: the menu bar panel, a notification, a Dock click.
/// With "keep running" on, closing the window leaves the app in the menu bar (no Dock icon);
/// opening it again puts the Dock icon back.
@MainActor
enum WindowRouter {
    /// SwiftUI's opener for the main window, captured from a view (the window itself or the
    /// menu bar icon), since only views can read it.
    static var openWindow: OpenWindowAction?
    private static weak var mainWindow: NSWindow?
    private static var closeObserver: NSObjectProtocol?
    /// Set when macOS opened the app at login: the window then stays closed until asked for.
    static var hideFirstWindow = false

    static func showMain(tab: SidebarTab? = nil) {
        if let tab { AppState.shared.selectedTab = tab }
        NSApp.setActivationPolicy(.regular)
        if let mainWindow {
            mainWindow.makeKeyAndOrderFront(nil)
        } else {
            openWindow?(id: AppWindow.main)
        }
        NSApp.activate(ignoringOtherApps: true)
    }

    /// The main window's smallest size, which is also the size it opens at.
    static let minimumSize = NSSize(width: 1060, height: 700)

    private static func zoomedMinimum(_ zoom: Double) -> NSSize {
        NSSize(width: (minimumSize.width * zoom).rounded(), height: (minimumSize.height * zoom).rounded())
    }

    /// Larger text zooms the whole window, so its smallest size grows with it and nothing is clipped.
    static func applyZoom(_ zoom: Double) {
        guard let window = mainWindow else { return }
        let size = zoomedMinimum(zoom)
        window.contentMinSize = size
        let current = window.contentLayoutRect.size
        if current.width < size.width || current.height < size.height {
            window.setContentSize(NSSize(width: max(current.width, size.width), height: max(current.height, size.height)))
        }
    }

    /// Called by `MainWindowAccessor` once the main window exists.
    static func adopt(_ window: NSWindow) {
        guard window !== mainWindow else { return }
        mainWindow = window
        // Every open looks the same: smallest size, centred on the screen, rather than wherever
        // the window was last closed.
        window.isRestorable = false
        window.setFrameAutosaveName("")
        let size = zoomedMinimum(LiveTheme.a11y.zoom)
        window.contentMinSize = size
        window.setContentSize(size)
        window.center()
        if let closeObserver { NotificationCenter.default.removeObserver(closeObserver) }
        closeObserver = NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: window,
                                                               queue: .main) { _ in
            MainActor.assumeIsolated {
                mainWindow = nil
                // Leave the Dock; the menu bar icon stays.
                if BackgroundPrefs.keepRunning { NSApp.setActivationPolicy(.accessory) }
            }
        }
        if hideFirstWindow {
            hideFirstWindow = false
            DispatchQueue.main.async { window.close() }
        }
    }
}

/// Reports the hosting window to `WindowRouter`. Put it in the main window's background.
struct MainWindowAccessor: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView { Tracker() }
    func updateNSView(_ nsView: NSView, context: Context) {}

    private final class Tracker: NSView {
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard let window else { return }
            MainActor.assumeIsolated { WindowRouter.adopt(window) }
        }
    }
}

/// Hands SwiftUI's window opener to `WindowRouter` as soon as the view appears.
struct CaptureWindowOpener: ViewModifier {
    @Environment(\.openWindow) private var openWindow
    func body(content: Content) -> some View {
        content.onAppear { WindowRouter.openWindow = openWindow }
    }
}
