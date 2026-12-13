import Foundation
import Security
import SwiftUI

// MARK: - Model

enum ThreatLevel: Int, Comparable, CaseIterable {
    case ok = 0, low, medium, high
    static func < (l: ThreatLevel, r: ThreatLevel) -> Bool { l.rawValue < r.rawValue }
    var label: String {
        switch self { case .ok: return "Trusted"; case .low: return "Low"; case .medium: return "Medium"; case .high: return "High" }
    }
    var color: Color {
        switch self {
        case .ok: return Theme.pressureGreen
        case .low: return Theme.systemColor
        case .medium: return Theme.pressureYellow
        case .high: return Theme.pressureRed
        }
    }
}

enum ThreatSource: Equatable {
    case launchItem(plist: String, label: String, system: Bool, daemon: Bool)
    case cron(line: String)
    case app(path: String)

    var kindLabel: String {
        switch self {
        case .launchItem(_, _, _, let daemon): return daemon ? "Launch Daemon" : "Launch Agent"
        case .cron: return "Scheduled Job"
        case .app: return "Application"
        }
    }
}

struct ThreatFinding: Identifiable, Equatable {
    let id: String
    let title: String
    var detail: String = ""
    let program: String?
    let source: ThreatSource
    let level: ThreatLevel
    let reasons: [String]
    let signer: String
    var selected: Bool
}

enum SignatureStatus: Equatable {
    case apple, developerID(team: String), appStore, otherSigned(team: String?), adhoc, unsigned, invalid(String), missing
    case script, unreadable

    var label: String {
        switch self {
        case .apple: return "Apple"
        case .developerID(let t): return "Developer ID (\(t))"
        case .appStore: return "Mac App Store"
        case .otherSigned(let t): return t.map { "Signed (\($0))" } ?? "Signed"
        case .adhoc: return "Ad-hoc signed"
        case .unsigned: return "Unsigned"
        case .invalid: return "Broken signature"
        case .missing: return "Missing"
        case .script: return "Script"
        case .unreadable: return "Protected (system-only)"
        }
    }
    var trusted: Bool {
        switch self { case .apple, .developerID, .appStore: return true; default: return false }
    }
}

// MARK: - Scanner

/// A heuristic audit of what runs automatically and of installed apps' code signatures.
/// It looks for the patterns Mac malware and adware rely on — unsigned or tampered
/// programs that start at login, scripts that download and run code, items that pose
/// as Apple — rather than matching a virus-signature database.
enum ThreatScanner {

    struct Report {
        var findings: [ThreatFinding] = []
        var checkedItems = 0
        var checkedApps = 0
    }

    static func scan(progress: @escaping @Sendable (String) -> Void) -> Report {
        var report = Report()
        let home = FileOps.home
        let dirs: [(URL, Bool, Bool)] = [
            (home.appendingPathComponent("Library/LaunchAgents"), false, false),
            (URL(fileURLWithPath: "/Library/LaunchAgents"), true, false),
            (URL(fileURLWithPath: "/Library/LaunchDaemons"), true, true)
        ]
        progress("startup items")
        for (dir, system, daemon) in dirs {
            for plist in FileOps.children(dir, skipHidden: true) where plist.pathExtension == "plist" {
                report.checkedItems += 1
                if let f = inspectLaunchItem(plist, system: system, daemon: daemon) { report.findings.append(f) }
            }
        }

        progress("scheduled jobs")
        let cron = Shell.capture("/usr/bin/crontab", ["-l"], timeout: 10)
        if cron.ok {
            for line in cron.stdout.split(separator: "\n").map(String.init)
            where !line.trimmingCharacters(in: .whitespaces).isEmpty && !line.hasPrefix("#") {
                report.checkedItems += 1
                let risky = looksLikeDownloader(line)
                report.findings.append(ThreatFinding(
                    id: "cron:" + line, title: "Scheduled job", detail: "crontab", program: line, source: .cron(line: line),
                    level: risky ? .high : .low,
                    reasons: risky ? ["Downloads or decodes and runs code on a schedule"]
                                   : ["Runs a command on a schedule (cron) — rarely used by modern apps"],
                    signer: "—", selected: risky))
            }
        }

        progress("applications")
        let appDirs = [URL(fileURLWithPath: "/Applications"), home.appendingPathComponent("Applications")]
        let apps = appDirs.flatMap { FileOps.children($0, skipHidden: true) }.filter { $0.pathExtension == "app" }
        var appFindings = [ThreatFinding?](repeating: nil, count: apps.count)
        appFindings.withUnsafeMutableBufferPointer { buf in
            DispatchQueue.concurrentPerform(iterations: apps.count) { i in
                let app = apps[i]
                let sig = signature(of: app.path)
                switch sig {
                case .invalid(let why):
                    buf[i] = ThreatFinding(id: app.path, title: app.deletingPathExtension().lastPathComponent,
                                           detail: app.path, program: app.path, source: .app(path: app.path), level: .medium,
                                           reasons: ["The app was modified after it was signed (\(why))"],
                                           signer: sig.label, selected: false)
                case .unsigned:
                    buf[i] = ThreatFinding(id: app.path, title: app.deletingPathExtension().lastPathComponent,
                                           detail: app.path, program: app.path, source: .app(path: app.path), level: .low,
                                           reasons: ["Not signed — macOS can't confirm who made it"],
                                           signer: sig.label, selected: false)
                default: break
                }
            }
        }
        report.checkedApps = apps.count
        report.findings += appFindings.compactMap { $0 }
        report.findings.sort { ($0.level, $1.title) > ($1.level, $0.title) }
        return report
    }

    // MARK: Launch items

    private static let interpreters: Set<String> = [
        "/bin/sh", "/bin/bash", "/bin/zsh", "/bin/dash", "/usr/bin/python3", "/usr/bin/perl",
        "/usr/bin/ruby", "/usr/bin/osascript", "/usr/bin/env", "/usr/bin/curl", "/usr/bin/open"
    ]

    private static func inspectLaunchItem(_ plist: URL, system: Bool, daemon: Bool) -> ThreatFinding? {
        let fallbackLabel = plist.deletingPathExtension().lastPathComponent
        let brokenSource = ThreatSource.launchItem(plist: plist.path, label: fallbackLabel, system: system, daemon: daemon)

        // Some installers symlink the startup file into their app bundle; if the app is gone the link dangles.
        if let dest = try? FileManager.default.destinationOfSymbolicLink(atPath: plist.path) {
            let resolved = URL(fileURLWithPath: dest, relativeTo: plist.deletingLastPathComponent()).standardizedFileURL
            if !FileOps.exists(resolved) {
                return ThreatFinding(id: plist.path, title: appName(for: resolved.path) ?? fallbackLabel, detail: fallbackLabel,
                                     program: nil, source: brokenSource, level: .low,
                                     reasons: ["Points to a startup file inside an app that's no longer installed"],
                                     signer: "—", selected: true)
            }
        }
        // Root-only startup files can't be inspected without admin rights; don't guess.
        guard FileManager.default.isReadableFile(atPath: plist.path) else { return nil }
        guard let dict = NSDictionary(contentsOf: plist) as? [String: Any] else {
            return ThreatFinding(id: plist.path, title: fallbackLabel, detail: plist.path,
                                 program: nil, source: brokenSource,
                                 level: .low, reasons: ["The startup file is damaged and can't be read"],
                                 signer: "—", selected: true)
        }
        let label = (dict["Label"] as? String) ?? plist.deletingPathExtension().lastPathComponent
        let args = (dict["ProgramArguments"] as? [String]) ?? []
        let program = (dict["Program"] as? String) ?? args.first
        let source = ThreatSource.launchItem(plist: plist.path, label: label, system: system, daemon: daemon)
        guard let program else { return nil }

        var reasons: [String] = []
        var level = ThreatLevel.ok
        func raise(_ l: ThreatLevel, _ why: String) { reasons.append(why); if l > level { level = l } }

        let full = ([program] + args.dropFirst()).joined(separator: " ")
        var target = program
        if interpreters.contains(program) {
            // A script runner: judge the script, not the (Apple-signed) interpreter.
            if looksLikeDownloader(full) { raise(.high, "Downloads or decodes code and runs it") }
            if let script = args.dropFirst().first(where: { $0.hasPrefix("/") && FileOps.exists(URL(fileURLWithPath: $0)) }) {
                target = script
            } else {
                raise(.low, "Runs a shell command at startup")
            }
        }

        let sig: SignatureStatus
        if !FileManager.default.fileExists(atPath: target) {
            sig = .missing
            raise(.low, "Points to a program that no longer exists (left behind by an uninstalled app)")
        } else {
            switch probe(target) {
            case .unreadable:
                sig = .unreadable          // e.g. root-only privileged helpers: can't judge, don't flag
            case .script:
                sig = .script
                if let text = scriptText(target), looksLikeDownloader(text) {
                    raise(.high, "Its script downloads or decodes code and runs it")
                }
            case .binary:
                sig = signature(of: bundlePath(for: target))
                let packaged = isPackageManagerPath(target)
                switch sig {
                case .invalid(let why): raise(.high, "Program was modified after it was signed (\(why))")
                case .unsigned where packaged, .adhoc where packaged:
                    raise(.low, "Built locally by a package manager (Homebrew, MacPorts, Nix)")
                case .unsigned: raise(target == program ? .medium : .low, "Program isn't signed by an identified developer")
                case .adhoc: raise(.medium, "Program is only ad-hoc signed (no identified developer)")
                default: break
                }
            }
            if isSuspiciousLocation(target) { raise(.high, "Runs from a temporary or hidden folder") }
        }

        if label.hasPrefix("com.apple.") && sig != .apple && sig != .unreadable && !target.hasPrefix("/System/")
            && !target.hasPrefix("/usr/") && !target.hasPrefix("/bin/") && !target.hasPrefix("/sbin/") {
            raise(.high, "Claims to be Apple but isn't signed by Apple")
        }
        if (dict["KeepAlive"] as? Bool) == true && level >= .medium {
            reasons.append("Restarts itself if stopped")
        }

        guard level > .ok else { return nil }
        let name = appName(for: target) ?? label
        return ThreatFinding(id: plist.path, title: name, detail: label, program: full, source: source, level: level,
                             reasons: reasons, signer: sig.label, selected: level >= .medium)
    }

    /// True for the classic "fetch code and run it" / "decode a blob and run it" patterns.
    /// Comment lines are ignored, and a URL or an `eval` on its own is not enough.
    static func looksLikeDownloader(_ s: String) -> Bool {
        let code = s.split(separator: "\n")
            .filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("#") }
            .joined(separator: "\n").lowercased()
        let patterns = [
            #"(curl|wget)\b[^\n;]*\|\s*(sudo\s+)?(sh|bash|zsh|python3?|perl|ruby|osascript)\b"#,   // curl … | sh
            #"base64\s+(-d|-D|--decode)[^\n;]*\|\s*(sh|bash|zsh|python3?|perl|ruby|osascript)\b"#,  // base64 -d | sh
            #"eval\s*["']?\$\(\s*(curl|wget|echo\s+[a-z0-9+/=]{40,})"#,                             // eval "$(curl …)"
            #"(python3?|perl|ruby)\s+-[ce]\s+["'][^"']*(urlopen|urllib|requests\.get|lwp::|net::http)"#,
            #"osascript\s+-e\s+["'][^"']*do shell script[^"']*(curl|base64)"#,
            #"(curl|wget)\b[^\n]*(-o|--output|>)\s*/(private/)?tmp/[^\n]*(&&|;)\s*chmod\s+\+x"#,
        ]
        return patterns.contains { code.range(of: $0, options: .regularExpression) != nil }
    }

    private enum Probe { case binary, script, unreadable }

    /// Scripts can't carry a code signature, so they're judged by what they do instead.
    private static func probe(_ path: String) -> Probe {
        if FileOps.isDirectory(URL(fileURLWithPath: path)) { return .binary }      // bundle
        guard FileManager.default.isReadableFile(atPath: path),
              let h = FileHandle(forReadingAtPath: path) else { return .unreadable }
        defer { try? h.close() }
        let head = (try? h.read(upToCount: 2)) ?? Data()
        return head == Data("#!".utf8) ? .script : .binary
    }

    private static func scriptText(_ path: String) -> String? {
        guard let h = FileHandle(forReadingAtPath: path) else { return nil }
        defer { try? h.close() }
        return (try? h.read(upToCount: 65_536)).map { String(decoding: $0, as: UTF8.self) }
    }

    private static func isPackageManagerPath(_ path: String) -> Bool {
        ["/opt/homebrew/", "/usr/local/Cellar/", "/usr/local/opt/", "/usr/local/bin/", "/opt/local/", "/nix/"]
            .contains { path.hasPrefix($0) }
    }

    private static func isSuspiciousLocation(_ path: String) -> Bool {
        let p = path.lowercased()
        if p.hasPrefix("/tmp/") || p.hasPrefix("/private/tmp/") || p.hasPrefix("/private/var/tmp/")
            || p.hasPrefix("/users/shared/") || p.hasPrefix("/var/tmp/") { return true }
        // Hidden folder anywhere on the path (but not the dot-files people keep in ~).
        let comps = path.split(separator: "/")
        return comps.dropLast().contains { $0.hasPrefix(".") && $0 != ".." }
    }

    /// For a binary inside an app bundle, check the whole bundle.
    private static func bundlePath(for path: String) -> String {
        if let r = path.range(of: ".app/", options: .backwards) {
            return String(path[..<r.lowerBound]) + ".app"
        }
        return path
    }

    private static func appName(for path: String) -> String? {
        guard let r = path.range(of: ".app/") else { return nil }
        return URL(fileURLWithPath: String(path[..<r.lowerBound])).lastPathComponent
    }

    // MARK: Code signatures

    static func signature(of path: String) -> SignatureStatus {
        var staticCode: SecStaticCode?
        let resolved = URL(fileURLWithPath: path).resolvingSymlinksInPath()
        guard SecStaticCodeCreateWithPath(resolved as CFURL, [], &staticCode) == errSecSuccess,
              let code = staticCode else { return .unsigned }

        // Skip hashing every resource file: checking the executable and seal is enough here
        // and keeps a scan of /Applications to a few seconds.
        let flags = SecCSFlags(rawValue: SecCSFlags.RawValue(kSecCSDoNotValidateResources))
        let status = SecStaticCodeCheckValidity(code, flags, nil)
        if status == errSecCSUnsigned { return .unsigned }
        if status != errSecSuccess {
            let msg = (SecCopyErrorMessageString(status, nil) as String?) ?? "error \(status)"
            return .invalid(msg)
        }
        if meets(code, "anchor apple") { return .apple }

        var info: CFDictionary?
        SecCodeCopySigningInformation(code, SecCSFlags(rawValue: SecCSFlags.RawValue(kSecCSSigningInformation)), &info)
        let dict = (info as? [String: Any]) ?? [:]
        let team = dict[kSecCodeInfoTeamIdentifier as String] as? String
        if team == nil, (dict[kSecCodeInfoCertificates as String] as? [Any])?.isEmpty ?? true { return .adhoc }

        if meets(code, "anchor apple generic and certificate leaf[field.1.2.840.113635.100.6.1.9]") { return .appStore }
        if meets(code, "anchor apple generic and certificate 1[field.1.2.840.113635.100.6.2.6] and certificate leaf[field.1.2.840.113635.100.6.1.13]") {
            return .developerID(team: team ?? "?")
        }
        return .otherSigned(team: team)
    }

    private static func meets(_ code: SecStaticCode, _ requirement: String) -> Bool {
        var req: SecRequirement?
        guard SecRequirementCreateWithString(requirement as CFString, [], &req) == errSecSuccess, let req else { return false }
        let flags = SecCSFlags(rawValue: SecCSFlags.RawValue(kSecCSDoNotValidateResources))
        return SecStaticCodeCheckValidity(code, flags, req) == errSecSuccess
    }

    // MARK: Removal

    /// Removes findings. User items are unloaded and trashed directly; system items
    /// (in /Library) are handled in one admin-authorised batch.
    static func remove(_ findings: [ThreatFinding]) -> (removed: Set<String>, error: String?) {
        var removed = Set<String>()
        var adminScript: [String] = []
        var adminIDs: [String] = []
        let uid = getuid()
        let trash = FileOps.home.appendingPathComponent(".Trash").path

        var cronLines: [String] = []
        for f in findings {
            switch f.source {
            case .launchItem(let plist, let label, let system, let daemon):
                if system {
                    let domain = daemon ? "system" : "gui/\(uid)"
                    adminScript.append("launchctl bootout \(domain)/\(Shell.quote(label)) 2>/dev/null")
                    adminScript.append("mv -f \(Shell.quote(plist)) \(Shell.quote(trash + "/"))")
                    adminIDs.append(f.id)
                } else {
                    Shell.run("/bin/launchctl", ["bootout", "gui/\(uid)/\(label)"])
                    if FileOps.trash(URL(fileURLWithPath: plist), knownSize: 0) == 0,
                       FileOps.exists(URL(fileURLWithPath: plist)) { continue }
                    removed.insert(f.id)
                }
            case .cron(let line):
                cronLines.append(line)
            case .app(let path):
                if FileOps.trash(URL(fileURLWithPath: path), knownSize: 0) == 0,
                   FileOps.exists(URL(fileURLWithPath: path)) {
                    adminScript.append("mv -f \(Shell.quote(path)) \(Shell.quote(trash + "/"))")
                    adminIDs.append(f.id)
                } else {
                    removed.insert(f.id)
                }
            }
        }

        if !cronLines.isEmpty {
            let current = Shell.capture("/usr/bin/crontab", ["-l"]).stdout
            let kept = current.split(separator: "\n", omittingEmptySubsequences: false)
                .map(String.init).filter { !cronLines.contains($0) }
            let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("mmm-crontab-\(UUID().uuidString)")
            if (try? kept.joined(separator: "\n").write(to: tmp, atomically: true, encoding: .utf8)) != nil,
               Shell.capture("/usr/bin/crontab", [tmp.path]).ok {
                for f in findings { if case .cron = f.source { removed.insert(f.id) } }
            }
            try? FileManager.default.removeItem(at: tmp)
        }

        var error: String?
        if !adminScript.isEmpty {
            let out = Shell.runAsAdmin(adminScript.joined(separator: "; "),
                                       prompt: "Maintain My Mac needs your password to remove system startup items.")
            if out.ok { removed.formUnion(adminIDs) }
            else { error = out.cancelled ? "Cancelled — system items were left in place." : out.stderr.trimmingCharacters(in: .whitespacesAndNewlines) }
        }
        return (removed, error)
    }
}

// MARK: - Store

@MainActor
final class ThreatStore: ObservableObject {
    @Published var findings: [ThreatFinding] = []
    @Published var isScanning = false
    @Published var isRemoving = false
    @Published var status = ""
    @Published var lastScan: Date?
    @Published var checkedItems = 0
    @Published var checkedApps = 0

    var threats: [ThreatFinding] { findings.filter { $0.level >= .medium } }
    var selected: [ThreatFinding] { findings.filter(\.selected) }

    func scan() async {
        guard !isScanning else { return }
        isScanning = true
        let report = await Task.detached(priority: .userInitiated) {
            ThreatScanner.scan { s in Task { @MainActor in self.status = "Checking \(s)…" } }
        }.value
        findings = report.findings
        checkedItems = report.checkedItems
        checkedApps = report.checkedApps
        lastScan = Date()
        isScanning = false
        status = ""
    }

    func setSelected(_ selected: Bool, ids: Set<String>) {
        for i in findings.indices where ids.contains(findings[i].id) { findings[i].selected = selected }
    }

    func toggle(_ f: ThreatFinding) {
        if let i = findings.firstIndex(where: { $0.id == f.id }) { findings[i].selected.toggle() }
    }

    /// Returns (count removed, error message).
    func removeSelected() async -> (Int, String?) {
        let targets = selected
        guard !targets.isEmpty else { return (0, nil) }
        isRemoving = true
        let (removed, error) = await Task.detached(priority: .userInitiated) { ThreatScanner.remove(targets) }.value
        findings.removeAll { removed.contains($0.id) }
        isRemoving = false
        return (removed.count, error)
    }
}
