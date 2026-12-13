import Foundation
import AppKit
import Combine

/// What the app does while it runs in the background. Stored in UserDefaults; Settings edits the
/// same keys with `@AppStorage`, so the defaults here and there must match.
enum BackgroundPrefs {
    static let keepRunningKey = "keepRunningInMenuBar"
    static let memoryAlertsKey = "alertMemoryPressure"
    static let junkAlertsKey = "alertJunk"
    static let junkThresholdKey = "junkAlertGB"
    static let loginPromptDismissedKey = "loginPromptDismissed"

    static let junkThresholds = [1, 2, 5, 10]

    private static func bool(_ key: String, _ fallback: Bool) -> Bool {
        UserDefaults.standard.object(forKey: key) as? Bool ?? fallback
    }
    /// Closing the window leaves the app in the menu bar instead of quitting it.
    static var keepRunning: Bool { bool(keepRunningKey, true) }
    static var memoryAlerts: Bool { bool(memoryAlertsKey, true) }
    static var junkAlerts: Bool { bool(junkAlertsKey, true) }
    static var junkThresholdGB: Int { UserDefaults.standard.object(forKey: junkThresholdKey) as? Int ?? 2 }
}

/// Watches memory pressure and junk while the app runs, window open or not, and raises a
/// notification with a way to act: Free Up Memory, or Clean Now / Review for junk.
@MainActor
final class BackgroundWatcher {
    private unowned let state: AppState
    private var bag: Set<AnyCancellable> = []
    private var junkTimer: Timer?

    // Memory: alert after 30 s of elevated pressure, then not again until pressure has gone back
    // to normal and at least 30 minutes have passed.
    private var elevatedSince: Date?
    private var memoryArmed = true
    private var lastMemoryAlert: Date?
    private static let sustained: TimeInterval = 30
    private static let memoryCooldown: TimeInterval = 30 * 60

    // Junk: checked a few minutes after launch, then every 6 hours. Alerts at most daily, unless
    // the pile grew by another gigabyte.
    private static let firstJunkCheck: TimeInterval = 5 * 60
    private static let junkInterval: TimeInterval = 6 * 3600
    private static let junkCooldown: TimeInterval = 24 * 3600
    private static let lastJunkAlertKey = "lastJunkAlert"
    private static let lastJunkAlertSizeKey = "lastJunkAlertSize"
    private static let gigabyte: Int64 = 1_000_000_000

    init(state: AppState) { self.state = state }

    func start() {
        guard bag.isEmpty else { return }
        state.memory.$snapshot
            .sink { [weak self] snap in self?.check(memory: snap) }
            .store(in: &bag)
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.firstJunkCheck) { [weak self] in
            Task { await self?.checkJunk() }
        }
        let t = Timer(timeInterval: Self.junkInterval, repeats: true) { [weak self] _ in
            Task { @MainActor in await self?.checkJunk() }
        }
        t.tolerance = 600
        RunLoop.main.add(t, forMode: .common)
        junkTimer = t
    }

    // MARK: Memory

    private func check(memory snap: MemorySnapshot) {
        guard snap.pressure >= .warning else {
            elevatedSince = nil
            memoryArmed = true
            return
        }
        let now = Date()
        let since = elevatedSince ?? now
        elevatedSince = since
        guard BackgroundPrefs.memoryAlerts, memoryArmed, now.timeIntervalSince(since) >= Self.sustained,
              lastMemoryAlert.map({ now.timeIntervalSince($0) >= Self.memoryCooldown }) ?? true else { return }
        memoryArmed = false
        lastMemoryAlert = now
        Task { await postMemoryAlert(snap) }
    }

    private func postMemoryAlert(_ snap: MemorySnapshot) async {
        // The apps holding the most, helpers included, as Free Up Memory counts them.
        let running = AppMemoryGroup.quittableApps()
        let processes = state.memory.processes
        let groups = await Task.detached(priority: .utility) {
            AppMemoryGroup.groups(apps: running, processes: processes)
        }.value
        let top = groups.prefix(3).map { "\($0.name) \(Format.bytes($0.footprint))" }
        var body = "\(Format.percent(snap.usedFraction)) of memory is in use"
        if snap.swap > 0 { body += " and \(Format.bytes(snap.swap)) has spilled to disk" }
        body += "."
        if !top.isEmpty { body += " Using the most: \(Self.list(top))." }
        body += " Quit what you're not using to free it up."
        Notifier.send(.memory, title: snap.pressure == .critical ? "Memory is running out" : "Memory pressure is elevated",
                      body: body)
    }

    // MARK: Junk

    private func checkJunk() async {
        let junk = state.junk
        guard BackgroundPrefs.junkAlerts, !junk.isScanning, !junk.isCleaning else { return }
        if junk.lastScan.map({ Date().timeIntervalSince($0) > 3600 }) ?? true {
            await junk.scan()
        }
        let size = junk.selectedSize
        let threshold = Int64(BackgroundPrefs.junkThresholdGB) * Self.gigabyte
        guard size >= threshold else { return }

        let defaults = UserDefaults.standard
        let last = defaults.object(forKey: Self.lastJunkAlertKey) as? Date
        let lastSize = Int64(defaults.integer(forKey: Self.lastJunkAlertSizeKey))
        let due = last.map { Date().timeIntervalSince($0) >= Self.junkCooldown } ?? true
        guard due || size >= lastSize + Self.gigabyte else { return }
        defaults.set(Date(), forKey: Self.lastJunkAlertKey)
        defaults.set(Int(size), forKey: Self.lastJunkAlertSizeKey)

        let biggest = junk.groups.filter { $0.selectedSize > 0 }.sorted { $0.selectedSize > $1.selectedSize }
        let named = biggest.prefix(2).map { "\($0.title) \(Format.bytes($0.selectedSize))" }
        let more = biggest.count > 2 ? " and \(biggest.count - 2) more" : ""
        Notifier.send(.junk, title: "\(Format.bytes(size)) of junk to clean",
                      body: "\(named.joined(separator: ", "))\(more). Everything ticked is safe to remove; apps rebuild it when needed.")
    }

    /// The notification's Clean Now: cleans what System Junk has ticked, without opening the window.
    func cleanJunkNow() async {
        let junk = state.junk
        if !junk.scanned { await junk.scan() }
        guard junk.selectedSize > 0 else { return }
        let result = await junk.clean()
        state.refreshVolume()
        let body = result.failed > 0
            ? "\(result.failed) item(s) were in use and stay for now."
            : "Caches, logs and other junk are gone. Apps rebuild what they need."
        Notifier.send(.junkCleaned, title: "Cleaned \(Format.bytes(result.freed))", body: body)
    }

    private static func list(_ items: [String]) -> String {
        guard items.count > 1 else { return items.first ?? "" }
        return items.dropLast().joined(separator: ", ") + " and " + items.last!
    }
}
