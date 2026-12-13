import SwiftUI
import AppKit

// MARK: - System Junk

struct JunkView: View {
    @EnvironmentObject var state: AppState
    var body: some View {
        CleanModuleView(
            store: state.junk, icon: "trash.circle.fill", tint: Theme.cachesColor,
            title: "System Junk",
            message: "Find the temporary files, logs and leftovers that pile up as you use your Mac.",
            points: [("shippingbox", "App caches and logs — rebuilt automatically when needed"),
                     ("hammer", "Xcode build products, simulators and package-manager caches"),
                     ("trash", "The Trash on this Mac and on connected drives")],
            scanningTitle: "Looking for junk…",
            footnote: "Nothing is removed until you review the list and press Clean.")
    }
}

// MARK: - Privacy

struct PrivacyView: View {
    @EnvironmentObject var state: AppState
    var body: some View {
        CleanModuleView(
            store: state.privacy, icon: "hand.raised.fill", tint: Theme.downloadsColor,
            title: "Privacy",
            message: "Clear the traces of what you browse, open and type — per browser, item by item.",
            points: [("globe", "Browsing history, caches and cookies of Safari, Chrome, Firefox, Edge, Brave and more"),
                     ("clock.arrow.circlepath", "Recent documents, apps and servers lists"),
                     ("eye.slash", "File preview thumbnails and Terminal history")],
            cleanVerb: "Remove",
            scanningTitle: "Looking for traces…",
            footnote: "Smart cleaning keeps the cookies you use, so you stay signed in, and only removes history older than a month. Saved passwords and open tabs are never touched; bookmarks only if you tick them.",
            showsSizes: true,
            rulesBar: AnyView(PrivacyRulesBar(store: state.privacy)))
    }
}

/// The rules the Privacy scan follows: which cookies and how much history to remove, and sites
/// whose cookies always stay. Changing one scans again.
private struct PrivacyRulesBar: View {
    @ObservedObject var store: CleanModuleStore
    @AppStorage(PrivacyRules.Key.smartCookies) private var smartCookies = true
    @AppStorage(PrivacyRules.Key.cookieDays) private var cookieDays = 30
    @AppStorage(PrivacyRules.Key.historyOlderOnly) private var historyOlderOnly = true
    @AppStorage(PrivacyRules.Key.historyDays) private var historyDays = 30
    @AppStorage(PrivacyRules.Key.keepDomains) private var keepDomains = ""
    @State private var draft = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 22) {
                rule("Remove cookies unused for", smart: $smartCookies, days: $cookieDays, allTitle: "All")
                rule("Remove history older than", smart: $historyOlderOnly, days: $historyDays, allTitle: "All")
                Spacer(minLength: 0)
            }
            HStack(spacing: 10) {
                Text("ALWAYS KEEP COOKIES FOR").font(Theme.mono(10.5, weight: .medium)).tracking(0.9).foregroundStyle(.secondary)
                TextField("github.com, apple.com", text: $draft)
                    .textFieldStyle(.plain)
                    .font(.system(size: 12))
                    .padding(.horizontal, 8).frame(height: 26)
                    .overlay(Rectangle().strokeBorder(Theme.line, lineWidth: 1))
                    .onSubmit(applyDomains)
                    .disabled(!smartCookies)
                if draft != keepDomains {
                    Button("Apply", action: applyDomains)
                        .buttonStyle(CraftButtonStyle(kind: .secondary(destructive: false)))
                }
            }
            .opacity(smartCookies ? 1 : 0.45)
            .help("Cookies of these sites and their subdomains are never removed by smart cleaning")
        }
        .padding(.horizontal, 20).padding(.vertical, 12)
        .onAppear { draft = keepDomains }
    }

    private func rule(_ title: String, smart: Binding<Bool>, days: Binding<Int>, allTitle: String) -> some View {
        HStack(spacing: 10) {
            Text(title.uppercased()).font(Theme.mono(10.5, weight: .medium)).tracking(0.9).foregroundStyle(.secondary)
            HStack(spacing: -1) {
                ForEach(PrivacyRules.dayChoices, id: \.self) { n in
                    RuleChoice(title: n == 7 ? "1 wk" : n == 30 ? "1 mo" : "3 mo", selected: smart.wrappedValue && days.wrappedValue == n) {
                        smart.wrappedValue = true; days.wrappedValue = n; rescan()
                    }
                }
                RuleChoice(title: allTitle, selected: !smart.wrappedValue) { smart.wrappedValue = false; rescan() }
            }
        }
    }

    private func applyDomains() {
        let cleaned = PrivacyRules.domains(from: draft).joined(separator: ", ")
        draft = cleaned
        keepDomains = cleaned
        rescan()
    }

    private func rescan() { Task { await store.scan() } }
}

private struct RuleChoice: View {
    let title: String
    let selected: Bool
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            Text(title.uppercased()).font(Theme.mono(10.5, weight: .semibold)).tracking(0.5)
                .foregroundStyle(selected ? Theme.onFill : Theme.ink.opacity(0.85))
                .padding(.horizontal, 10).frame(height: 26)
                .background(Rectangle().fill(selected ? Theme.fill : .clear))
                .overlay(Rectangle().strokeBorder(selected ? Theme.fill : Theme.line, lineWidth: 1))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plainHand)
        .focusEffectDisabled()
        .zIndex(selected ? 1 : 0)
    }
}

// MARK: - App Permissions

struct PermissionsAuditView: View {
    @EnvironmentObject var state: AppState
    var body: some View {
        CleanModuleView(
            store: state.permissionsAudit, icon: "lock.shield.fill", tint: Theme.accent2,
            title: "App Permissions",
            message: "Find privacy permissions you no longer need: ones switched off, ones held by apps you haven't opened in months, and ones left behind by deleted apps.",
            points: [("togglepower", "Switched-off entries that only clutter System Settings"),
                     ("clock.badge.exclamationmark", "Apps unused for 6+ months that can still reach your files, screen or keyboard"),
                     ("questionmark.app.dashed", "Entries of apps you've already deleted")],
            cleanVerb: "Reset",
            scanningTitle: "Reading permissions…",
            footnote: "Resetting works like the − button in System Settings: the app asks again next time it needs access.",
            showsSizes: false)
    }
}

// MARK: - Threat Check

struct ThreatsView: View {
    @EnvironmentObject var state: AppState
    @ObservedObject private var store: ThreatStore
    @State private var confirm = false
    @State private var showTrusted = false

    init(store: ThreatStore) { self.store = store }

    var body: some View {
        Group {
            if store.isScanning {
                ScanningView(tint: Theme.pressureGreen, title: "Checking your Mac…", status: store.status)
            } else if store.lastScan == nil {
                ModuleIntro(icon: "shield.lefthalf.filled", tint: Theme.pressureGreen, title: "Threat Check",
                            message: "Audit everything that starts automatically and the signatures of your apps.",
                            points: [("bolt.horizontal", "Unsigned or tampered programs that launch at login"),
                                     ("arrow.down.doc", "Scripts that download and run code, or run from hidden folders"),
                                     ("person.badge.shield.checkmark", "Items pretending to be part of macOS")],
                            footnote: "A heuristic check of how Mac adware and malware usually persist — not a virus-signature database. Anything removed goes to the Trash.") {
                    Task { await store.scan() }
                }
            } else {
                results
            }
        }
        .confirmationDialog("Remove \(store.selected.count) item\(store.selected.count == 1 ? "" : "s")?",
                            isPresented: $confirm, titleVisibility: .visible) {
            Button("Remove", role: .destructive) {
                Task {
                    let (n, err) = await store.removeSelected()
                    if let err { state.notify(n > 0 ? "Removed \(n). \(err)" : err, .warning) }
                    else { state.notify("Removed \(n) item\(n == 1 ? "" : "s") — they're in the Trash if you need them back.", .success) }
                    state.refreshLoginItems()
                }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Startup items are stopped and their files moved to the Trash. Items in /Library ask for your password.")
        }
    }

    private var visible: [ThreatFinding] {
        store.findings.filter { showTrusted || $0.level >= .low }
    }

    private var results: some View {
        VStack(spacing: 0) {
            summary.padding(18)
            Rectangle().fill(Theme.line).frame(height: 1)
            if visible.isEmpty {
                AllClearView(tint: Theme.pressureGreen, title: "No threats found",
                             message: "Nothing suspicious starts automatically, and your apps' signatures are intact.")
            } else {
                ScrollView {
                    LazyVStack(spacing: 8) {
                        ForEach(visible) { f in
                            ThreatRow(finding: f) { store.toggle(f) }
                        }
                    }
                    .padding(14)
                }
            }
            ModuleBottomBar {
                Text("Last checked \(Format.relativeDate(store.lastScan))").font(.caption).foregroundStyle(.secondary)
            } trailing: {
                SelectAllButton(allSelected: !visible.isEmpty && visible.allSatisfy(\.selected), isEmpty: visible.isEmpty) {
                    store.setSelected($0, ids: Set(visible.map(\.id)))
                }
                GhostButton(title: "Check Again", icon: "arrow.clockwise") { Task { await store.scan() } }
                PillButton(title: store.isRemoving ? "Removing…" : "Remove", icon: "xmark.shield", tint: Theme.pressureRed) {
                    if !store.selected.isEmpty && !store.isRemoving { confirm = true }
                }
                .opacity(store.selected.isEmpty ? 0.5 : 1)
            }
        }
    }

    private var summary: some View {
        let high = store.findings.filter { $0.level == .high }.count
        let medium = store.findings.filter { $0.level == .medium }.count
        let low = store.findings.filter { $0.level == .low }.count
        return HStack(spacing: 14) {
            ZStack {
                Rectangle().fill((high > 0 ? Theme.pressureRed : medium > 0 ? Theme.pressureYellow : Theme.pressureGreen).opacity(0.18))
                    .frame(width: 54, height: 54)
                Image(systemName: high > 0 ? "exclamationmark.shield.fill" : "checkmark.shield.fill")
                    .font(.system(size: 24)).foregroundStyle(high > 0 ? Theme.pressureRed : medium > 0 ? Theme.pressureYellow : Theme.pressureGreen)
            }
            VStack(alignment: .leading, spacing: 3) {
                Text(high > 0 ? "\(high) high-risk item\(high == 1 ? "" : "s") found" : medium > 0 ? "A few things to review" : "Your Mac looks clean")
                    .font(Theme.display(18))
                Text("Checked \(store.checkedItems) startup items and \(store.checkedApps) apps").font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            HStack(spacing: 8) {
                Chip(text: "\(high) high", tint: Theme.pressureRed)
                Chip(text: "\(medium) medium", tint: Theme.pressureYellow)
                Chip(text: "\(low) low", tint: Theme.systemColor)
            }
        }
    }
}

private struct ThreatRow: View {
    let finding: ThreatFinding
    let toggle: () -> Void
    @State private var expanded = false

    var body: some View {
        Card(padding: 12, cornerRadius: 14) {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 11) {
                    DSCheck(isOn: finding.selected, tint: finding.level.color, toggle: toggle)
                    Image(systemName: icon).font(.system(size: 16, weight: .semibold)).foregroundStyle(finding.level.color)
                        .frame(width: 30, height: 30)
                        .background(Rectangle().fill(finding.level.color.opacity(0.15)))
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 6) {
                            Text(finding.title).font(.system(size: 13.5, weight: .semibold)).lineLimit(1)
                            Chip(text: finding.level.label, tint: finding.level.color)
                            Chip(text: finding.source.kindLabel)
                        }
                        Text([finding.detail, finding.reasons.first ?? ""].filter { !$0.isEmpty }.joined(separator: " · "))
                            .font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                    }
                    Spacer()
                    if let path = revealPath {
                        IconButton(icon: "magnifyingglass", help: "Show in Finder") { FileOps.reveal(URL(fileURLWithPath: path)) }
                    }
                    IconButton(icon: expanded ? "chevron.up" : "chevron.down", help: "Details") {
                        withAnimation(.easeInOut(duration: 0.2)) { expanded.toggle() }
                    }
                }
                if expanded {
                    VStack(alignment: .leading, spacing: 5) {
                        ForEach(finding.reasons, id: \.self) { r in
                            Label(r, systemImage: "smallcircle.filled.circle").font(.caption)
                        }
                        if let p = finding.program {
                            Text(p).font(.system(size: 11, design: .monospaced)).foregroundStyle(.secondary)
                                .textSelection(.enabled).lineLimit(3)
                        }
                        Text("Signature: \(finding.signer)").font(.caption).foregroundStyle(.secondary)
                    }
                    .padding(.leading, 60)
                }
            }
        }
    }

    private var icon: String {
        switch finding.source {
        case .launchItem: return "bolt.horizontal.circle"
        case .cron: return "calendar.badge.clock"
        case .app: return "app.badge"
        }
    }

    private var revealPath: String? {
        switch finding.source {
        case .launchItem(let plist, _, _, _): return plist
        case .app(let path): return path
        case .cron: return nil
        }
    }
}
