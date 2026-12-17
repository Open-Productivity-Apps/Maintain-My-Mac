import SwiftUI
import AppKit

/// Dependencies Updater: outdated packages from the Mac's package managers (Homebrew, npm), then,
/// in their own section, the virtual environments made for coding projects, which are only
/// updated after a warning.
struct DependenciesView: View {
    @EnvironmentObject var state: AppState
    @ObservedObject var store: DependenciesStore
    /// The environment waiting for "Yes" in the warning.
    @State private var confirmEnv: PackageSource?

    var body: some View {
        Group {
            if store.globals.isEmpty && store.environments.isEmpty && !store.scanning && store.lastCheck == nil {
                ModuleIntro(icon: "shippingbox.and.arrow.backward.fill", tint: Theme.developerColor, title: "Dependencies Updater",
                            message: "Find packages with newer versions: Homebrew tools and apps, global npm packages, and the Python environments in your projects.",
                            points: [("network", "Checks ask Homebrew, npm and PyPI over the internet, only when you press Check"),
                                     ("terminal", "Virtual environments are listed separately and checked one at a time"),
                                     ("exclamationmark.bubble", "Updating an environment asks first: your project may rely on the versions it has")],
                            footnote: "Nothing is updated until you pick it and press Update.") {
                    Task { await store.scan() }
                }
            } else {
                content
            }
        }
        .overlay { if let env = confirmEnv { confirmation(env) } }
        .animation(.easeOut(duration: 0.18), value: confirmEnv?.id)
    }

    private var content: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    header
                    VStack(alignment: .leading, spacing: 10) {
                        SectionTitle(number: 1, title: "Global dependencies", subtitle: "Installed for your whole Mac by its package managers")
                        if store.globals.isEmpty {
                            emptyBox("No Homebrew or npm found on this Mac.")
                        } else {
                            ForEach(store.globals) { source in sourceCard(source, isEnvironment: false) }
                        }
                    }
                    VStack(alignment: .leading, spacing: 10) {
                        HStack(alignment: .bottom) {
                            SectionTitle(number: 2, title: "Virtual environments",
                                         subtitle: "Python environments made for your coding projects. Check each when you need to.")
                            Spacer()
                            if !store.environments.isEmpty {
                                Button { Task { await store.checkAllEnvironments() } } label: { Label("Check All", systemImage: "arrow.clockwise") }
                                    .buttonStyle(CraftButtonStyle(kind: .secondary(destructive: false)))
                            }
                        }
                        if store.environments.isEmpty {
                            emptyBox(store.scanning ? "Looking for environments…" : "No Python virtual environments or conda environments found.")
                        } else {
                            ForEach(store.environments) { env in sourceCard(env, isEnvironment: true) }
                        }
                    }
                }
                .padding(.horizontal, 28).padding(.vertical, 24)
            }
            ModuleBottomBar {
                VStack(alignment: .leading, spacing: 2) {
                    Text("\(store.totalOutdated) update\(store.totalOutdated == 1 ? "" : "s") found").font(.system(size: 15, weight: .semibold))
                    Text(store.scanning ? "Checking…" : "Checked \(Format.relativeDate(store.lastCheck))").font(.caption).foregroundStyle(.secondary)
                }
            } trailing: {
                GhostButton(title: store.scanning ? "Checking…" : "Check Again", icon: "arrow.clockwise") { Task { await store.scan() } }
                    .disabled(store.scanning)
            }
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 8) {
            Eyebrow(number: 4, text: "Applications / Dependencies Updater")
            Headline(text: store.totalOutdated == 0 ? "Your dependencies are" : "\(store.totalOutdated) dependencies can be",
                     accent: store.totalOutdated == 0 ? "up to date." : "updated.")
        }
    }

    private func emptyBox(_ text: String) -> some View {
        Text(text).font(.system(size: 13)).foregroundStyle(.secondary)
            .padding(.horizontal, 14).frame(maxWidth: .infinity, minHeight: 48, alignment: .leading)
            .overlay(Rectangle().strokeBorder(Theme.line, lineWidth: 1))
    }

    // MARK: A source and its packages

    private func sourceCard(_ source: PackageSource, isEnvironment: Bool) -> some View {
        let busy = store.busy.contains(source.id)
        let picked = source.packages.filter { store.selected.contains(DependenciesStore.key(source, $0)) }
        return VStack(spacing: 0) {
            HStack(spacing: 12) {
                Image(systemName: source.icon).font(.system(size: 14, weight: .semibold)).foregroundStyle(.white)
                    .frame(width: 30, height: 30)
                    .background(Rectangle().fill(Theme.tileColor(isEnvironment ? Theme.accent2 : Theme.developerColor)))
                VStack(alignment: .leading, spacing: 1) {
                    Text(source.title).font(.system(size: 13.5, weight: .semibold)).lineLimit(1)
                    Text(source.detail).font(Theme.mono(10.5)).foregroundStyle(Theme.faint).lineLimit(1).truncationMode(.middle)
                }
                Spacer()
                if busy {
                    ProgressView().controlSize(.small)
                } else if !source.checked {
                    Text("NOT CHECKED").font(Theme.mono(10, weight: .medium)).tracking(0.8).foregroundStyle(Theme.faint)
                } else if source.error == nil {
                    Text(source.packages.isEmpty ? "UP TO DATE" : "\(source.packages.count) OUTDATED")
                        .font(Theme.mono(10, weight: .semibold)).tracking(0.8)
                        .foregroundStyle(source.packages.isEmpty ? Theme.pressureGreen : Theme.pressureYellow)
                }
                if isEnvironment || !source.checked {
                    Button(source.checked ? "Check Again" : "Check") { Task { await store.check(source.id) } }
                        .buttonStyle(CraftButtonStyle(kind: .secondary(destructive: false)))
                        .disabled(busy)
                }
                if !picked.isEmpty {
                    Button { update(source, isEnvironment: isEnvironment) } label: {
                        Label("Update \(picked.count)", systemImage: "arrow.down.circle")
                    }
                    .buttonStyle(CraftButtonStyle(kind: .primary(Theme.pressureGreen)))
                    .disabled(busy)
                }
            }
            .padding(.horizontal, 14).padding(.vertical, 12)

            if let error = source.error {
                Text(error).font(.caption).foregroundStyle(Theme.pressureRed)
                    .textSelection(.enabled)
                    .padding(.horizontal, 14).padding(.bottom, 10)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            ForEach(source.packages) { pkg in
                let key = DependenciesStore.key(source, pkg)
                HStack(spacing: 10) {
                    DSCheck(isOn: store.selected.contains(key)) {
                        if store.selected.contains(key) { store.selected.remove(key) } else { store.selected.insert(key) }
                    }
                    Text(pkg.name).font(.system(size: 12.5, weight: .medium)).lineLimit(1)
                    Spacer()
                    Text(pkg.installed).font(Theme.mono(11)).foregroundStyle(.secondary)
                    Image(systemName: "arrow.right").font(.system(size: 9, weight: .bold)).foregroundStyle(Theme.faint)
                    Text(pkg.latest).font(Theme.mono(11, weight: .semibold)).foregroundStyle(Theme.pressureGreen)
                }
                .padding(.horizontal, 14).frame(height: 32)
                .overlay(alignment: .top) { Rectangle().fill(Theme.line).frame(height: 1) }
            }
        }
        .overlay(Rectangle().strokeBorder(Theme.line, lineWidth: 1))
    }

    private func update(_ source: PackageSource, isEnvironment: Bool) {
        if isEnvironment { confirmEnv = source; return }
        run(source)
    }

    private func run(_ source: PackageSource) {
        Task {
            if let error = await store.updateSelected(in: source.id) {
                state.notify("\(source.title): \(error)", .error)
            } else {
                state.notify("Updated packages in \(source.title)", .success)
            }
        }
    }

    // MARK: The warning before an environment changes

    private func confirmation(_ env: PackageSource) -> some View {
        ZStack {
            Color.black.opacity(0.3).ignoresSafeArea()
            EnvironmentWarning(env: env) {
                confirmEnv = nil
            } proceed: {
                confirmEnv = nil
                run(env)
            }
            .shadow(color: .black.opacity(0.35), radius: 30, y: 12)
        }
    }
}

/// "This is your virtual environment…": no red anywhere, and the green Yes only works after
/// 7 seconds, so the warning gets read.
private struct EnvironmentWarning: View {
    let env: PackageSource
    let cancel: () -> Void
    let proceed: () -> Void
    @State private var remaining = 7

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 12) {
                Image(systemName: "terminal.fill").font(.system(size: 18, weight: .semibold)).foregroundStyle(.white)
                    .frame(width: 40, height: 40).background(Rectangle().fill(Theme.tileColor(Theme.accent2)))
                VStack(alignment: .leading, spacing: 2) {
                    Text("Update \(env.title)?").font(Theme.display(20))
                    Text(env.detail).font(Theme.mono(10.5)).foregroundStyle(Theme.faint)
                }
            }
            Text("This is your virtual environment that you set up. The applications using it may face issues with updated dependencies. Continue?")
                .font(.system(size: 13.5))
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                Spacer()
                Button("Cancel", action: cancel)
                    .buttonStyle(CraftButtonStyle(kind: .secondary(destructive: false)))
                    .keyboardShortcut(.cancelAction)
                Button(action: proceed) {
                    Label(remaining > 0 ? "Yes (\(remaining))" : "Yes", systemImage: "checkmark")
                        .contentTransition(.numericText())
                }
                .buttonStyle(CraftButtonStyle(kind: .primary(Theme.pressureGreen)))
                .disabled(remaining > 0)
            }
        }
        .padding(24)
        .frame(width: 460)
        .background(Theme.canvas)
        .overlay(Rectangle().strokeBorder(Theme.lineStrong, lineWidth: 1))
        .focusEffectDisabled()
        .task {
            while remaining > 0 {
                try? await Task.sleep(for: .seconds(1))
                withAnimation { remaining -= 1 }
            }
        }
    }
}
