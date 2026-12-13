import Foundation

/// The app's version, from the Info.plist that build.sh writes.
enum AppInfo {
    static let version = info("CFBundleShortVersionString", debugOverride: "appVersion")
    static let build = info("CFBundleVersion", debugOverride: "appBuild")

    /// Debug builds also take `-appVersion` / `-appBuild` launch arguments, so the
    /// screenshots, rendered from the unbundled binary, show a real version.
    private static func info(_ key: String, debugOverride: String) -> String? {
        if let value = Bundle.main.infoDictionary?[key] as? String { return value }
        #if DEBUG
        return UserDefaults.standard.string(forKey: debugOverride)
        #else
        return nil
        #endif
    }

    /// "v26.0 (Build 1)"; "Development build" when run outside the app bundle.
    static var versionLabel: String {
        guard let version else { return "Development build" }
        guard let build, build != version else { return "v\(version)" }
        return "v\(version) (Build \(build))"
    }

    static let repository = URL(string: "https://github.com/Open-Productivity-Apps/Maintain-My-Mac")!
    static let releases = URL(string: "https://github.com/Open-Productivity-Apps/Maintain-My-Mac/releases")!
}

/// Ids of the app's windows.
enum AppWindow {
    static let main = "main"
    static let about = "about"
}
