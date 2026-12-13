import Foundation
import AppKit

// MARK: - Model

struct AppUpdate: Identifiable, Equatable {
    enum Source: Equatable {
        case sparkle(download: URL?, notes: URL?)
        case appStore(trackID: Int)
        case homebrew(token: String)

        var label: String {
            switch self {
            case .sparkle: return "Developer"
            case .appStore: return "App Store"
            case .homebrew: return "Homebrew"
            }
        }
    }
    var id: String { appPath }
    let name: String
    let appPath: String
    let bundleID: String?
    let installed: String
    let available: String
    let source: Source
    var selected = true
}

// MARK: - Checker

/// Finds newer versions of installed apps from three sources:
/// the developer's own update feed (Sparkle appcasts), the Mac App Store, and Homebrew casks.
enum UpdateChecker {

    struct Candidate {
        let name: String, path: String, bundleID: String?, version: String, build: String?
        let feed: URL?, isAppStore: Bool
    }

    static func candidates() -> [Candidate] {
        let dirs = [URL(fileURLWithPath: "/Applications"), FileOps.home.appendingPathComponent("Applications"),
                    URL(fileURLWithPath: "/Applications/Utilities")]
        var seen = Set<String>()
        var out: [Candidate] = []
        for dir in dirs {
            for app in FileOps.children(dir, skipHidden: true) where app.pathExtension == "app" {
                guard seen.insert(app.path).inserted,
                      let info = NSDictionary(contentsOf: app.appendingPathComponent("Contents/Info.plist")) as? [String: Any]
                else { continue }
                let version = (info["CFBundleShortVersionString"] as? String) ?? (info["CFBundleVersion"] as? String) ?? ""
                guard !version.isEmpty else { continue }
                let feed = (info["SUFeedURL"] as? String).flatMap(URL.init(string:))
                let mas = FileOps.exists(app.appendingPathComponent("Contents/_MASReceipt/receipt"))
                let name = (info["CFBundleDisplayName"] as? String) ?? (info["CFBundleName"] as? String)
                    ?? app.deletingPathExtension().lastPathComponent
                out.append(Candidate(name: name, path: app.path, bundleID: info["CFBundleIdentifier"] as? String,
                                     version: version, build: info["CFBundleVersion"] as? String,
                                     feed: feed, isAppStore: mas))
            }
        }
        return out
    }

    static func check(progress: @escaping @Sendable (String) -> Void) async -> [AppUpdate] {
        let apps = candidates()
        var results: [AppUpdate] = []

        progress("Homebrew")
        let brew = homebrewOutdated()
        let norm: (String) -> String = { $0.lowercased().filter { $0.isLetter || $0.isNumber } }
        let brewNames = Set(brew.map { norm($0.name) })
        results += brew

        progress("developer feeds and the App Store")
        await withTaskGroup(of: AppUpdate?.self) { group in
            for app in apps where !brewNames.contains(norm(app.name)) {
                if app.isAppStore, let id = app.bundleID {
                    group.addTask { await appStore(app, bundleID: id) }
                } else if let feed = app.feed, feed.scheme == "https" {
                    group.addTask { await sparkle(app, feed: feed) }
                }
            }
            for await r in group { if let r { results.append(r) } }
        }
        return results.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    // MARK: Sparkle

    private static func sparkle(_ app: Candidate, feed: URL) async -> AppUpdate? {
        var req = URLRequest(url: feed, timeoutInterval: 15)
        req.setValue("MaintainMyMac/1.0 (update check)", forHTTPHeaderField: "User-Agent")
        guard let (data, resp) = try? await URLSession.shared.data(for: req),
              (resp as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        let parser = AppcastParser(data: data)
        guard let latest = parser.latest() else { return nil }
        let newer: Bool
        if let short = latest.shortVersion {
            newer = VersionCompare.isNewer(short, than: app.version)
                || (short == app.version && latest.build.map { VersionCompare.isNewer($0, than: app.build ?? "0") } == true)
        } else if let build = latest.build {
            newer = VersionCompare.isNewer(build, than: app.build ?? app.version)
        } else { newer = false }
        guard newer else { return nil }
        return AppUpdate(name: app.name, appPath: app.path, bundleID: app.bundleID, installed: app.version,
                         available: latest.shortVersion ?? latest.build ?? "?",
                         source: .sparkle(download: latest.download, notes: latest.notes))
    }

    // MARK: App Store

    private static func appStore(_ app: Candidate, bundleID: String) async -> AppUpdate? {
        let country = Locale.current.region?.identifier.lowercased() ?? "us"
        var comps = URLComponents(string: "https://itunes.apple.com/lookup")!
        comps.queryItems = [.init(name: "bundleId", value: bundleID), .init(name: "entity", value: "desktopSoftware"),
                            .init(name: "country", value: country)]
        guard let url = comps.url,
              let (data, _) = try? await URLSession.shared.data(for: URLRequest(url: url, timeoutInterval: 15)),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let first = (json["results"] as? [[String: Any]])?.first,
              let version = first["version"] as? String,
              let trackID = first["trackId"] as? Int,
              VersionCompare.isNewer(version, than: app.version) else { return nil }
        // Apple's lookup can lag behind on minimum-OS gating; skip versions this Mac can't run.
        if let minOS = first["minimumOsVersion"] as? String {
            let os = ProcessInfo.processInfo.operatingSystemVersion
            if VersionCompare.isNewer(minOS, than: "\(os.majorVersion).\(os.minorVersion).\(os.patchVersion)") { return nil }
        }
        return AppUpdate(name: app.name, appPath: app.path, bundleID: bundleID, installed: app.version,
                         available: version, source: .appStore(trackID: trackID))
    }

    // MARK: Homebrew

    static var brewPath: String? {
        ["/opt/homebrew/bin/brew", "/usr/local/bin/brew"].first { FileManager.default.isExecutableFile(atPath: $0) }
    }

    private static func homebrewOutdated() -> [AppUpdate] {
        guard let brew = brewPath else { return [] }
        let out = Shell.capture(brew, ["outdated", "--cask", "--json=v2"],
                                env: ["HOMEBREW_NO_AUTO_UPDATE": "1", "HOMEBREW_NO_ANALYTICS": "1"], timeout: 90)
        guard out.ok, let data = out.stdout.data(using: .utf8),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let casks = json["casks"] as? [[String: Any]] else { return [] }
        return casks.compactMap { c in
            guard let token = c["name"] as? String, let current = c["current_version"] as? String else { return nil }
            let installed = (c["installed_versions"] as? [String])?.first ?? "?"
            let appPath = "/Applications/" + token.split(separator: "-").map { $0.capitalized }.joined(separator: " ") + ".app"
            return AppUpdate(name: token, appPath: FileOps.exists(URL(fileURLWithPath: appPath)) ? appPath : "brew:\(token)",
                             bundleID: nil, installed: installed, available: current, source: .homebrew(token: token))
        }
    }

    /// Upgrades Homebrew casks; returns tokens that upgraded.
    static func brewUpgrade(_ tokens: [String]) -> (ok: Bool, output: String) {
        guard let brew = brewPath, !tokens.isEmpty else { return (false, "Homebrew not found") }
        let out = Shell.capture(brew, ["upgrade", "--cask"] + tokens,
                                env: ["HOMEBREW_NO_AUTO_UPDATE": "1", "HOMEBREW_NO_ANALYTICS": "1",
                                      "PATH": "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin"],
                                timeout: 1800)
        return (out.ok, out.ok ? out.stdout : out.stderr)
    }
}

/// Minimal Sparkle appcast reader: finds the newest <item> and its version/download/notes.
final class AppcastParser: NSObject, XMLParserDelegate {
    struct Entry {
        var shortVersion: String?; var build: String?; var download: URL?; var notes: URL?
        var macOnly = true
        var channel: String?
        /// Beta/alpha/RC builds and non-default channels aren't offered as updates.
        var isPrerelease: Bool {
            if channel != nil { return true }
            let v = (shortVersion ?? build ?? "").lowercased()
            return v.range(of: #"(alpha|beta|rc|preview|dev|\d[ab]\d*$)"#, options: .regularExpression) != nil
        }
    }

    private let data: Data
    private var entries: [Entry] = []
    private var current: Entry?
    private var text = ""

    init(data: Data) { self.data = data }

    func latest() -> Entry? {
        let p = XMLParser(data: data)
        p.delegate = self
        p.shouldProcessNamespaces = false
        p.parse()
        let usable = entries.filter { $0.macOnly && !$0.isPrerelease && ($0.shortVersion != nil || $0.build != nil) }
        return usable.max { a, b in
            let av = a.shortVersion ?? a.build ?? "0", bv = b.shortVersion ?? b.build ?? "0"
            if av == bv { return VersionCompare.isNewer(b.build ?? "0", than: a.build ?? "0") }
            return VersionCompare.isNewer(bv, than: av)
        }
    }

    func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?,
                qualifiedName qName: String?, attributes attrs: [String: String] = [:]) {
        text = ""
        switch name {
        case "item": current = Entry()
        case "enclosure":
            guard current != nil else { return }
            if let v = attrs["sparkle:shortVersionString"] { current?.shortVersion = v }
            if let v = attrs["sparkle:version"] { current?.build = v }
            if let u = attrs["url"] { current?.download = URL(string: u) }
            if let os = attrs["sparkle:os"], os != "macos" { current?.macOnly = false }
        default: break
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) { text += string }

    func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName qName: String?) {
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        switch name {
        case "sparkle:shortVersionString": if !value.isEmpty { current?.shortVersion = value }
        case "sparkle:version": if !value.isEmpty { current?.build = value }
        case "sparkle:releaseNotesLink", "sparkle:fullReleaseNotesLink": current?.notes = URL(string: value)
        case "sparkle:channel": if !value.isEmpty { current?.channel = value }
        case "item": if let c = current { entries.append(c) }; current = nil
        default: break
        }
        text = ""
    }
}

// MARK: - Store

@MainActor
final class UpdatesStore: ObservableObject {
    @Published var updates: [AppUpdate] = []
    @Published var isChecking = false
    @Published var isUpdating = false
    @Published var status = ""
    @Published var lastCheck: Date?

    var selected: [AppUpdate] { updates.filter(\.selected) }

    func check() async {
        guard !isChecking else { return }
        isChecking = true
        updates = await UpdateChecker.check { s in Task { @MainActor in self.status = "Checking \(s)…" } }
        lastCheck = Date()
        isChecking = false
        status = ""
    }

    func setAll(_ selected: Bool) {
        for i in updates.indices { updates[i].selected = selected }
    }

    func toggle(_ u: AppUpdate) {
        if let i = updates.firstIndex(where: { $0.id == u.id }) { updates[i].selected.toggle() }
    }

    /// Homebrew casks upgrade in place; App Store and developer updates open where they install.
    func updateSelected() async -> (String, Toast.Kind) {
        let chosen = selected
        guard !chosen.isEmpty else { return ("Select an update first.", .info) }
        isUpdating = true
        defer { isUpdating = false; status = "" }

        var opened = 0
        var storeOpened = false
        for u in chosen {
            switch u.source {
            case .appStore(let id):
                if !storeOpened, let url = URL(string: "macappstore://apps.apple.com/app/id\(id)") {
                    NSWorkspace.shared.open(url); storeOpened = true; opened += 1
                }
            case .sparkle(let download, _):
                // Sparkle apps install their own updates: launching the app lets it offer the update.
                // Fall back to downloading the installer the feed points at.
                if FileOps.exists(URL(fileURLWithPath: u.appPath)) {
                    NSWorkspace.shared.openApplication(at: URL(fileURLWithPath: u.appPath),
                                                       configuration: NSWorkspace.OpenConfiguration()) { _, _ in }
                } else if let download { NSWorkspace.shared.open(download) }
                opened += 1
            case .homebrew: break
            }
        }

        let tokens = chosen.compactMap { u -> String? in if case .homebrew(let t) = u.source { return t }; return nil }
        var brewMessage = ""
        if !tokens.isEmpty {
            status = "Upgrading \(tokens.count) Homebrew app\(tokens.count == 1 ? "" : "s")…"
            let r = await Task.detached { UpdateChecker.brewUpgrade(tokens) }.value
            if r.ok {
                updates.removeAll { u in if case .homebrew(let t) = u.source { return tokens.contains(t) }; return false }
                brewMessage = "Upgraded \(tokens.count) with Homebrew. "
            } else {
                return ("Homebrew upgrade failed: \(r.output.split(separator: "\n").last ?? "unknown error")", .error)
            }
        }
        let tail = opened > 0 ? "Opened \(opened) app\(opened == 1 ? "" : "s") to finish updating." : ""
        return ((brewMessage + tail).trimmingCharacters(in: .whitespaces), .success)
    }
}
