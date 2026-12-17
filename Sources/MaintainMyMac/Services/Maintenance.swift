import Foundation
import SwiftUI
import AppKit

// MARK: - Model

struct MaintenanceTask: Identifiable, Equatable {
    enum State: Equatable { case idle, queued, running, done, failed(String) }

    let id: String
    let title: String
    let summary: String
    let details: String
    let icon: String
    let tint: Color
    let needsAdmin: Bool
    /// Suggest running again after this many days.
    let intervalDays: Int
    /// Apps that must be closed first (bundle ids).
    var requiresQuit: [String] = []
    /// Routine upkeep (vs. a fix you run when something's wrong). Only routine tasks are suggested.
    var routine = true
    /// Shell script (run with /bin/sh; as root when `needsAdmin`).
    let script: String

    var selected = false
    var state: State = .idle

    static func == (l: MaintenanceTask, r: MaintenanceTask) -> Bool {
        l.id == r.id && l.selected == r.selected && l.state == r.state
    }
}

enum MaintenanceCatalog {
    private static let lsregister = "/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister"

    static func all() -> [MaintenanceTask] {
        let home = FileOps.home.path
        var tasks: [MaintenanceTask] = [
            MaintenanceTask(
                id: "dns", title: "Flush DNS Cache",
                summary: "Fixes websites that won't load or point to the wrong place.",
                details: "Clears the list of website addresses macOS remembers so they're looked up fresh. Helpful after changing networks, VPNs or DNS settings.",
                icon: "network", tint: Theme.accent, needsAdmin: true, intervalDays: 30,
                script: "dscacheutil -flushcache; killall -HUP mDNSResponder"),
            MaintenanceTask(
                id: "spotlight", title: "Reindex Spotlight",
                summary: "Fixes Spotlight search results that are missing or wrong.",
                details: "Erases and rebuilds the Spotlight index of your startup disk. Indexing runs in the background and can take a while; search will be incomplete until it finishes.",
                icon: "magnifyingglass", tint: Theme.downloadsColor, needsAdmin: true, intervalDays: 180,
                script: "mdutil -E / >/dev/null"),
            MaintenanceTask(
                id: "launchservices", title: "Rebuild Launch Services",
                summary: "Fixes duplicate apps in “Open With” and wrong default apps.",
                details: "Rebuilds the database that maps file types to the apps that open them.",
                icon: "arrow.up.forward.app", tint: Theme.appsColor, needsAdmin: false, intervalDays: 90,
                script: "\(Shell.quote(lsregister)) -r -domain local -domain system -domain user >/dev/null 2>&1; true"),
            MaintenanceTask(
                id: "quicklook", title: "Reset QuickLook",
                summary: "Fixes blank or stale file previews and thumbnails.",
                details: "Clears QuickLook's thumbnail cache and reloads its preview plug-ins.",
                icon: "eye", tint: Theme.mediaColor, needsAdmin: false, intervalDays: 60,
                script: "/usr/bin/qlmanage -r cache >/dev/null 2>&1; /usr/bin/qlmanage -r >/dev/null 2>&1; true"),
            MaintenanceTask(
                id: "fonts", title: "Clear Font Caches",
                summary: "Fixes garbled text and fonts that show up wrong.",
                details: "Removes your font caches; macOS rebuilds them. Takes full effect after you log out and back in.",
                icon: "textformat", tint: Theme.cachesColor, needsAdmin: false, intervalDays: 180,
                script: "/usr/bin/atsutil databases -removeUser >/dev/null 2>&1; true"),
            MaintenanceTask(
                id: "snapshots", title: "Thin Time Machine Snapshots",
                summary: "Frees disk space held by local backup snapshots.",
                details: "Asks macOS to remove local Time Machine snapshots from your startup disk. Your backups on the backup drive are not touched.",
                icon: "clock.arrow.circlepath", tint: Theme.developerColor, needsAdmin: true, intervalDays: 30,
                script: "tmutil thinlocalsnapshots / 999999999999 4 >/dev/null"),
            MaintenanceTask(
                id: "verify", title: "Verify Startup Disk",
                summary: "Checks the startup disk's file system for errors.",
                details: "Runs First Aid in read-only verify mode. If problems are found, repair them with Disk Utility from macOS Recovery.",
                icon: "internaldrive", tint: Theme.pressureGreen, needsAdmin: true, intervalDays: 90,
                script: "diskutil verifyVolume / >/dev/null"),
            MaintenanceTask(
                id: "permissions", title: "Reset Home Folder Permissions",
                summary: "Fixes “you don't have permission” errors in your own folders.",
                details: "Restores the default ownership and permissions of your home folder.",
                icon: "lock.open", tint: Theme.pressureYellow, needsAdmin: true, intervalDays: 365,
                script: "diskutil resetUserPermissions / \(getuid()) >/dev/null"),
        ]

        if FileManager.default.isExecutableFile(atPath: "/usr/sbin/periodic") {
            tasks.append(MaintenanceTask(
                id: "periodic", title: "Run Maintenance Scripts",
                summary: "Runs macOS's daily, weekly and monthly housekeeping now.",
                details: "Rotates system logs and removes temporary files that the system would normally clean up on its own schedule.",
                icon: "calendar.badge.clock", tint: Theme.systemColor, needsAdmin: true, intervalDays: 30,
                script: "periodic daily weekly monthly"))
        }

        let mailDir = FileOps.library.appendingPathComponent("Mail")
        if let version = FileOps.children(mailDir, skipHidden: true)
            .map(\.lastPathComponent).filter({ $0.hasPrefix("V") && Int($0.dropFirst()) != nil })
            .max(by: { Int($0.dropFirst())! < Int($1.dropFirst())! }) {
            let index = "\(home)/Library/Mail/\(version)/MailData/Envelope Index"
            tasks.append(MaintenanceTask(
                id: "mail", title: "Speed Up Mail",
                summary: "Compacts Mail's message index so searching and scrolling feel faster.",
                details: "Rebuilds Mail's envelope database in place. Mail must be closed. Needs Full Disk Access.",
                icon: "envelope", tint: Theme.accent2, needsAdmin: false, intervalDays: 90,
                requiresQuit: ["com.apple.mail"],
                script: "/usr/bin/sqlite3 \(Shell.quote(index)) vacuum"))
        }
        let troubleshooting: Set<String> = ["fonts", "permissions", "spotlight", "verify", "mail"]
        for i in tasks.indices where troubleshooting.contains(tasks[i].id) { tasks[i].routine = false }
        return tasks
    }
}

// MARK: - Store

@MainActor
final class MaintenanceStore: ObservableObject {
    @Published var tasks: [MaintenanceTask] = MaintenanceCatalog.all()
    @Published var isRunning = false
    /// You gave your password this session, so tasks that need it show an open, green lock.
    @Published var adminGranted = false
    @Published var focusedID: String?

    private let defaults = UserDefaults.standard
    private func key(_ id: String) -> String { "maintenance.lastRun.\(id)" }

    init() {
        // Pre-select routine tasks that are due and need neither a password nor a quit app.
        for i in tasks.indices {
            let t = tasks[i]
            tasks[i].selected = isDue(t) && t.routine && !t.needsAdmin && t.requiresQuit.isEmpty
        }
        focusedID = tasks.first?.id
    }

    func lastRun(_ t: MaintenanceTask) -> Date? { defaults.object(forKey: key(t.id)) as? Date }

    func isDue(_ t: MaintenanceTask) -> Bool {
        guard let last = lastRun(t) else { return true }
        return Date().timeIntervalSince(last) > Double(t.intervalDays) * 86_400
    }

    var dueCount: Int { tasks.filter { $0.routine && isDue($0) }.count }
    var selectedCount: Int { tasks.filter(\.selected).count }
    var focused: MaintenanceTask? { tasks.first { $0.id == focusedID } }

    func toggle(_ t: MaintenanceTask) {
        if let i = tasks.firstIndex(where: { $0.id == t.id }) { tasks[i].selected.toggle() }
    }

    var allSelected: Bool { !tasks.isEmpty && tasks.allSatisfy(\.selected) }
    func setAll(_ on: Bool) {
        for i in tasks.indices { tasks[i].selected = on }
    }

    func selectDue() {
        for i in tasks.indices { tasks[i].selected = tasks[i].routine && isDue(tasks[i]) }
    }

    /// Runs the selected tasks: everything needing admin in ONE password prompt,
    /// then the rest as the current user. Returns a one-line summary.
    func runSelected() async -> (String, Toast.Kind) {
        let selected = tasks.filter(\.selected)
        guard !selected.isEmpty, !isRunning else { return ("Select at least one task.", .info) }

        let blocked = selected.filter { t in
            t.requiresQuit.contains { !NSRunningApplication.runningApplications(withBundleIdentifier: $0).isEmpty }
        }
        let runnable = selected.filter { t in !blocked.contains(where: { $0.id == t.id }) }
        for t in blocked { set(t.id, .failed("Quit the app first")) }
        for t in runnable { set(t.id, .queued) }
        isRunning = true

        let admin = runnable.filter(\.needsAdmin)
        let user = runnable.filter { !$0.needsAdmin }
        var failed = blocked.count

        if !admin.isEmpty {
            for t in admin { set(t.id, .running) }
            // Each task writes its own marker so one failure doesn't hide the others' success.
            let marker = FileManager.default.temporaryDirectory.appendingPathComponent("mmm-maint-\(UUID().uuidString)")
            let body = admin.map { t in
                "( \(t.script) ) && echo \(t.id) >> \(Shell.quote(marker.path))"
            }.joined(separator: "; ")
            let out = await Task.detached {
                Shell.runAsAdmin(body + "; true", prompt: "Maintain My Mac needs your password to run maintenance tasks.")
            }.value
            let succeeded = Set(((try? String(contentsOf: marker, encoding: .utf8)) ?? "")
                .split(separator: "\n").map(String.init))
            try? FileManager.default.removeItem(at: marker)
            if !succeeded.isEmpty { adminGranted = true }
            for t in admin {
                if succeeded.contains(t.id) { finish(t) }
                else { set(t.id, .failed(out.cancelled ? "Cancelled" : "Didn't complete")); failed += 1 }
            }
        }

        for t in user {
            set(t.id, .running)
            let ok = await Task.detached { Shell.capture("/bin/sh", ["-c", t.script], timeout: 600).ok }.value
            if ok { finish(t) } else { set(t.id, .failed("Didn't complete")); failed += 1 }
        }

        isRunning = false
        let done = runnable.count - (failed - blocked.count)
        if failed == 0 { return ("Ran \(done) maintenance task\(done == 1 ? "" : "s").", .success) }
        return ("Ran \(done) task\(done == 1 ? "" : "s"); \(failed) didn't complete.", done > 0 ? .warning : .error)
    }

    private func finish(_ t: MaintenanceTask) {
        defaults.set(Date(), forKey: key(t.id))
        set(t.id, .done)
        if let i = tasks.firstIndex(where: { $0.id == t.id }) { tasks[i].selected = false }
    }

    private func set(_ id: String, _ s: MaintenanceTask.State) {
        if let i = tasks.firstIndex(where: { $0.id == id }) { tasks[i].state = s }
    }
}
