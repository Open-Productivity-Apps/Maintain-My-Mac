import Foundation

/// A package with a newer version available.
struct OutdatedPackage: Identifiable, Hashable, Sendable {
    let name: String
    let installed: String
    let latest: String
    var id: String { name }
}

/// One place packages come from: a package manager installed for the whole Mac, or a coding
/// project's own environment (a Python venv or a conda environment).
struct PackageSource: Identifiable, Sendable {
    enum Kind: Sendable, Equatable {
        case brewFormulae, brewCasks, npmGlobal
        /// A Python environment, identified by its interpreter.
        case python(String)
    }
    let id: String
    let title: String
    let detail: String
    let icon: String
    let kind: Kind
    var packages: [OutdatedPackage] = []
    var checked = false
    var error: String?
}

/// Finds outdated dependencies and updates them, only when asked: every check asks the package's
/// own registry (Homebrew, npm, PyPI) over the network.
@MainActor
final class DependenciesStore: ObservableObject {
    @Published private(set) var globals: [PackageSource] = []
    @Published private(set) var environments: [PackageSource] = []
    @Published private(set) var scanning = false
    @Published private(set) var busy: Set<String> = []   // sources being checked or updated
    @Published var selected: Set<String> = []             // "sourceID|package"
    @Published private(set) var lastCheck: Date?

    static func key(_ source: PackageSource, _ package: OutdatedPackage) -> String { source.id + "|" + package.name }

    var totalOutdated: Int { (globals + environments).reduce(0) { $0 + $1.packages.count } }

    #if DEBUG
    func loadSample(globals: [PackageSource], environments: [PackageSource]) {
        self.globals = globals; self.environments = environments; lastCheck = Date()
    }
    #endif

    // MARK: Checking

    /// Finds the package managers and environments on this Mac, then checks the package managers.
    /// Environments are listed straight away and checked one by one when asked.
    func scan() async {
        guard !scanning else { return }
        scanning = true
        let (found, envs) = await Task.detached(priority: .userInitiated) { (Self.discoverGlobals(), Self.discoverEnvironments()) }.value
        globals = found
        environments = envs.map { env in environments.first { $0.id == env.id } ?? env }
        for source in found { await check(source.id) }
        lastCheck = Date()
        scanning = false
    }

    func check(_ id: String) async {
        guard let source = (globals + environments).first(where: { $0.id == id }), !busy.contains(id) else { return }
        busy.insert(id)
        let result = await Task.detached(priority: .userInitiated) { Self.outdated(source) }.value
        busy.remove(id)
        update(id) { $0.packages = result.0; $0.error = result.1; $0.checked = true }
        // New results come in unticked for environments, ticked for package managers.
        if case .python = source.kind, environments.contains(where: { $0.id == id }) { return }
        for p in result.0 { selected.insert(id + "|" + p.name) }
    }

    func checkAllEnvironments() async {
        for env in environments { await check(env.id) }
    }

    // MARK: Updating

    /// Updates the selected packages of one source. Returns nil on success, or what went wrong.
    func updateSelected(in id: String) async -> String? {
        guard let source = (globals + environments).first(where: { $0.id == id }) else { return nil }
        let names = source.packages.filter { selected.contains(Self.key(source, $0)) }.map(\.name)
        guard !names.isEmpty, !busy.contains(id) else { return nil }
        busy.insert(id)
        let out = await Task.detached(priority: .userInitiated) { Self.upgrade(source, names) }.value
        busy.remove(id)
        for n in names { selected.remove(id + "|" + n) }
        await check(id)
        return out
    }

    private func update(_ id: String, _ change: (inout PackageSource) -> Void) {
        if let i = globals.firstIndex(where: { $0.id == id }) { change(&globals[i]) }
        if let i = environments.firstIndex(where: { $0.id == id }) { change(&environments[i]) }
    }

    // MARK: Discovery

    nonisolated private static let home = FileManager.default.homeDirectoryForCurrentUser

    /// Apps opened from the Dock don't get the shell's PATH, so package managers are looked up
    /// where their installers put them.
    nonisolated private static var nodeBin: String? {
        let nvm = home.appendingPathComponent(".nvm/versions/node")
        let latest = (try? FileManager.default.contentsOfDirectory(atPath: nvm.path))?.sorted().last
        return latest.map { nvm.appendingPathComponent($0).appendingPathComponent("bin").path }
    }
    nonisolated private static var environment: [String: String] {
        let dirs = [nodeBin, "/opt/homebrew/bin", "/usr/local/bin", "/usr/bin", "/bin", "/usr/sbin", "/sbin"].compactMap { $0 }
        return ["PATH": dirs.joined(separator: ":"), "HOMEBREW_NO_ENV_HINTS": "1", "PIP_DISABLE_PIP_VERSION_CHECK": "1"]
    }
    nonisolated private static func find(_ name: String, in dirs: [String?]) -> String? {
        dirs.compactMap { $0 }.map { "\($0)/\(name)" }.first { FileManager.default.isExecutableFile(atPath: $0) }
    }
    nonisolated private static var brew: String? { find("brew", in: ["/opt/homebrew/bin", "/usr/local/bin"]) }
    nonisolated private static var npm: String? { find("npm", in: [nodeBin, "/opt/homebrew/bin", "/usr/local/bin"]) }

    nonisolated private static func discoverGlobals() -> [PackageSource] {
        var out: [PackageSource] = []
        if brew != nil {
            out.append(PackageSource(id: "brew.formulae", title: "Homebrew", detail: "Command-line tools and libraries",
                                     icon: "mug.fill", kind: .brewFormulae))
            out.append(PackageSource(id: "brew.casks", title: "Homebrew Casks", detail: "Apps installed with Homebrew",
                                     icon: "shippingbox.fill", kind: .brewCasks))
        }
        if npm != nil {
            out.append(PackageSource(id: "npm.global", title: "npm", detail: "Node.js packages installed globally",
                                     icon: "n.square.fill", kind: .npmGlobal))
        }
        return out
    }

    /// Python virtual environments in your projects and conda environments: made for coding,
    /// so they're kept apart from the Mac's own package managers.
    nonisolated private static func discoverEnvironments() -> [PackageSource] {
        let fm = FileManager.default
        var envs: [PackageSource] = []
        var seen = Set<String>()
        func add(_ root: URL, title: String, detail: String) {
            let python = root.appendingPathComponent("bin/python").path
            guard fm.isExecutableFile(atPath: python), seen.insert(root.standardizedFileURL.path).inserted else { return }
            envs.append(PackageSource(id: "env:" + root.path, title: title, detail: detail, icon: "terminal.fill", kind: .python(python)))
        }
        // conda: the base environment and its named ones.
        let condaRoots = ["/opt/anaconda3", "/opt/miniconda3", "/opt/homebrew/Caskroom/miniconda/base",
                          home.appendingPathComponent("anaconda3").path, home.appendingPathComponent("miniconda3").path,
                          home.appendingPathComponent("opt/anaconda3").path, home.appendingPathComponent(".conda").path]
        for rootPath in condaRoots {
            let root = URL(fileURLWithPath: rootPath)
            let product = root.lastPathComponent.contains("mini") || rootPath.contains("miniconda") ? "Miniconda" : "Anaconda"
            add(root, title: "\(product) (base)", detail: abbreviate(root.path))
            for env in FileOps.children(root.appendingPathComponent("envs"), skipHidden: true) {
                add(env, title: "\(env.lastPathComponent) (conda)", detail: abbreviate(env.path))
            }
        }
        // venvs: any folder with a pyvenv.cfg, up to five levels into your home folder.
        let skip: Set<String> = ["Library", ".Trash", "node_modules", ".git", ".cache", ".npm", ".cargo", ".rustup",
                                 "Pictures", "Movies", "Music", "Applications", ".nvm", ".gradle", ".m2", "go", ".docker"]
        if let walker = fm.enumerator(at: home, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsPackageDescendants]) {
            for case let url as URL in walker {
                let name = url.lastPathComponent
                if skip.contains(name) || walker.level > 5 { walker.skipDescendants(); continue }
                guard name == "pyvenv.cfg" else { continue }
                let root = url.deletingLastPathComponent()
                add(root, title: root.deletingLastPathComponent().lastPathComponent + "/" + root.lastPathComponent,
                    detail: abbreviate(root.path))
                walker.skipDescendants()
            }
        }
        return envs
    }

    nonisolated private static func abbreviate(_ path: String) -> String {
        path.hasPrefix(home.path) ? "~" + path.dropFirst(home.path.count) : path
    }

    // MARK: Package managers

    nonisolated private static func json(_ tool: String, _ args: [String], timeout: TimeInterval = 240) -> (Any?, String?) {
        let out = Shell.capture(tool, args, env: environment, timeout: timeout)
        let text = out.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else {
            let err = out.stderr.trimmingCharacters(in: .whitespacesAndNewlines)
            return (text.isEmpty && out.status == 0 ? [] as [Any] : nil, err.isEmpty ? nil : String(err.prefix(300)))
        }
        return (try? JSONSerialization.jsonObject(with: Data(text.utf8)), nil)
    }

    nonisolated private static func outdated(_ source: PackageSource) -> ([OutdatedPackage], String?) {
        switch source.kind {
        case .brewFormulae, .brewCasks:
            guard let brew else { return ([], "Homebrew isn't installed.") }
            let (obj, err) = json(brew, ["outdated", "--json=v2"])
            guard let dict = obj as? [String: Any] else { return ([], err ?? "Homebrew didn't answer.") }
            let list = dict[source.kind == .brewFormulae ? "formulae" : "casks"] as? [[String: Any]] ?? []
            return (list.compactMap { p in
                guard let name = p["name"] as? String, (p["pinned"] as? Bool) != true else { return nil }
                return OutdatedPackage(name: name, installed: (p["installed_versions"] as? [String])?.last ?? "?",
                                       latest: p["current_version"] as? String ?? "?")
            }.sorted { $0.name < $1.name }, nil)
        case .npmGlobal:
            guard let npm else { return ([], "npm isn't installed.") }
            let (obj, err) = json(npm, ["outdated", "-g", "--json"])
            guard let dict = obj as? [String: Any] else { return ([], obj == nil ? (err ?? "npm didn't answer.") : nil) }
            return (dict.compactMap { name, value in
                guard let v = value as? [String: Any], let latest = v["latest"] as? String else { return nil }
                return OutdatedPackage(name: name, installed: v["current"] as? String ?? "?", latest: latest)
            }.sorted { $0.name < $1.name }, nil)
        case .python(let python):
            let (obj, err) = json(python, ["-m", "pip", "list", "--outdated", "--format=json"], timeout: 600)
            guard let list = obj as? [[String: Any]] else {
                return ([], err.map { $0.contains("No module named pip") ? "This environment has no pip." : $0 } ?? "pip didn't answer.")
            }
            return (list.compactMap { p in
                guard let name = p["name"] as? String, let latest = p["latest_version"] as? String else { return nil }
                return OutdatedPackage(name: name, installed: p["version"] as? String ?? "?", latest: latest)
            }.sorted { $0.name.lowercased() < $1.name.lowercased() }, nil)
        }
    }

    /// Returns nil on success, or the last lines of what the package manager said.
    nonisolated private static func upgrade(_ source: PackageSource, _ names: [String]) -> String? {
        let out: Shell.Output
        switch source.kind {
        case .brewFormulae:
            guard let brew else { return "Homebrew isn't installed." }
            out = Shell.capture(brew, ["upgrade"] + names, env: environment, timeout: 3600)
        case .brewCasks:
            guard let brew else { return "Homebrew isn't installed." }
            out = Shell.capture(brew, ["upgrade", "--cask"] + names, env: environment, timeout: 3600)
        case .npmGlobal:
            guard let npm else { return "npm isn't installed." }
            out = Shell.capture(npm, ["install", "-g"] + names.map { $0 + "@latest" }, env: environment, timeout: 1800)
        case .python(let python):
            out = Shell.capture(python, ["-m", "pip", "install", "--upgrade"] + names, env: environment, timeout: 3600)
        }
        if out.ok { return nil }
        let tail = (out.stderr.isEmpty ? out.stdout : out.stderr).split(separator: "\n").suffix(4).joined(separator: "\n")
        return tail.isEmpty ? "The update didn't finish." : tail
    }
}
