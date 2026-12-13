import Foundation
import UserNotifications
import AppKit
import Combine

/// Tracks the system access the app uses (Full Disk Access, Notifications) and the one-time welcome.
@MainActor
final class PermissionsManager: ObservableObject {
    static let shared = PermissionsManager()

    @Published var fullDiskAccess = false
    @Published var notifications: UNAuthorizationStatus = .notDetermined
    /// The app's own popup for when macOS has already turned notifications off and won't ask again.
    @Published var showNotificationsHelp = false
    /// The one-time welcome (permissions) has been seen. Remembered across launches.
    @Published var setupComplete = UserDefaults.standard.bool(forKey: "setupComplete") {
        didSet { UserDefaults.standard.set(setupComplete, forKey: "setupComplete") }
    }

    /// Run everything we can at launch. Notifications are asked for only from the welcome screen:
    /// macOS shows its prompt once per app, so it should come when the person can see why.
    func runStartupFlow() {
        refreshStatuses()
    }

    /// Runs each time the app comes forward, so it only publishes what actually changed:
    /// an unchanged value would still redraw every view that watches this object.
    func refreshStatuses() {
        let access = Self.hasFullDiskAccess()
        if access != fullDiskAccess { fullDiskAccess = access }
        // The notification center only exists for a real .app bundle (not `swift run`).
        guard Bundle.main.bundleIdentifier != nil else { return }
        UNUserNotificationCenter.current().getNotificationSettings { settings in
            let status = settings.authorizationStatus
            Task { @MainActor in if status != self.notifications { self.notifications = status } }
        }
    }

    // MARK: Notifications

    /// Shows the macOS prompt the first time. macOS never shows it again once answered, so after a
    /// "Don't Allow" this raises the app's own popup instead, which leads to Notifications settings.
    func requestNotifications() {
        guard Bundle.main.bundleIdentifier != nil else { return }
        UNUserNotificationCenter.current().getNotificationSettings { settings in
            let status = settings.authorizationStatus
            Task { @MainActor in
                self.notifications = status
                if status == .notDetermined {
                    UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in
                        Task { @MainActor in self.refreshStatuses() }
                    }
                } else if status == .denied {
                    self.showNotificationsHelp = true
                }
            }
        }
    }

    // MARK: Full Disk Access

    /// macOS only opens these for apps with Full Disk Access. Probing several matters: which of them
    /// exist varies by macOS version and by Mac (the per-user TCC database is gone on recent macOS,
    /// and Mail or Messages folders only exist once those apps were used).
    nonisolated static func hasFullDiskAccess() -> Bool {
        let fm = FileManager.default
        let home = fm.homeDirectoryForCurrentUser.path
        let protectedFiles = ["/Library/Application Support/com.apple.TCC/TCC.db",
                              home + "/Library/Application Support/com.apple.TCC/TCC.db"]
        let protectedFolders = [home + "/Library/Safari", home + "/Library/Mail", home + "/Library/Messages"]

        for path in protectedFiles where fm.fileExists(atPath: path) {
            guard let handle = try? FileHandle(forReadingFrom: URL(fileURLWithPath: path)) else { continue }
            defer { try? handle.close() }
            if (try? handle.read(upToCount: 1)) != nil { return true }
        }
        for path in protectedFolders where fm.fileExists(atPath: path) {
            if (try? fm.contentsOfDirectory(atPath: path)) != nil { return true }
        }
        return false
    }

    func openFullDiskAccessSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles") {
            NSWorkspace.shared.open(url)
        }
    }

    // MARK: Notifications settings

    func openNotificationSettings() {
        let id = Bundle.main.bundleIdentifier ?? "app.maintainmymac"
        if let url = URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension?id=\(id)") {
            NSWorkspace.shared.open(url)
        }
    }
}
