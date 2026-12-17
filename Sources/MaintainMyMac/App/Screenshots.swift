#if DEBUG
import SwiftUI
import AppKit

/// Debug builds only: `swift run MaintainMyMac --render-screenshots docs/screenshots`
/// draws the README screenshots off-screen and exits. Lists are filled with sample data,
/// so no file names, paths or apps from the Mac that renders them end up in the images.
@MainActor
enum ScreenshotRenderer {
    static let isActive = CommandLine.arguments.contains("--render-screenshots")

    private static let windowSize = CGSize(width: 1180, height: 800)
    private static let scale: CGFloat = 2
    /// `--light` renders the light appearance; dark is the default.
    private static let light = CommandLine.arguments.contains("--light")
    private static var appearance: NSAppearance { NSAppearance(named: light ? .aqua : .darkAqua)! }

    static func run() -> Never {
        let args = CommandLine.arguments
        guard let i = args.firstIndex(of: "--render-screenshots"), i + 1 < args.count else {
            FileHandle.standardError.write(Data("usage: MaintainMyMac --render-screenshots <dir>\n".utf8))
            exit(2)
        }
        let out = URL(fileURLWithPath: args[i + 1], isDirectory: true)
        try? FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)

        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        app.appearance = appearance
        app.finishLaunching()

        let state = AppState()
        let permissions = PermissionsManager()
        permissions.setupComplete = true
        permissions.fullDiskAccess = true
        SampleData.fill(state)
        state.stats.start(interval: 0.5)
        pump(8)   // gather a little CPU history for the menu bar sparkline

        let shots: [(String, SidebarTab)] = [("checkup", .checkup), ("junk", .junk), ("threats", .threats),
                                             ("maintenance", .maintenance), ("privacy", .privacy),
                                             ("permissions", .permissions), ("startup", .login), ("battery", .battery), ("disk", .disk)]
        // `--only <name>` renders a single screen (e.g. while working on one view). `--review` adds
        // screens that aren't in the README: popups, the folded sidebar, newer pages.
        let only = args.firstIndex(of: "--only").flatMap { $0 + 1 < args.count ? args[$0 + 1] : nil }
        var all: [(String, SidebarTab, (AppState) -> Void)] = shots.map { ($0.0, $0.1, { _ in }) }
        if args.contains("--review") {
            all += [("apps", .apps, { _ in }), ("dependencies", .dependencies, { _ in }),
                    ("settings", .checkup, { $0.showSettings = true }), ("about", .checkup, { $0.showAbout = true }),
                    ("whatsnew", .checkup, { $0.showWhatsNew = true }), ("rail", .memory, { _ in })]
        }
        for (name, tab, setup) in all where only == nil || only == name {
            state.selectedTab = tab
            state.showSettings = false; state.showAbout = false; state.showWhatsNew = false
            setup(state)
            UserDefaults.standard.set(name != "rail", forKey: "sidebarVisible")
            let root = RootView()
                .environmentObject(state)
                .environmentObject(permissions)
                .environmentObject(state.memory)
                .environmentObject(state.analyzer)
                .environmentObject(state.battery)
                .environmentObject(state.disk)
                .frame(width: windowSize.width, height: windowSize.height)
                .preferredColorScheme(light ? .light : .dark)
            let image = render(root, size: windowSize, titled: true)
            save(decorate(image, cornerRadius: 12), to: out.appendingPathComponent("\(name).png"))
        }

        let menu = MenuBarView()
            .environmentObject(state)
            .environmentObject(state.memory)
            .environmentObject(state.stats)
            .environmentObject(state.battery)
        let fitting = NSHostingView(rootView: menu).fittingSize
        save(decorate(render(menu, size: fitting, titled: false), cornerRadius: 12),
             to: out.appendingPathComponent("menubar.png"))

        UserDefaults.standard.set(true, forKey: "sidebarVisible")
        print("Rendered \(all.filter { only == nil || only == $0.0 }.count + 1) screenshots to \(out.path)")
        exit(0)
    }

    // MARK: Rendering

    /// A window that stays exactly where it's put, even far off every screen.
    private final class OffscreenWindow: NSWindow {
        override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
        // Draw controls, selection and the window buttons in their active state, as a person sees them.
        override var isKeyWindow: Bool { true }
        override var isMainWindow: Bool { true }
        // AppKit also asks these (private) to decide whether controls draw in their active colours.
        // Debug-only screenshot code; never compiled into release builds.
        @objc(_hasActiveAppearance) func renderActiveAppearance() -> Bool { true }
        @objc(_hasActiveAppearanceIgnoringKeyFocus) func renderActiveIgnoringKeyFocus() -> Bool { true }
        @objc(_hasKeyAppearance) func renderKeyAppearance() -> Bool { true }
        @objc(_hasMainAppearance) func renderMainAppearance() -> Bool { true }
    }

    private static func render<V: View>(_ view: V, size: CGSize, titled: Bool) -> CGImage {
        let style: NSWindow.StyleMask = titled ? [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView]
                                               : [.borderless]
        let frame = CGRect(origin: CGPoint(x: -40_000, y: -40_000), size: size)
        let window = OffscreenWindow(contentRect: frame, styleMask: style, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.appearance = appearance
        // As `.windowStyle(.hiddenTitleBar)` sets up the real window.
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        let hosting = NSHostingView(rootView: view)
        hosting.sceneBridgingOptions = [.toolbars, .title]   // SwiftUI toolbar and title, as in the real window
        window.contentView = hosting
        window.setFrame(frame, display: true)
        window.orderFrontRegardless()
        pump(1.5)   // let onAppear, layout and animations settle

        // The frame view includes the title bar's window buttons; the content view alone doesn't.
        let target = (titled ? window.contentView?.superview : nil) ?? window.contentView!
        let bounds = target.bounds
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil,
                                   pixelsWide: Int(bounds.width * scale), pixelsHigh: Int(bounds.height * scale),
                                   bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                   colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        rep.size = bounds.size
        target.cacheDisplay(in: bounds, to: rep)
        window.orderOut(nil)
        return rep.cgImage!
    }

    /// Rounded window corners, a hairline edge and a soft drop shadow on a transparent canvas.
    private static func decorate(_ image: CGImage, cornerRadius: CGFloat) -> CGImage {
        let w = CGFloat(image.width), h = CGFloat(image.height)
        let pad = 36 * scale
        let ctx = CGContext(data: nil, width: Int(w + pad * 2), height: Int(h + pad * 2), bitsPerComponent: 8,
                            bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        let rect = CGRect(x: pad, y: pad, width: w, height: h)
        let path = CGPath(roundedRect: rect, cornerWidth: cornerRadius * scale, cornerHeight: cornerRadius * scale, transform: nil)

        ctx.saveGState()
        ctx.setShadow(offset: CGSize(width: 0, height: -10 * scale), blur: 30 * scale, color: CGColor(gray: 0, alpha: 0.5))
        ctx.addPath(path)
        ctx.setFillColor(light ? CGColor(red: 0.949, green: 0.945, blue: 0.933, alpha: 1)
                               : CGColor(red: 0.071, green: 0.075, blue: 0.086, alpha: 1))
        ctx.fillPath()
        ctx.restoreGState()

        ctx.saveGState()
        ctx.addPath(path)
        ctx.clip()
        ctx.draw(image, in: rect)
        ctx.restoreGState()

        let edge = rect.insetBy(dx: 0.5 * scale, dy: 0.5 * scale)
        ctx.addPath(CGPath(roundedRect: edge, cornerWidth: cornerRadius * scale, cornerHeight: cornerRadius * scale, transform: nil))
        ctx.setStrokeColor(CGColor(gray: 1, alpha: 0.14))
        ctx.setLineWidth(1 * scale)
        ctx.strokePath()
        return ctx.makeImage()!
    }

    private static func save(_ image: CGImage, to url: URL) {
        let rep = NSBitmapImageRep(cgImage: image)
        rep.size = CGSize(width: CGFloat(image.width) / scale, height: CGFloat(image.height) / scale)
        try? rep.representation(using: .png, properties: [:])?.write(to: url)
    }

    private static func pump(_ seconds: TimeInterval) {
        RunLoop.main.run(until: Date().addingTimeInterval(seconds))
    }
}

// MARK: - Sample data

@MainActor
private enum SampleData {
    private static let gb: Int64 = 1_073_741_824
    private static let mb: Int64 = 1_048_576

    static func fill(_ state: AppState) {
        let now = Date()

        state.volume = VolumeInfo(name: "Macintosh HD", total: 994 * gb, available: 412 * gb)
        state.memory.loadSample(MemorySnapshot(timestamp: now, total: UInt64(16 * gb), used: UInt64(9_830 * mb),
                                               appMemory: UInt64(6_550 * mb), wired: UInt64(2_150 * mb),
                                               compressed: UInt64(1_130 * mb), cached: UInt64(3_900 * mb),
                                               free: UInt64(2_650 * mb), pressure: .normal))

        state.junk.groups = junk()
        state.junk.focusedGroupID = "caches"
        state.junk.lastScan = now

        state.privacy.groups = privacy()
        state.privacy.focusedGroupID = "browser"
        state.privacy.lastScan = now

        state.threats.findings = threats()
        state.threats.checkedItems = 68
        state.threats.checkedApps = 112
        state.threats.lastScan = now

        state.dependencies.loadSample(
            globals: [PackageSource(id: "brew.formulae", title: "Homebrew", detail: "Command-line tools and libraries", icon: "mug.fill",
                                    kind: .brewFormulae, packages: [OutdatedPackage(name: "ffmpeg", installed: "7.1", latest: "7.1.1"),
                                                                    OutdatedPackage(name: "git", installed: "2.47.0", latest: "2.48.1"),
                                                                    OutdatedPackage(name: "node", installed: "23.4.0", latest: "23.6.0")], checked: true),
                      PackageSource(id: "npm.global", title: "npm", detail: "Node.js packages installed globally", icon: "n.square.fill",
                                    kind: .npmGlobal, packages: [OutdatedPackage(name: "typescript", installed: "5.6.3", latest: "5.7.2")], checked: true)],
            environments: [PackageSource(id: "env:a", title: "website/.venv", detail: "~/Projects/website/.venv", icon: "terminal.fill",
                                         kind: .python("/x"), packages: [OutdatedPackage(name: "requests", installed: "2.31.0", latest: "2.32.3")], checked: true),
                           PackageSource(id: "env:b", title: "Anaconda (base)", detail: "/opt/anaconda3", icon: "terminal.fill", kind: .python("/y"))])
        state.dependencies.selected = ["brew.formulae|ffmpeg", "brew.formulae|git", "brew.formulae|node", "npm.global|typescript"]

        state.categories = [
            StorageCategory(id: "system", name: "System & Other", bytes: 182 * gb, colorHint: .system, systemImage: "gearshape.fill"),
            StorageCategory(id: "documents", name: "Documents", bytes: 214 * gb, colorHint: .documents, systemImage: "doc.fill"),
            StorageCategory(id: "media", name: "Photos & Media", bytes: 96 * gb, colorHint: .media, systemImage: "photo.fill"),
            StorageCategory(id: "apps", name: "Applications", bytes: 58 * gb, colorHint: .apps, systemImage: "square.grid.2x2.fill"),
            StorageCategory(id: "developer", name: "Developer", bytes: 31 * gb, colorHint: .developer, systemImage: "hammer.fill"),
            StorageCategory(id: "downloads", name: "Downloads", bytes: 14 * gb, colorHint: .downloads, systemImage: "arrow.down.circle.fill"),
            StorageCategory(id: "caches", name: "Caches", bytes: 9 * gb, colorHint: .caches, systemImage: "shippingbox.fill"),
        ]

        state.disk.loadSample(
            DiskMonitor.Summary(volumeName: "Macintosh HD", fileSystem: "APFS", capacity: 994 * gb, free: 412 * gb,
                                availableForImportant: 431 * gb, smart: "Verified", model: "APPLE SSD AP1024Z",
                                firmware: "1101.40.2", driveSize: 1000 * gb, solidState: true, trim: true,
                                connection: "Apple Fabric", isInternal: true, fileVault: true, sealed: true),
            volumes: [DiskMonitor.Volume(path: "/", name: "Macintosh HD", format: "APFS", capacity: 994 * gb, free: 431 * gb,
                                         isInternal: true, isRemovable: false),
                      DiskMonitor.Volume(path: "/Volumes/Backup", name: "Backup", format: "APFS", capacity: 2000 * gb, free: 1240 * gb,
                                         isInternal: false, isRemovable: false)],
            details: [InfoGroup(title: "Startup volume", rows: [.init(label: "Name", value: "Macintosh HD"), .init(label: "File system", value: "APFS"),
                                                                 .init(label: "FileVault", value: "Yes"), .init(label: "Sealed system volume", value: "Yes")]),
                      InfoGroup(title: "Drive", rows: [.init(label: "Model", value: "APPLE SSD AP1024Z"), .init(label: "SMART status", value: "Verified"),
                                                       .init(label: "Solid state", value: "Yes"), .init(label: "Connection", value: "Apple Fabric")])])

        state.battery.loadSample(
            BatteryMonitor.Reading(percent: 86, isCharging: false, onPower: false, fullyCharged: false, minutesLeft: 312,
                                   cycleCount: 312, designCycles: 1000, designCapacity: 4382, fullChargeCapacity: 3988,
                                   currentCharge: 3430, voltage: 12.61, amperage: -0.58, temperature: 31,
                                   adapterWatts: nil, adapterName: nil),
            health: BatteryMonitor.Health(condition: .normal, maximumCapacity: 91, checked: now),
            apps: [BatteryMonitor.EnergyApp(pid: 501, name: "Video Calls", bundlePath: "/Applications/Video Calls.app", watts: 2.4, cpu: 0.38),
                   BatteryMonitor.EnergyApp(pid: 502, name: "Web Browser", bundlePath: "/Applications/Web Browser.app", watts: 1.1, cpu: 0.17),
                   BatteryMonitor.EnergyApp(pid: 503, name: "Music Player", bundlePath: "/Applications/Music Player.app", watts: 0.4, cpu: 0.05)],
            details: [
                InfoGroup(title: "Battery", rows: [.init(label: "Device name", value: "bq40z651"), .init(label: "Firmware", value: "0x0b00"),
                                                   .init(label: "Hardware revision", value: "0x0100"), .init(label: "Cell revision", value: "4024")]),
                InfoGroup(title: "Power settings on battery", rows: [
                    .init(label: "Display sleep (min)", value: "10"), .init(label: "System sleep (min)", value: "1"),
                    .init(label: "Disk sleep (min)", value: "10"), .init(label: "Hibernate mode", value: "3"),
                    .init(label: "Low Power Mode", value: "0"), .init(label: "Wake for network access", value: "0")]),
                InfoGroup(title: "Power settings on adapter", rows: [
                    .init(label: "Display sleep (min)", value: "30"), .init(label: "System sleep (min)", value: "0"),
                    .init(label: "Disk sleep (min)", value: "0"), .init(label: "Hibernate mode", value: "3"),
                    .init(label: "Low Power Mode", value: "0"), .init(label: "Wake for network access", value: "1")]),
            ],
            history: (0..<60).map { i in
                BatteryMonitor.Sample(date: now.addingTimeInterval(Double(i - 60) * 5),
                                      watts: -(6.2 + 2.4 * sin(Double(i) / 5) + (i % 9 == 0 ? 3.5 : 0)),
                                      percent: 89 - i / 20)
            })


        state.updates.updates = [
            AppUpdate(name: "Notebook", appPath: "/Applications/Notebook.app", bundleID: nil,
                      installed: "4.2.1", available: "4.3.0", source: .sparkle(download: nil, notes: nil)),
            AppUpdate(name: "Pixel Studio", appPath: "/Applications/Pixel Studio.app", bundleID: nil,
                      installed: "2.8", available: "2.9.1", source: .appStore(trackID: 1)),
            AppUpdate(name: "Terminal Plus", appPath: "/Applications/Terminal Plus.app", bundleID: nil,
                      installed: "1.14.0", available: "1.15.2", source: .homebrew(token: "terminal-plus")),
        ]
        state.updates.lastCheck = now

        let old = now.addingTimeInterval(-200 * 86_400)
        state.apps = (0..<23).map { i in
            InstalledApp(name: "App \(i)", bundleID: nil, path: URL(fileURLWithPath: "/Applications/App \(i).app"),
                         sizeBytes: 100 * mb, lastUsed: i < 6 ? old : now, isSystem: false)
        }
        state.loginItems = [
            ("com.example.cloudsync.agent", LoginItemKind.launchAgent, "User", true, "CloudSync"),
            ("com.example.updater", .launchAgent, "User", true, "Example Updater"),
            ("com.example.vpn.helper", .launchDaemon, "System", true, "Example VPN"),
            ("com.example.printer.monitor", .launchAgent, "System", false, "Printer Utility"),
            ("com.example.backup.scheduler", .launchDaemon, "System", true, "Backup Pro"),
        ].map { label, kind, scope, on, owner in
            LoginItem(label: label, program: "/Library/Application Support/Example/\(label)", sourcePath: "/sample/\(label).plist",
                      kind: kind, enabled: on, scope: scope, isApple: false, ownerName: owner)
        }

        func perm(_ name: String, _ detail: String, _ on: Bool, caution: String? = nil) -> CleanItem {
            CleanItem(id: name, name: name, detail: detail, urls: [], size: 0, selected: on,
                      action: .command("/usr/bin/true", []), caution: caution)
        }
        var gone = CleanGroup(id: "gone", title: "Deleted Apps", subtitle: "Still listed in System Settings after the app was removed",
                              icon: "questionmark.app.dashed", tint: Theme.pressureRed, items: [])
        gone.unavailableReason = "macOS only lets you remove these in System Settings."
        gone.unavailableCaption = "3 apps · remove in Settings"
        state.permissionsAudit.groups = [
            CleanGroup(id: "off", title: "Switched Off", subtitle: "Permissions turned off in System Settings that still clutter its lists",
                       icon: "togglepower", tint: Theme.systemColor, items: [
                        perm("Disk Tool — Full Disk Access", "Switched off · changed 6mo ago", true),
                        perm("Screen Recorder — Screen Recording", "Switched off · changed 3mo ago", true),
                        perm("Game Launcher — Input Monitoring", "Switched off · changed 1y ago", true),
                        perm("Chat — Accessibility", "Switched off · changed 10mo ago", true),
                        perm("Photo Editor — Full Disk Access", "Switched off · changed 2w ago", true),
                       ]),
            CleanGroup(id: "unused", title: "Unused Apps", subtitle: "Apps not opened for 6+ months that can still reach your data",
                       icon: "clock.badge.exclamationmark", tint: Theme.cachesColor, items: [
                        perm("Old Video Converter", "Full Disk Access, Accessibility · last opened 9mo ago", false, caution: "Removes all its permissions"),
                       ]),
            gone,
        ]
        state.permissionsAudit.focusedGroupID = "off"
        state.permissionsAudit.lastScan = now
        state.clutter.largeFiles = (0..<41).map { i in
            UserFile(url: URL(fileURLWithPath: "/sample/large-\(i).mov"), name: "large-\(i).mov",
                     sizeBytes: Int64(180 + i * 37) * mb, modified: old, isDirectory: false, category: .largeFiles)
        }
        state.clutter.largeScanned = true

        for i in state.maintenance.tasks.indices {
            state.maintenance.tasks[i].selected = ["dns", "launchservices", "quicklook", "snapshots"].contains(state.maintenance.tasks[i].id)
        }
        state.maintenance.focusedID = "dns"

        state.lastCheckup = now
        state.checkupInclude = [.cleanup, .protection, .speed]
    }

    private static func item(_ name: String, _ path: String, _ size: Int64, selected: Bool = true,
                             action: CleanAction = .delete, caution: String? = nil) -> CleanItem {
        CleanItem(id: path, name: name, detail: path, urls: [URL(fileURLWithPath: "/sample" + path)],
                  size: size, selected: selected, action: action, caution: caution)
    }

    private static func junk() -> [CleanGroup] {
        [
            CleanGroup(id: "caches", title: "User Caches", subtitle: "Temporary data apps rebuild when needed",
                       icon: "shippingbox.fill", tint: Theme.cachesColor, items: [
                        item("Web Browser", "~/Library/Caches/com.example.browser", 2_340 * mb),
                        item("Music Player", "~/Library/Caches/com.example.music", 1_870 * mb),
                        item("Code Editor", "~/Library/Caches/com.example.editor", 964 * mb),
                        item("Chat", "~/Library/Caches/com.example.chat", 612 * mb),
                        item("Video Calls", "~/Library/Caches/com.example.meetings", 388 * mb),
                        item("Photo Editor", "~/Library/Caches/com.example.photos", 241 * mb),
                        item("Game Library", "~/Library/Caches/com.example.games", 14 * gb, selected: false,
                             caution: "Large — slow to rebuild"),
                       ]),
            CleanGroup(id: "developer", title: "Developer Junk", subtitle: "Xcode build products, device support and simulators",
                       icon: "hammer.fill", tint: Theme.developerColor, items: [
                        item("Derived Data", "~/Library/Developer/Xcode/DerivedData", 6_420 * mb),
                        item("iOS Device Support", "~/Library/Developer/Xcode/iOS DeviceSupport", 3_150 * mb),
                        item("Simulator Devices", "~/Library/Developer/CoreSimulator/Devices", 9 * gb, selected: false,
                             action: .trash, caution: "Removes all simulators and their data"),
                       ]),
            CleanGroup(id: "packages", title: "Package Caches", subtitle: "Downloads kept by Homebrew, npm, pip, Cargo and friends",
                       icon: "cube.box.fill", tint: Theme.appsColor, items: [
                        item("Homebrew", "~/Library/Caches/Homebrew", 1_210 * mb),
                        item("npm", "~/.npm/_cacache", 846 * mb),
                        item("pip", "~/Library/Caches/pip", 302 * mb),
                       ]),
            CleanGroup(id: "logs", title: "Logs & Crash Reports", subtitle: "Diagnostic records apps write as they run",
                       icon: "doc.text.fill", tint: Theme.systemColor, items: [
                        item("Logs", "~/Library/Logs", 418 * mb),
                        item("Crash Reports", "~/Library/Logs/DiagnosticReports", 36 * mb),
                       ]),
            CleanGroup(id: "trash", title: "Trash", subtitle: "Items in the Trash on this Mac and connected drives",
                       icon: "trash.fill", tint: Theme.trashColor, items: [
                        item("Trash", "~/.Trash", 2_780 * mb),
                       ]),
        ]
    }

    private static func privacy() -> [CleanGroup] {
        [
            CleanGroup(id: "browser", title: "Web Browser", subtitle: "History, cache, cookies and bookmarks (2 profiles)",
                       icon: "globe", tint: Theme.appsColor, items: [
                        item("Old Browsing History", "4,812 visits to 640 sites from more than a month ago. Keeps 1,377 recent visits.", 31 * mb),
                        item("Cache", "Copies of pages and images for faster loading", 1_550 * mb),
                        item("Unused Cookies", "412 cookies from 85 sites not used for a month. Keeps 893 you still use, so you stay signed in.", 3 * mb),
                        item("Bookmarks", "Your saved bookmarks. They go to the Trash, so you can put them back.", 1 * mb,
                             selected: false, caution: "Optional"),
                       ]),
            CleanGroup(id: "firefox", title: "Firefox", subtitle: "Cache, form history and cookies. Firefox keeps history and bookmarks together, so both stay",
                       icon: "flame", tint: Theme.cachesColor, items: [
                        item("Cache", "Firefox/cache2", 512 * mb),
                        item("Form History", "Firefox/formhistory.sqlite", 2 * mb),
                        item("Unused Cookies", "96 cookies from 31 sites not used for a month. Keeps 240 you still use, so you stay signed in.", 1 * mb),
                       ]),
            CleanGroup(id: "system", title: "System Traces", subtitle: "Recent items, file previews and command history",
                       icon: "eye.slash.fill", tint: Theme.downloadsColor, items: [
                        item("Recent Items", "Recent documents, apps and servers", 1 * mb),
                        item("File Previews", "QuickLook thumbnail cache", 64 * mb),
                        item("Terminal History", "~/.zsh_history", 1 * mb, selected: false),
                       ]),
        ]
    }

    private static func threats() -> [ThreatFinding] {
        [
            ThreatFinding(id: "t1", title: "com.searchmate.update", detail: "~/Library/LaunchAgents/com.searchmate.update.plist",
                          program: "~/Library/Application Support/.searchmate/update.sh",
                          source: .launchItem(plist: "/sample/t1.plist", label: "com.searchmate.update", system: false, daemon: false),
                          level: .high,
                          reasons: ["Its script downloads or decodes code and runs it", "Runs from a temporary or hidden folder",
                                    "Restarts itself if stopped"],
                          signer: "Script", selected: true),
            ThreatFinding(id: "t2", title: "com.fileconvert.helper", detail: "/Library/LaunchDaemons/com.fileconvert.helper.plist",
                          program: "/Library/PrivilegedHelperTools/com.fileconvert.helper",
                          source: .launchItem(plist: "/sample/t2.plist", label: "com.fileconvert.helper", system: true, daemon: true),
                          level: .medium, reasons: ["Program is only ad-hoc signed (no identified developer)"],
                          signer: "Ad-hoc signed", selected: false),
            ThreatFinding(id: "t3", title: "homebrew.mxcl.postgresql", detail: "~/Library/LaunchAgents/homebrew.mxcl.postgresql.plist",
                          program: "/opt/homebrew/opt/postgresql/bin/postgres",
                          source: .launchItem(plist: "/sample/t3.plist", label: "homebrew.mxcl.postgresql", system: false, daemon: false),
                          level: .low, reasons: ["Built locally by a package manager (Homebrew, MacPorts, Nix)"],
                          signer: "Unsigned", selected: false),
            ThreatFinding(id: "t4", title: "Old Sync Tool", detail: "~/Library/LaunchAgents/com.oldsync.agent.plist",
                          program: nil,
                          source: .launchItem(plist: "/sample/t4.plist", label: "com.oldsync.agent", system: false, daemon: false),
                          level: .low, reasons: ["Points to a startup file inside an app that's no longer installed"],
                          signer: "—", selected: true),
        ]
    }
}
#endif
