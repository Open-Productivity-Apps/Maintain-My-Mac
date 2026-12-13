import Foundation

/// Human-readable explanations for processes, so a row like "Code Helper" can tell
/// the user what it belongs to and whether it's worth acting on.
enum ProcessCatalog {

    enum Severity: Equatable {
        case system     // part of macOS — leave alone
        case normal     // expected helper/app — fine
        case watch      // worth keeping an eye on
        case action     // user may want to quit/relaunch
    }

    struct Explanation {
        let summary: String
        let advice: String
        let severity: Severity
    }

    /// Best-effort identification using the process name and bundle id.
    static func describe(_ p: ProcessMemory) -> Explanation {
        let name = p.name
        let lower = name.lowercased()
        let bundle = p.bundleID?.lowercased() ?? ""

        // Core macOS processes — never kill these.
        for entry in systemProcesses where lower.contains(entry.0) {
            return Explanation(summary: entry.1, advice: "Part of macOS. Leave it running.", severity: .system)
        }

        // Renderer / GPU / helper patterns shared by Chromium & WebKit apps.
        if lower.contains("helper (renderer)") || bundle.contains("renderer") {
            return Explanation(summary: "A renderer process for \(parentApp(p)) — it draws one tab or window.",
                               advice: "Normal. If it's huge, the page/tab is heavy; closing that tab frees it.",
                               severity: .normal)
        }
        if lower.contains("helper (gpu)") || lower.contains("gpu") {
            return Explanation(summary: "The GPU helper for \(parentApp(p)), handling hardware-accelerated drawing.",
                               advice: "Normal background helper. No action needed.", severity: .normal)
        }
        if lower.contains("webcontent") || bundle.contains("webkit.webcontent") {
            return Explanation(summary: "A web page renderer (WebKit) for \(parentApp(p)).",
                               advice: "Normal. High memory usually means a heavy web page.", severity: .normal)
        }
        if lower.contains("helper") {
            return Explanation(summary: "A helper process belonging to \(parentApp(p)).",
                               advice: "Most apps run several helpers. Fine unless it's leaking.", severity: .normal)
        }

        // Known third-party patterns.
        for entry in knownApps where lower.contains(entry.0) || bundle.contains(entry.0) {
            return Explanation(summary: entry.1, advice: entry.2, severity: .normal)
        }

        // Generic fallbacks.
        if p.isApp {
            return Explanation(summary: "\(name) is an app you're running.",
                               advice: p.isLeakSuspect
                                   ? "Its memory keeps growing — quit & reopen to reset it."
                                   : "Using a normal amount of memory.",
                               severity: p.isLeakSuspect ? .action : .normal)
        }
        return Explanation(summary: "A background process\(p.bundleID.map { " (\($0))" } ?? "").",
                           advice: p.isLeakSuspect ? "Growing steadily — keep an eye on it." : "No action needed.",
                           severity: p.isLeakSuspect ? .watch : .normal)
    }

    private static func parentApp(_ p: ProcessMemory) -> String {
        if let b = p.bundleID, let last = b.split(separator: ".").dropLast().last {
            return last.capitalized
        }
        // "Google Chrome Helper" -> "Google Chrome"
        let trimmed = p.name
            .replacingOccurrences(of: " Helper (Renderer)", with: "")
            .replacingOccurrences(of: " Helper (GPU)", with: "")
            .replacingOccurrences(of: " Helper", with: "")
        return trimmed.isEmpty ? "its app" : trimmed
    }

    private static let systemProcesses: [(String, String)] = [
        ("kernel_task", "The macOS kernel. It also throttles CPU to manage heat."),
        ("windowserver", "Draws everything on screen for every app."),
        ("loginwindow", "Manages your login session and the lock screen."),
        ("mds_stores", "Spotlight building its search index."),
        ("mdworker", "Spotlight indexing files in the background."),
        ("mds", "Spotlight's metadata server."),
        ("coreaudiod", "The Core Audio server handling sound."),
        ("bluetoothd", "The Bluetooth daemon."),
        ("backboardd", "System UI/event dispatch."),
        ("launchd", "The first process macOS starts; it launches everything else."),
        ("cfprefsd", "Reads and writes app preferences."),
        ("distnoted", "Distributed notification broker."),
        ("powerd", "Manages sleep, wake and power."),
        ("hidd", "Handles keyboard, trackpad and other input."),
        ("spotlightknowledged", "Spotlight suggestions and on-device knowledge."),
        ("photoanalysisd", "Photos analyzing your library (faces, scenes)."),
        ("photolibraryd", "The Photos library service."),
        ("cloudd", "iCloud sync."),
        ("bird", "iCloud Drive document sync."),
        ("nsurlsessiond", "System background downloads/uploads."),
        ("syspolicyd", "Gatekeeper / app security checks."),
        ("tccd", "Privacy & permissions (TCC) enforcement.")
    ]

    private static let knownApps: [(String, String, String)] = [
        ("com.apple.safari", "Safari, Apple's web browser.", "Memory grows with open tabs — close some to free it."),
        ("com.google.chrome", "Google Chrome.", "Each tab/extension is a process. Close heavy tabs to reclaim RAM."),
        ("com.microsoft.vscode", "Visual Studio Code (Electron).", "Extensions and big workspaces add memory. Reload window if it bloats."),
        ("code helper", "A Visual Studio Code helper (Electron).", "Belongs to VS Code's renderer/extension host. Normal."),
        ("electron", "An Electron-based app helper.", "Electron apps run several processes. Normal."),
        ("com.tinyspeck.slackmacgap", "Slack.", "Known to grow over long sessions — relaunch occasionally."),
        ("com.spotify", "Spotify.", "Normal background audio app."),
        ("com.docker", "Docker.", "VM/containers use reserved memory by design."),
        ("com.apple.dt.xcode", "Xcode.", "Indexing and builds use lots of RAM and disk."),
        ("sourcekit", "Xcode's SourceKit (Swift code intelligence).", "Can balloon during indexing; restarting Xcode resets it."),
        ("node", "A Node.js process (a dev server or tool).", "Watch it if it keeps growing — could be a leaking script.")
    ]
}
