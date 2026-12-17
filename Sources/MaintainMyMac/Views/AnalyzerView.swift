import SwiftUI
import AppKit

struct AnalyzerBrowser: View {
    @EnvironmentObject var state: AppState
    @EnvironmentObject var store: AnalyzerStore
    @State private var confirmDelete = false
    @State private var hovered: String?
    /// A file or app clicked in the map or list: shown in a card with what can be done with it.
    @State private var inspected: DirNode?
    @State private var uninstallApp: InstalledApp?

    private let palette: [Color] = [
        Theme.appsColor, Theme.documentsColor, Theme.mediaColor, Theme.cachesColor,
        Theme.downloadsColor, Theme.developerColor, Theme.accent2, Theme.pressureGreen
    ]

    var body: some View {
        VStack(spacing: 0) {
            rootChips
            breadcrumb
            if store.isLoading { MeterBar(fraction: store.progressFraction, tint: Theme.developerColor, height: 3).padding(.horizontal, 20) }
            Rectangle().fill(Theme.line).frame(height: 1)
            content
            if !store.selection.isEmpty { footer }
        }
        .onAppear { if store.stack.isEmpty { store.setRoot(FileManager.default.homeDirectoryForCurrentUser) } }
        .onChange(of: store.current?.id) { _, _ in inspected = nil }
        .sheet(item: $uninstallApp) { app in UninstallSheet(app: app) }
        .confirmationDialog("Move \(store.selection.count) item(s) (\(Format.bytes(store.selectedSize))) to Trash?",
                            isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Move to Trash", role: .destructive) {
                let freed = store.selectedSize, n = store.selection.count
                store.deleteSelected()
                state.notify("Moved \(n) item\(n == 1 ? "" : "s") (\(Format.bytes(freed))) to Trash", .success)
            }
            Button("Cancel", role: .cancel) {}
        } message: { Text("Items go to the Trash, so you can restore them if needed.") }
    }

    private var rootChips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(AnalyzerStore.roots) { root in
                    let active = store.stack.first?.url == root.url
                    Button { store.setRoot(root.url, title: root.title) } label: {
                        HStack(spacing: 6) { Image(systemName: root.systemImage); Text(root.title) }
                            .font(.system(size: 12.5, weight: .medium))
                            .padding(.horizontal, 13).padding(.vertical, 8)
                            .foregroundStyle(active ? Theme.onFill : .secondary)
                            .background(Rectangle().fill(active ? AnyShapeStyle(Theme.fill) : AnyShapeStyle(Color.primary.opacity(0.045))))
                            .overlay(Rectangle().strokeBorder(Theme.line.opacity(active ? 0 : 1), lineWidth: 1))
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plainHand)
                }
            }
            .padding(.horizontal, 20).padding(.top, 8).padding(.bottom, 10)
        }
    }

    private var breadcrumb: some View {
        HStack(spacing: 6) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 4) {
                    ForEach(Array(store.stack.enumerated()), id: \.element.id) { idx, node in
                        Button { store.goTo(index: idx) } label: {
                            Text(node.name).font(.system(size: 13, weight: idx == store.stack.count - 1 ? .semibold : .regular))
                                .foregroundStyle(idx == store.stack.count - 1 ? .primary : .secondary)
                        }.buttonStyle(.plainHand)
                        if idx < store.stack.count - 1 {
                            Image(systemName: "chevron.right").font(.caption2).foregroundStyle(Theme.faint)
                        }
                    }
                }
            }
            Spacer()
            if store.isLoading {
                Text("\(Int(store.progressFraction * 100))%").font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Theme.developerColor).monospacedDigit()
            }
            Text(Format.bytes(store.currentTotal)).font(.system(size: 13, weight: .semibold)).monospacedDigit().foregroundStyle(.secondary)
            IconButton(icon: "arrow.up", help: "Up one level") { store.goUp() }
            IconButton(icon: "arrow.clockwise", help: "Rescan (clears cache)") { store.rescan() }
        }
        .padding(.horizontal, 20).padding(.vertical, 10)
    }

    @ViewBuilder private var content: some View {
        if store.children.isEmpty && store.isLoading {
            VStack(spacing: 12) {
                MeterBar(fraction: store.progressFraction, tint: Theme.developerColor).frame(width: 260)
                Text(store.progressText).font(.callout).foregroundStyle(.secondary)
            }.frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if store.children.isEmpty {
            EmptyHint(systemImage: "folder", title: "Nothing here",
                      subtitle: "This folder is empty or needs Full Disk Access to read.")
        } else {
            // The list on the left; the same items as bubbles on the right, sized by space.
            HStack(spacing: 0) {
                VStack(spacing: 0) {
                    listHeader
                    Rectangle().fill(Theme.line).frame(height: 1)
                ScrollView {
                    LazyVStack(spacing: 2) {
                        ForEach(Array(store.children.enumerated()), id: \.element.id) { idx, node in
                            NodeRow(node: node,
                                    fraction: store.largest > 0 ? Double(node.size) / Double(store.largest) : 0,
                                    color: palette[idx % palette.count],
                                    selected: store.selection.contains(node.id),
                                    highlighted: hovered == node.id,
                                    onToggle: { toggle(node) },
                                    onOpen: { tap(node) })
                            .onHover { hovered = $0 ? node.id : (hovered == node.id ? nil : hovered) }
                        }
                    }
                    .padding(.horizontal, 10).padding(.vertical, 8)
                }
                }
                .frame(width: 360)
                Rectangle().fill(Theme.line).frame(width: 1)
                BubbleMap(nodes: Array(store.children.prefix(40)), palette: palette,
                          selection: store.selection, hovered: $hovered,
                          total: store.currentTotal, title: store.current?.name ?? "") { node in tap(node) }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .overlay(alignment: .bottom) {
                    if let node = inspected {
                        InspectorCard(node: node, onTrash: {
                            store.selection = [node.id]; confirmDelete = true
                        }, onUninstall: { uninstallApp = Self.installedApp(node) },
                           onReveal: { NSWorkspace.shared.activateFileViewerSelecting([node.url]) },
                           onClose: { inspected = nil })
                        .padding(18)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                    }
                }
                .animation(.easeOut(duration: 0.2), value: inspected?.id)
            }
        }
    }

    private var footer: some View {
        HStack {
            Text("\(store.selection.count) selected · \(Format.bytes(store.selectedSize))").foregroundStyle(.secondary)
            Spacer()
            SelectAllButton(allSelected: !store.children.isEmpty && store.children.allSatisfy { store.selection.contains($0.id) },
                            isEmpty: store.children.isEmpty || store.isEssentialFolder) { on in
                let ids = Set(store.children.map(\.id))
                if on { store.selection.formUnion(ids) } else { store.selection.subtract(ids) }
            }
            .help(store.isEssentialFolder ? "Not offered here: everything in this folder is something your Mac needs. Tick items one by one." : "")
            PillButton(title: "Move to Trash", icon: "trash", tint: Theme.pressureRed) { confirmDelete = true }
        }
        .padding(.horizontal, 20).padding(.vertical, 12)
        .background(Theme.canvas)   // the app's own background, not macOS's grey bar
        .overlay(alignment: .bottom) { Rectangle().fill(Theme.line).frame(height: 1) }
    }

    /// Folders open; files, apps and links get the inspector card.
    private func tap(_ node: DirNode) {
        if node.canOpen { store.open(node) } else { inspected = node }
    }

    private static func installedApp(_ node: DirNode) -> InstalledApp {
        InstalledApp(name: node.url.deletingPathExtension().lastPathComponent, bundleID: Bundle(url: node.url)?.bundleIdentifier,
                     path: node.url, sizeBytes: node.size, lastUsed: nil,
                     isSystem: node.url.path.hasPrefix("/System/"))
    }

    /// "Select all" for the folder on show, with how many items it holds.
    private var listHeader: some View {
        let ids = Set(store.children.map(\.id))
        let all = !ids.isEmpty && ids.isSubset(of: store.selection)
        return HStack(spacing: 10) {
            DSCheck(isOn: all, tint: Theme.fill) {
                if all { store.selection.subtract(ids) } else { store.selection.formUnion(ids) }
            }
            .disabled(store.children.isEmpty || store.isEssentialFolder)
            Text("SELECT ALL").font(Theme.mono(10.5, weight: .medium)).tracking(0.9).foregroundStyle(.secondary)
            Spacer()
            Text("\(store.children.count) ITEMS · BIGGEST FIRST").font(Theme.mono(10, weight: .medium)).tracking(0.8).foregroundStyle(Theme.faint)
        }
        .padding(.horizontal, 18).frame(height: 38)
        .help(store.isEssentialFolder ? "Not offered here: everything in this folder is something your Mac needs. Tick items one by one." : "")
    }

    private func toggle(_ node: DirNode) {
        if store.selection.contains(node.id) { store.selection.remove(node.id) } else { store.selection.insert(node.id) }
    }
}

private struct NodeRow: View {
    let node: DirNode
    let fraction: Double
    let color: Color
    let selected: Bool
    var highlighted = false
    let onToggle: () -> Void
    let onOpen: () -> Void

    var body: some View {
        HoverRow(selected: selected || highlighted) {
            HStack(spacing: 11) {
                DSCheck(isOn: selected, tint: color, toggle: onToggle)
                FileIcon(path: node.url.path, size: 26)
                VStack(alignment: .leading, spacing: 3) {
                    Text(node.name).font(.system(size: 13, weight: .medium)).lineLimit(1)
                    MeterBar(fraction: node.measuring ? 0 : fraction, tint: color, height: 4).frame(maxWidth: 160)
                }
                Spacer()
                VStack(alignment: .trailing, spacing: 2) {
                    if node.measuring {
                        Text("Calculating…").font(.caption).foregroundStyle(Theme.faint)
                    } else if let target = node.linkTarget {
                        Text("Alias → \(target)").font(.caption).foregroundStyle(Theme.faint).lineLimit(1)
                    } else if node.noAccess {
                        Text("No access").font(.caption).foregroundStyle(Theme.faint)
                            .help("A system folder only macOS itself can read")
                    } else {
                        Text(Format.bytes(node.size)).font(.system(size: 13, weight: .semibold)).monospacedDigit()
                        if node.isDirectory {
                            Text("\(node.childCount) item\(node.childCount == 1 ? "" : "s")").font(.caption2).foregroundStyle(.secondary)
                        }
                    }
                }
                Button(action: onOpen) {
                    Image(systemName: node.canOpen ? "chevron.right" : node.isPackage ? "app.badge" : "info.circle")
                        .font(.system(size: 12, weight: .semibold)).foregroundStyle(.secondary)
                        .frame(width: 26, height: 26).contentShape(Rectangle())
                }
                .buttonStyle(.plainHand)
                .help(node.canOpen ? "Open folder" : "Show details")
            }
            .contentShape(Rectangle())
            .onTapGesture { onOpen() }
            .handCursor()
        }
    }
}

/// The current folder as bubbles, each sized by the space it takes (area ∝ bytes), packed around
/// the centre. Click a folder to go into it; click a file to select it. Hovering links the bubble
/// and its row in the list.
private struct BubbleMap: View {
    let nodes: [DirNode]
    let palette: [Color]
    let selection: Set<String>
    @Binding var hovered: String?
    let total: Int64
    let title: String
    let onTap: (DirNode) -> Void

    var body: some View {
        GeometryReader { geo in
            let placed = Self.layout(nodes, in: geo.size.insetBy(28))
            ZStack(alignment: .topLeading) {
                ForEach(Array(placed.enumerated()), id: \.element.node.id) { idx, item in
                    bubble(item, color: color(for: item.node, index: idx))
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(title.uppercased()).font(Theme.mono(10.5, weight: .medium)).tracking(1).foregroundStyle(.secondary)
                    Text(Format.bytes(total)).font(Theme.display(20))
                }
                .padding(16)
                .allowsHitTesting(false)
            }
            .frame(width: geo.size.width, height: geo.size.height)
            .animation(.spring(duration: 0.45, bounce: 0.12), value: placed.map(\.frame))
        }
        .background(Theme.canvas)
    }

    private func color(for node: DirNode, index: Int) -> Color {
        node.isDirectory ? palette[index % palette.count] : Color.secondary
    }

    @ViewBuilder private func bubble(_ item: Placed, color: Color) -> some View {
        let node = item.node
        let on = selection.contains(node.id), hot = hovered == node.id
        let d = item.frame.width
        ZStack {
            Circle().fill(color.opacity(node.measuring ? 0.06 : hot ? 0.34 : on ? 0.28 : 0.16))
            Circle().strokeBorder(on ? Theme.fill : color.opacity(hot ? 0.95 : 0.55),
                                  style: StrokeStyle(lineWidth: on ? 2.5 : 1, dash: node.measuring ? [3, 3] : []))
            if node.measuring {
                ProgressView().controlSize(.mini).opacity(d > 24 ? 1 : 0)
            } else if d > 56 {
                VStack(spacing: 1) {
                    Text(node.name).font(.system(size: min(13, d / 7), weight: .semibold)).lineLimit(1)
                    Text(Format.bytes(node.size)).font(Theme.mono(min(11, d / 8.5))).foregroundStyle(.secondary)
                }
                .padding(.horizontal, d * 0.14)
                .minimumScaleFactor(0.7)
            }
        }
        .frame(width: d, height: d)
        .contentShape(Circle())
        .position(x: item.frame.midX, y: item.frame.midY)
        .onHover { hovered = $0 ? node.id : (hovered == node.id ? nil : hovered) }
        .onTapGesture { onTap(node) }
        .handCursor()
        .help("\(node.name) · \(Format.bytes(node.size))\(node.isDirectory ? " · click to open" : "")")
    }

    struct Placed: Equatable { let node: DirNode; let frame: CGRect }

    /// Circle packing by relaxation: start on a sunflower spiral, then push overlapping circles
    /// apart and pull everything toward the middle, then scale to fit. Deterministic, and quick for
    /// the 40 bubbles shown.
    static func layout(_ nodes: [DirNode], in size: CGSize) -> [Placed] {
        // Items still being measured show as small pending bubbles, so a folder never looks emptier
        // than it is while its sizes come in.
        let items = nodes.filter { $0.size > 0 || $0.measuring }
        guard !items.isEmpty, size.width > 0, size.height > 0 else { return [] }
        let maxSize = Double(max(1, items.map(\.size).max() ?? 1))
        let r = items.map { CGFloat($0.measuring ? 0.1 : max(0.06, sqrt(Double($0.size) / maxSize))) * 100 }
        var p = [CGPoint](repeating: .zero, count: items.count)
        for i in p.indices {
            let a = Double(i) * 2.399963, d = sqrt(Double(i)) * 60
            p[i] = CGPoint(x: cos(a) * d, y: sin(a) * d)
        }
        let gap: CGFloat = 4
        for _ in 0..<220 {
            for i in p.indices { p[i].x *= 0.985; p[i].y *= 0.985 }
            for i in p.indices {
                for j in (i + 1)..<p.count {
                    let dx = p[j].x - p[i].x, dy = p[j].y - p[i].y
                    let dist = max(0.01, (dx * dx + dy * dy).squareRoot())
                    let overlap = r[i] + r[j] + gap - dist
                    guard overlap > 0 else { continue }
                    let wi = r[j] / (r[i] + r[j]), wj = r[i] / (r[i] + r[j])
                    p[i].x -= dx / dist * overlap * wi; p[i].y -= dy / dist * overlap * wi
                    p[j].x += dx / dist * overlap * wj; p[j].y += dy / dist * overlap * wj
                }
            }
        }
        let minX = zip(p, r).map { $0.x - $1 }.min()!, maxX = zip(p, r).map { $0.x + $1 }.max()!
        let minY = zip(p, r).map { $0.y - $1 }.min()!, maxY = zip(p, r).map { $0.y + $1 }.max()!
        let scale = min(size.width / (maxX - minX), size.height / (maxY - minY))
        let ox = (size.width - (maxX - minX) * scale) / 2 + 28, oy = (size.height - (maxY - minY) * scale) / 2 + 28
        return items.indices.map { i in
            let d = r[i] * 2 * scale
            return Placed(node: items[i], frame: CGRect(x: (p[i].x - r[i] - minX) * scale + ox,
                                                        y: (p[i].y - r[i] - minY) * scale + oy, width: d, height: d))
        }
    }
}

private extension CGSize {
    func insetBy(_ d: CGFloat) -> CGSize { CGSize(width: max(0, width - 2 * d), height: max(0, height - 2 * d)) }
}

/// What can be done with a file or app picked in Storage Map: its size, kind and where it is, with
/// Move to Trash (files) or Uninstall (apps, with their leftovers), and Show in Finder.
private struct InspectorCard: View {
    let node: DirNode
    let onTrash: () -> Void
    let onUninstall: () -> Void
    let onReveal: () -> Void
    let onClose: () -> Void

    private var modified: Date? { try? node.url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate }
    private var kind: String {
        if node.linkTarget != nil { return "Alias" }
        if node.url.pathExtension.lowercased() == "app" { return "Application" }
        if node.isPackage { return "Package" }
        if node.noAccess { return "System folder" }
        return (try? node.url.resourceValues(forKeys: [.localizedTypeDescriptionKey]).localizedTypeDescription) ?? "File"
    }

    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            FileIcon(path: node.url.path, size: 44)
            VStack(alignment: .leading, spacing: 4) {
                Text(node.name).font(.system(size: 14, weight: .semibold)).lineLimit(1)
                Text([kind, node.linkTarget == nil ? Format.bytes(node.size) : "→ \(node.linkTarget ?? "")",
                      modified.map { "modified \(Format.relativeDate($0))" }].compactMap { $0 }.joined(separator: " · "))
                    .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                Text(node.url.path.replacingOccurrences(of: FileOps.home.path, with: "~"))
                    .font(Theme.mono(10.5)).foregroundStyle(Theme.faint).lineLimit(1).truncationMode(.middle)
                    .textSelection(.enabled)
                HStack(spacing: 6) {
                    if node.url.pathExtension.lowercased() == "app" {
                        Button("Uninstall…", action: onUninstall).buttonStyle(CraftButtonStyle(kind: .primary(nil)))
                    } else if node.linkTarget == nil && !node.noAccess {
                        Button("Move to Trash", action: onTrash).buttonStyle(CraftButtonStyle(kind: .primary(nil)))
                    }
                    Button("Show in Finder", action: onReveal).buttonStyle(CraftButtonStyle(kind: .secondary(destructive: false)))
                }
                .padding(.top, 6)
            }
            Spacer(minLength: 0)
            Button(action: onClose) {
                Image(systemName: "xmark").font(.system(size: 10, weight: .bold)).foregroundStyle(.secondary)
                    .frame(width: 24, height: 24).overlay(Rectangle().strokeBorder(Theme.line, lineWidth: 1))
            }
            .buttonStyle(.plainHand)
        }
        .padding(16)
        .frame(maxWidth: 560)
        .background(Theme.raised)
        .overlay(Rectangle().strokeBorder(Theme.lineStrong, lineWidth: 1))
        .shadow(color: .black.opacity(0.25), radius: 18, y: 8)
    }
}
