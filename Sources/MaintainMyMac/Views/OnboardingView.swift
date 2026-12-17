import SwiftUI
import UserNotifications

/// Shown once, as a sheet on the main window: the welcome and the permissions the app uses.
struct OnboardingView: View {
    @EnvironmentObject var permissions: PermissionsManager

    var body: some View {
        setup
            .padding(30)
            .frame(width: 500)
            .background(AppBackground())
            .interactiveDismissDisabled()
            .alert("Turn On Notifications?", isPresented: $permissions.showNotificationsHelp) {
                Button("Open Settings") { permissions.openNotificationSettings() }
                Button("Not Now", role: .cancel) {}
            } message: {
                Text("Notifications for Maintain My Mac are switched off, and macOS asks only once. Switch on Allow Notifications in Settings to hear when an app starts leaking memory. This screen updates when you come back.")
            }
            .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
                permissions.refreshStatuses()
            }
    }

    // MARK: First launch

    private var setup: some View {
        VStack(alignment: .leading, spacing: 0) {
            SectionRule(number: 1, text: "Welcome", trailing: "Setup")
            VStack(alignment: .leading, spacing: 12) {
                AppMark(size: 44)
                Headline(text: "Welcome to Maintain", accent: "My Mac.", size: 26)
                Text("Two permissions let it see and tidy everything. You can change them any time in System Settings.")
                    .font(.callout).foregroundStyle(.secondary)
                    .frame(maxWidth: 420, alignment: .leading)
            }
            .padding(.top, 22)

            VStack(spacing: 0) {
                PermissionRow(number: 1, icon: "externaldrive.fill.badge.checkmark", tint: Theme.appsColor,
                              title: "Full Disk Access",
                              detail: permissions.fullDiskAccess
                                ? "Every folder can be scanned, including Safari, Mail and the Trash."
                                : "Switch on Maintain My Mac in the list that opens. This updates on its own.",
                              status: permissions.fullDiskAccess ? .granted : .action("Open Settings")) {
                    permissions.openFullDiskAccessSettings()
                }
                PermissionRow(number: 2, icon: "bell.badge.fill", tint: Theme.cachesColor,
                              title: "Notifications",
                              detail: notificationDetail,
                              status: notificationStatus, last: true) { permissions.requestNotifications() }
            }
            .overlay(Rectangle().strokeBorder(Theme.line, lineWidth: 1))
            .padding(.top, 22)

            HStack(alignment: .center, spacing: 16) {
                Text("Full Disk Access and Notifications are optional. Without Full Disk Access some folders are skipped.")
                    .font(.caption).foregroundStyle(Theme.faint)
                    .frame(maxWidth: .infinity, alignment: .leading)
                PillButton(title: "Continue", icon: "arrow.right") { permissions.setupComplete = true }
                .controlSize(.extraLarge)
            }
            .padding(.top, 22)
        }
    }

    private var notificationStatus: PermissionRow.Status {
        switch permissions.notifications {
        case .authorized, .provisional, .ephemeral: return .granted
        default: return .action("Allow")
        }
    }

    private var notificationDetail: String {
        permissions.notifications == .denied
            ? "Turned off for now. Tells you when an app starts leaking memory."
            : "Tells you when an app starts leaking memory."
    }
}

/// One permission as a row of a hairline list: icon in a square, title and detail, its number,
/// then the action or a green ON.
private struct PermissionRow: View {
    enum Status: Equatable { case granted; case action(String) }
    let number: Int
    let icon: String
    let tint: Color
    let title: String
    let detail: String
    let status: Status
    var last = false
    let action: () -> Void

    var body: some View {
        HStack(alignment: .center, spacing: 14) {
            IconBox(icon: icon, tint: tint, size: 32)
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 8) {
                    Text(title).font(.system(size: 13.5, weight: .semibold))
                    Text(String(format: "%02d", number)).font(Theme.mono(10.5)).foregroundStyle(Theme.faint)
                }
                Text(detail).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)   // a sheet, not the split view: safe here
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            switch status {
            case .granted:
                HStack(spacing: 5) {
                    Image(systemName: "checkmark").font(.system(size: 10, weight: .bold))
                    Text("ON").font(Theme.mono(11, weight: .semibold)).tracking(0.9)
                }
                .foregroundStyle(Theme.pressureGreen)
                .padding(.horizontal, 10).frame(height: 30)
                .background(Rectangle().fill(Theme.pressureGreen.opacity(0.12)))
            case .action(let label):
                GhostButton(title: label, action: action)
            }
        }
        .padding(.horizontal, 16).padding(.vertical, 14)
        .overlay(alignment: .bottom) { if !last { Rectangle().fill(Theme.line).frame(height: 1) } }
    }
}
