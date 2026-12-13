import Foundation
import AppKit
import Combine

/// Tracks memory over time: a short rolling window feeds the live chart, while a
/// longer per-app history is used to spot processes whose footprint keeps climbing
/// (a memory-leak signature) and to flag apps eating a significant share of RAM.
@MainActor
final class MemoryMonitor: ObservableObject {

    @Published private(set) var snapshot: MemorySnapshot = SystemMetrics.currentMemory()
    @Published private(set) var history: [MemorySnapshot] = []
    @Published private(set) var processes: [ProcessMemory] = []
    @Published private(set) var swapUsed: UInt64 = 0
    @Published private(set) var leakSuspects: [ProcessMemory] = []
    @Published private(set) var hogs: [ProcessMemory] = []        // apps using a big slice of RAM

    /// Apps whose footprint exceeds this fraction of total RAM are flagged as "hogs".
    var hogFraction: Double = 0.10
    private let historyLimit = 120          // chart window (~ a few minutes at 2s)
    private let longTermLimit = 60          // per-process samples kept: the trend reads the last 45

    private var longTerm: [String: [(Date, UInt64)]] = [:]   // key -> samples
    private var notifiedLeaks: Set<String> = []
    private var timer: Timer?
    private var interval: TimeInterval = 0
    private var started = false
    private var sampling = false
    /// Running GUI apps by pid, read on the main thread and refreshed when apps launch or quit.
    private var apps: [pid_t: ProcessSampler.AppIdentity]?
    private var workspaceObservers: [NSObjectProtocol] = []
    /// Windows and panels showing live memory. With none, sampling slows down to save energy.
    private var viewers = 0
    private static let liveInterval: TimeInterval = 2
    private static let backgroundInterval: TimeInterval = 10

    #if DEBUG
    /// Screenshot rendering shows a fixed reading instead of this Mac's own.
    func loadSample(_ s: MemorySnapshot) {
        snapshot = s
        history = Array(repeating: s, count: 30)
        processes = []; leakSuspects = []; hogs = []; swapUsed = 0
    }
    #endif

    func start() {
        guard !started else { return }
        started = true
        let center = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didTerminateApplicationNotification] {
            workspaceObservers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.apps = nil }
            })
        }
        tick()
        schedule()
    }

    func stop() {
        started = false
        interval = 0
        timer?.invalidate()
        timer = nil
        workspaceObservers.forEach { NSWorkspace.shared.notificationCenter.removeObserver($0) }
        workspaceObservers = []
    }

    /// A view showing live memory appeared (or went away): sample every 2 s while any is on
    /// screen, every 10 s in the background.
    func attach() { viewers += 1; schedule() }
    func detach() { viewers = max(0, viewers - 1); schedule() }

    private func schedule() {
        guard started else { return }
        let wanted = viewers > 0 ? Self.liveInterval : Self.backgroundInterval
        guard wanted != interval || timer == nil else { return }
        let speedingUp = wanted < interval
        interval = wanted
        timer?.invalidate()
        let t = Timer(timeInterval: wanted, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.tick() }
        }
        t.tolerance = wanted * 0.2   // lets macOS batch wake-ups
        RunLoop.main.add(t, forMode: .common)
        timer = t
        if speedingUp { tick() }     // fresh numbers the moment a window opens
    }

    private func tick() {
        guard !sampling else { return }   // a slow sample never queues up behind another
        sampling = true
        let apps = self.apps ?? ProcessSampler.runningApps()
        self.apps = apps
        Task.detached(priority: .utility) {
            let snap = SystemMetrics.currentMemory()
            let swap = SystemMetrics.swapUsed()
            let procs = ProcessSampler.sample(apps: apps)
            await MainActor.run {
                self.sampling = false
                self.ingest(snapshot: snap, swap: swap, processes: procs)
            }
        }
    }

    private func ingest(snapshot snap: MemorySnapshot, swap: UInt64, processes procs: [ProcessMemory]) {
        snapshot = snap
        swapUsed = swap
        history.append(snap)
        if history.count > historyLimit { history.removeFirst(history.count - historyLimit) }

        // Update long-term per-process history and compute growth trend.
        var enriched: [ProcessMemory] = []
        let now = snap.timestamp
        var seen: [String: [(Date, UInt64)]] = [:]
        seen.reserveCapacity(procs.count)
        for var p in procs {
            let key = p.bundleID ?? p.name
            var samples = seen[key] ?? longTerm[key] ?? []
            samples.append((now, p.footprint))
            if samples.count > longTermLimit { samples.removeFirst(samples.count - longTermLimit) }
            seen[key] = samples
            // Slope over the recent window so a process that grew at launch
            // and then plateaued isn't flagged forever.
            p.trendBytesPerSec = Self.slope(Array(samples.suffix(45)))
            p.sampleCount = samples.count
            enriched.append(p)
        }
        longTerm = seen   // processes that exited are forgotten
        processes = enriched

        // Leak suspects: sustained upward footprint growth.
        let suspects = enriched.filter { $0.isLeakSuspect }
            .sorted { $0.trendBytesPerSec > $1.trendBytesPerSec }
        leakSuspects = suspects

        // Hogs: apps over the configured share of total RAM.
        let threshold = UInt64(Double(snap.total) * hogFraction)
        hogs = enriched.filter { $0.isApp && $0.footprint >= threshold }

        // Notify once per offender.
        for s in suspects where !notifiedLeaks.contains(s.bundleID ?? s.name) {
            notifiedLeaks.insert(s.bundleID ?? s.name)
            Notifier.send(.leak, title: "Possible memory leak",
                          body: "\(s.name) is steadily growing (\(Format.ratePerMinute(s.trendBytesPerSec))). It now uses \(Format.bytes(s.footprint)).",
                          id: "leak-\(s.bundleID ?? s.name)")
        }
    }

    /// Forget a process from leak tracking once handled, so it can be re-flagged later if it recurs.
    func clearTracking(for p: ProcessMemory) {
        let key = p.bundleID ?? p.name
        longTerm[key] = nil
        notifiedLeaks.remove(key)
    }

    /// Least-squares slope (bytes/second) over the sample window.
    private static func slope(_ samples: [(Date, UInt64)]) -> Double {
        guard samples.count >= 3, let t0 = samples.first?.0 else { return 0 }
        let xs = samples.map { $0.0.timeIntervalSince(t0) }
        let ys = samples.map { Double($0.1) }
        let n = Double(samples.count)
        let sumX = xs.reduce(0, +), sumY = ys.reduce(0, +)
        let sumXY = zip(xs, ys).reduce(0) { $0 + $1.0 * $1.1 }
        let sumXX = xs.reduce(0) { $0 + $1 * $1 }
        let denom = n * sumXX - sumX * sumX
        guard denom != 0 else { return 0 }
        return (n * sumXY - sumX * sumY) / denom
    }
}
