import SwiftUI

/// What changed in this version, in the user's own terms, and the two places it shows: a window
/// that greets you once after an update, and a section inside About. Written for the person using
/// the app: what they can now do, not how it was built. Fixes go under one plain line.
enum WhatsNew {
    struct Group: Identifiable { let title: String; let items: [String]; var id: String { title } }

    /// Notes for the version running. Shipped with the app; nothing is fetched.
    static let groups: [Group] = [
        Group(title: "New", items: [
            "Dependencies Updater finds outdated Homebrew, npm, pip and other packages, and updates them. Virtual environments for your projects get their own list, and a warning before anything changes.",
            "Uninstaller has a big search, a filter with companies (all of Microsoft's apps at once), and sorting by last used, name or size. Each app shows how much of the disk it takes.",
            "Hover a reading in Memory to see what it means, with an illustration using your own apps.",
            "Memory explains why swap stays after freeing memory, and offers a restart to clear it.",
            "Themes and accessibility, like the author's website: Modern, Classic and Frutiger Aero looks, text size, contrast, colour-blind correction and reduced motion.",
            "The sidebar folds into a strip of icons instead of disappearing.",
        ]),
        Group(title: "Improved", items: [
            "Click CPU, RAM, Disk or Battery in the top bar to open its page.",
            "Login Items names the app behind each item, and explains what agents and daemons are.",
            "Large & Old Files groups files by type.",
            "About is a window in the app, with these notes.",
        ]),
        Group(title: "Bug fixes", items: [
            "App Store apps such as Goodnotes can be uninstalled again; Finder asks for your password.",
            "Maintain My Mac uses far less memory when left running for a long time.",
            "Clearer text and icons, no emoji, and no focus highlight on buttons you didn't pick.",
            "Settings and About open over the window, and the window always opens centred.",
        ]),
    ]

    static var version: String { AppInfo.version ?? "" }
    private static let seenKey = "whatsNewSeenVersion"

    /// Shown after an update until dismissed with "Don't show again" for this version. Storing the
    /// version, not a yes/no, brings the window back by itself at the next update.
    static var shouldShow: Bool {
        !groups.isEmpty && !version.isEmpty && UserDefaults.standard.string(forKey: seenKey) != version
    }
    static func dismiss(forGood: Bool) {
        if forGood { UserDefaults.standard.set(version, forKey: seenKey) }
    }
}

private struct WhatsNewList: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            ForEach(WhatsNew.groups) { group in
                VStack(alignment: .leading, spacing: 8) {
                    Text(group.title.uppercased()).font(Theme.mono(10.5, weight: .semibold)).tracking(1)
                        .foregroundStyle(.secondary)
                    ForEach(group.items, id: \.self) { item in
                        HStack(alignment: .firstTextBaseline, spacing: 9) {
                            Rectangle().fill(Theme.fill).frame(width: 5, height: 5).offset(y: -2)
                            Text(item).font(.system(size: 12.5))
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
            }
        }
    }
}

/// "What's new in v26.1", inside About.
struct WhatsNewSection: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Image(systemName: "gift").font(.system(size: 15, weight: .semibold)).foregroundStyle(Theme.accent)
                Text("What's new in v\(WhatsNew.version)").font(Theme.display(17))
            }
            WhatsNewList()
        }
    }
}

/// The window that greets you once after an update. Close is the only way out, on purpose: the
/// checkbox is a choice, and it only counts when you leave through the button that reads it.
struct WhatsNewModal: View {
    let close: (_ dontShowAgain: Bool) -> Void
    @State private var dontShowAgain = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .center) {
                HStack(spacing: 10) {
                    Image(systemName: "gift").font(.system(size: 20, weight: .semibold)).foregroundStyle(Theme.accent)
                    Text("What's new in v\(WhatsNew.version)?").font(Theme.display(26))
                }
                Spacer()
                HStack(spacing: 8) {
                    AppMark(size: 22)
                    Text("Maintain My Mac").font(.system(size: 12, weight: .semibold)).foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, 28).padding(.top, 26).padding(.bottom, 18)
            Rectangle().fill(Theme.line).frame(height: 1)

            ScrollView { WhatsNewList().padding(28) }
                .scrollIndicators(.never)
                .frame(maxHeight: 420)

            Rectangle().fill(Theme.line).frame(height: 1)
            HStack(spacing: 12) {
                Toggle(isOn: $dontShowAgain) {
                    Text("Don't show this again until the next update").font(.system(size: 12.5))
                }
                .toggleStyle(.checkbox)
                Spacer()
                Button("Close") { close(dontShowAgain) }
                    .buttonStyle(CraftButtonStyle(kind: .primary(nil)))
                    .keyboardShortcut(.defaultAction)
            }
            .padding(.horizontal, 28).padding(.vertical, 16)
        }
        .frame(width: 600)
        .background(Theme.canvas)
        .overlay(Rectangle().strokeBorder(Theme.lineStrong, lineWidth: 1))
    }
}
