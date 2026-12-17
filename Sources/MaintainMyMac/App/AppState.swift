import Foundation
import SwiftUI
import Combine

// MARK: - Navigation

enum SidebarSection: String, CaseIterable, Identifiable {
    case home = "Overview", cleanup = "Cleanup", protection = "Protection", speed = "Speed",
         applications = "Applications", files = "Files"
    var id: String { rawValue }
    /// The section's pages on this Mac (Battery only where there is one).
    var tabs: [SidebarTab] { SidebarTab.allCases.filter { $0.section == self && $0.isAvailable } }
}

enum SidebarTab: String, CaseIterable, Identifiable {
    case checkup, battery, disk
    case junk
    case privacy, threats, permissions
    case maintenance, login, memory
    case apps, updates, dependencies
    case clutter, duplicates, storage, shredder

    var id: String { rawValue }

    var section: SidebarSection {
        switch self {
        case .checkup, .battery, .disk: return .home
        case .junk: return .cleanup
        case .privacy, .threats, .permissions: return .protection
        case .maintenance, .login, .memory: return .speed
        case .apps, .updates, .dependencies: return .applications
        case .clutter, .duplicates, .storage, .shredder: return .files
        }
    }
    var title: String {
        switch self {
        case .checkup: return "Checkup"
        case .junk: return "System Junk"
        case .privacy: return "Privacy"
        case .threats: return "Threat Check"
        case .permissions: return "App Permissions"
        case .maintenance: return "Maintenance"
        case .login: return "Login Items"
        case .memory: return "Memory"
        case .battery: return "Battery"
        case .disk: return "Storage"
        case .apps: return "Uninstaller"
        case .updates: return "App Updater"
        case .dependencies: return "Dependencies Updater"
        case .clutter: return "Large & Old Files"
        case .duplicates: return "Duplicates"
        case .storage: return "Storage Map"
        case .shredder: return "Shredder"
        }
    }
    var subtitle: String {
        switch self {
        case .checkup: return "Scan everything at once, fix it in one go"
        case .junk: return "Caches, logs, developer and app leftovers"
        case .privacy: return "Browser history, cookies and recent items"
        case .threats: return "Audit what runs automatically and app signatures"
        case .permissions: return "Privacy permissions that are off or no longer needed"
        case .maintenance: return "One-click fixes for a sluggish or glitchy Mac"
        case .login: return "What starts when you log in"
        case .memory: return "Live RAM, swap and leak watch"
        case .battery: return "Health, charge and what drains it"
        case .disk: return "Health, space and the drive behind it"
        case .apps: return "Remove apps completely, or reset them"
        case .updates: return "Newer versions of your apps"
        case .dependencies: return "Outdated Homebrew, npm and Python packages"
        case .clutter: return "Big files and old downloads"
        case .duplicates: return "Identical files, often a second copy in Downloads"
        case .storage: return "See what's taking up space"
        case .shredder: return "Erase files so they can't be recovered"
        }
    }
    var systemImage: String {
        switch self {
        case .checkup: return "sparkles"
        case .junk: return "trash.circle.fill"
        case .privacy: return "hand.raised.fill"
        case .threats: return "shield.lefthalf.filled"
        case .permissions: return "lock.shield.fill"
        case .maintenance: return "wrench.and.screwdriver.fill"
        case .login: return "power"
        case .memory: return "memorychip"
        case .battery: return "battery.75percent"
        case .disk: return "internaldrive.fill"
        case .apps: return "square.grid.2x2.fill"
        case .updates: return "arrow.down.app.fill"
        case .dependencies: return "shippingbox.and.arrow.backward.fill"
        case .clutter: return "doc.fill"
        case .duplicates: return "doc.on.doc.fill"
        case .storage: return "chart.pie.fill"
        case .shredder: return "scissors"
        }
    }
    var tint: Color {
        switch self {
        case .checkup: return Theme.accent
        case .junk: return Theme.cachesColor
        case .privacy: return Theme.downloadsColor
        case .threats: return Theme.pressureGreen
        case .permissions: return Theme.accent2
        case .maintenance: return Theme.developerColor
        case .login: return Theme.accent2
        case .memory: return Theme.pressureGreen
        case .battery: return Theme.pressureGreen
        case .disk: return Theme.brand
        case .apps: return Theme.mediaColor
        case .updates: return Theme.appsColor
        case .dependencies: return Theme.developerColor
        case .clutter: return Theme.documentsColor
        case .duplicates: return Theme.documentsColor
        case .storage: return Theme.appsColor
        case .shredder: return Theme.trashColor
        }
    }
    /// Battery only shows on Macs that have one.
    var isAvailable: Bool { self != .battery || AppState.hasBattery }
}

// MARK: - App state

@MainActor
final class AppState: ObservableObject {
    /// The app's one state, shared with the menu bar panel and notification actions.
    static let shared = AppState()

    @Published var selectedTab: SidebarTab = .checkup

    // Storage
    @Published var volume = VolumeInfo()
    @Published var categories: [StorageCategory] = []
    @Published var isScanningStorage = false
    @Published var scanStatus = ""

    // Apps
    @Published var apps: [InstalledApp] = []
    @Published var isScanningApps = false

    // Login items
    @Published var loginItems: [LoginItem] = []
    @Published var launchAtLogin = false

    // Modules (each its own observable object, injected or passed to its view)
    let memory = MemoryMonitor()
    let battery = BatteryMonitor()
    let disk = DiskMonitor()
    /// Read once: whether this Mac has a battery (decides if the Battery page exists).
    nonisolated static let hasBattery: Bool = {
        #if DEBUG
        if CommandLine.arguments.contains("--render-screenshots") { return true }   // sample battery
        #endif
        return BatteryMonitor.readRegistry() != nil
    }()
    let analyzer = AnalyzerStore()
    let stats = SystemStatsMonitor()
    let junk = CleanModuleStore(producer: JunkScanner.scan)
    let privacy = CleanModuleStore(producer: PrivacyScanner.scan)
    let leftovers = CleanModuleStore(producer: { progress in
        progress("installed apps")
        let ids = LeftoversScanner.installedBundleIDs(apps: AppManager.quickList())
        progress("support folders")
        let items = LeftoversScanner.scan(installedBundleIDs: ids)
        return [CleanGroup(id: "leftovers", title: "App Leftovers",
                           subtitle: "Support files, caches and settings of apps that are no longer installed",
                           icon: "puzzlepiece.extension.fill", tint: Theme.mediaColor, items: items)]
    })
    let threats = ThreatStore()
    let permissionsAudit = CleanModuleStore(rescanAfterClean: true, producer: PermissionsScanner.scan)
    let maintenance = MaintenanceStore()
    let clutter = ClutterStore()
    /// Checks for newer app versions online, only when asked to on the Updater page.
    let updates = UpdatesStore()
    /// Checks Homebrew, npm and Python packages online, only when asked to on its page.
    let dependencies = DependenciesStore()

    // Checkup
    @Published var isCheckingUp = false
    @Published var lastCheckup: Date?
    @Published var isRunningCheckup = false
    @Published var checkupInclude: Set<CheckupModule> = [.cleanup, .protection, .speed]

    // Unified, app-wide notifications + cross-view requests
    @Published var toast: Toast?
    @Published var pendingFreeMemory = false
    /// Settings, shown as a popup over the window (the page behind is blurred).
    @Published var showSettings = false
    @Published var showAbout = false
    @Published var showWhatsNew = false

    private var bag: Set<AnyCancellable> = []

    init() {
        volume = StorageScanner.volumeInfo()
        launchAtLogin = LoginItemsManager.launchAtLoginEnabled
        // Re-publish child-store changes that the sidebar badges and Checkup cards read.
        for publisher in [junk.objectWillChange.eraseToAnyPublisher(),
                          threats.objectWillChange.eraseToAnyPublisher(),
                          maintenance.objectWillChange.eraseToAnyPublisher(),
                          clutter.objectWillChange.eraseToAnyPublisher(),
                          privacy.objectWillChange.eraseToAnyPublisher(),
                          updates.objectWillChange.eraseToAnyPublisher(),
                          dependencies.objectWillChange.eraseToAnyPublisher()] {
            publisher.receive(on: RunLoop.main).sink { [weak self] _ in self?.objectWillChange.send() }.store(in: &bag)
        }
    }

    func notify(_ message: String, _ kind: Toast.Kind = .info) {
        toast = Toast(message: message, kind: kind)
    }
    func dismissToast() { toast = nil }
    func requestFreeMemory() { selectedTab = .memory; pendingFreeMemory = true }
    func refreshVolume() {
        let v = StorageScanner.volumeInfo()
        if v != volume { volume = v }   // unchanged readings shouldn't redraw the window
    }

    /// Memory and junk alerts, which keep working with the window closed.
    lazy var watcher = BackgroundWatcher(state: self)

    func startMonitoring() {
        memory.start()
        stats.start()
        watcher.start()
    }

    /// Jump to the Storage Map drill-down rooted at a path.
    func openAnalyzer(at url: URL, title: String? = nil) {
        analyzer.setRoot(url, title: title)
        selectedTab = .storage
    }

    // MARK: - Checkup (scan every module at once)

    enum CheckupModule: String, CaseIterable, Identifiable {
        case cleanup, protection, speed, applications, files
        var id: String { rawValue }
    }

    func runCheckupScan() async {
        guard !isCheckingUp else { return }
        isCheckingUp = true
        scanApps()
        refreshLoginItems()
        async let j: Void = junk.scan()
        async let t: Void = threats.scan()
        async let p: Void = privacy.scan()
        async let c: Void = clutter.scanLargeFiles()
        _ = await (j, t, p, c)
        lastCheckup = Date()
        isCheckingUp = false
        // Only offer what's actually there.
        checkupInclude = []
        if junk.selectedSize > 0 { checkupInclude.insert(.cleanup) }
        if threats.findings.contains(where: { $0.level == .high }) { checkupInclude.insert(.protection) }
        if maintenance.tasks.contains(where: { $0.selected }) { checkupInclude.insert(.speed) }
    }

    /// The one-click "Run": removes selected junk, high-risk threats and runs the selected
    /// maintenance tasks — whichever of those the person left switched on.
    func runCheckupFixes() async {
        guard !isRunningCheckup else { return }
        isRunningCheckup = true
        var parts: [String] = []
        var kind: Toast.Kind = .success

        if checkupInclude.contains(.cleanup), junk.selectedCount > 0 {
            let r = await junk.clean()
            if r.freed > 0 { parts.append("cleaned \(Format.bytes(r.freed))") }
        }
        if checkupInclude.contains(.protection) {
            for f in threats.findings { if (f.level == .high) != f.selected { threats.toggle(f) } }
            let (n, err) = await threats.removeSelected()
            if n > 0 { parts.append("removed \(n) threat\(n == 1 ? "" : "s")") }
            if err != nil { kind = .warning }
        }
        if checkupInclude.contains(.speed), maintenance.selectedCount > 0 {
            let (msg, k) = await maintenance.runSelected()
            parts.append(msg.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: ".")))
            if k != .success { kind = .warning }
        }
        refreshVolume()
        isRunningCheckup = false
        checkupInclude = []
        notify(parts.isEmpty ? "Nothing needed doing." : parts.joined(separator: " · ").capitalizedFirst, kind)
    }

    // MARK: - Storage

    func scanStorage() {
        guard !isScanningStorage else { return }
        isScanningStorage = true
        Task.detached(priority: .userInitiated) {
            let (vol, cats) = StorageScanner.categories { status in
                Task { @MainActor in self.scanStatus = "Scanning \(status)…" }
            }
            await MainActor.run {
                self.volume = vol
                self.categories = cats
                self.isScanningStorage = false
                self.scanStatus = ""
            }
        }
    }

    // MARK: - Apps

    func scanApps() {
        guard !isScanningApps else { return }
        isScanningApps = true
        Task.detached(priority: .userInitiated) {
            let apps = AppManager.scan()
            await MainActor.run {
                self.apps = apps
                self.isScanningApps = false
            }
        }
    }

    func uninstall(_ app: InstalledApp, leftovers: [UserFile]) throws {
        try AppManager.uninstall(app, leftovers: leftovers)
        apps.removeAll { $0.id == app.id }
    }

    // MARK: - Login items

    func refreshLoginItems() {
        Task.detached(priority: .userInitiated) {
            let items = LoginItemsManager.scan()
            await MainActor.run { self.loginItems = items }
        }
    }

    func toggleLoginItem(_ item: LoginItem, enabled: Bool) throws {
        try LoginItemsManager.setEnabled(enabled, item: item)
        if let idx = loginItems.firstIndex(where: { $0.id == item.id }) {
            loginItems[idx].enabled = enabled
        }
    }

    func removeLoginItem(_ item: LoginItem) throws {
        try LoginItemsManager.remove(item)
        loginItems.removeAll { $0.id == item.id }
    }

    /// Only a real app bundle can be a login item; a development build run from the terminal can't.
    static var canOpenAtLogin: Bool { Bundle.main.bundleIdentifier != nil && Bundle.main.bundleURL.pathExtension == "app" }

    func setLaunchAtLogin(_ on: Bool) {
        guard Self.canOpenAtLogin else {
            notify("Open at Login works in the installed app, not in a development build.", .info)
            return
        }
        do {
            try LoginItemsManager.setLaunchAtLogin(on)
        } catch {
            notify(on ? "macOS didn't add Maintain My Mac to your login items. Move the app to Applications and try again, or add it in System Settings › General › Login Items."
                      : "macOS didn't remove Maintain My Mac from your login items. Remove it in System Settings › General › Login Items.", .error)
        }
        launchAtLogin = LoginItemsManager.launchAtLoginEnabled
        if on && LoginItemsManager.launchAtLoginNeedsApproval {
            notify("Allow Maintain My Mac in Login Items to finish turning this on.", .info)
            LoginItemsManager.openLoginItemsSettings()
        }
    }
}

extension String {
    var capitalizedFirst: String { prefix(1).uppercased() + dropFirst() }
}

// MARK: - Clutter (large & old files, duplicates, downloads)

@MainActor
final class ClutterStore: ObservableObject {
    @Published var largeFiles: [UserFile] = []
    @Published var downloads: [UserFile] = []
    @Published var duplicates: [DuplicateGroup] = []
    @Published var isScanningLarge = false
    @Published var isScanningDuplicates = false
    @Published var isScanningDownloads = false
    @Published var duplicateStatus = ""
    @Published var largeScanned = false
    @Published var duplicatesScanned = false
    @Published var downloadsScanned = false

    func scanLargeFiles() async {
        guard !isScanningLarge else { return }
        isScanningLarge = true
        largeFiles = await Task.detached(priority: .userInitiated) {
            UserFilesScanner.largeFiles(minBytes: 50 * 1024 * 1024, limit: 500)
        }.value
        largeScanned = true
        isScanningLarge = false
    }

    func scanDownloads() async {
        guard !isScanningDownloads else { return }
        isScanningDownloads = true
        downloads = await Task.detached(priority: .userInitiated) { UserFilesScanner.downloads() }.value
        downloadsScanned = true
        isScanningDownloads = false
    }

    func scanDuplicates() async {
        guard !isScanningDuplicates else { return }
        isScanningDuplicates = true
        let roots = DuplicateFinder.defaultRoots.map { FileOps.home.appendingPathComponent($0) }
        duplicates = await Task.detached(priority: .userInitiated) {
            DuplicateFinder.scan(roots: roots) { s in Task { @MainActor in self.duplicateStatus = s } }
        }.value
        duplicatesScanned = true
        isScanningDuplicates = false
        duplicateStatus = ""
    }

    /// Moves files to the Trash and forgets them everywhere. Returns bytes moved.
    func trash(_ files: [UserFile]) -> Int64 {
        let freed = UserFilesScanner.moveToTrash(files)
        let gone = Set(files.map(\.id).filter { !FileOps.exists(URL(fileURLWithPath: $0)) })
        largeFiles.removeAll { gone.contains($0.id) }
        downloads.removeAll { gone.contains($0.id) }
        duplicates = duplicates.compactMap { g in
            var g = g
            g.files.removeAll { gone.contains($0.id) }
            if !g.files.contains(where: { $0.id == g.keep }), let first = g.files.first { g.keep = first.id }
            return g.files.count > 1 ? g : nil
        }
        return freed
    }
}
