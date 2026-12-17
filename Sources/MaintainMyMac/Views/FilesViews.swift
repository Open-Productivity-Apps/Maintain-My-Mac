import SwiftUI
import AppKit
import UniformTypeIdentifiers

// MARK: - Large & Old Files / Duplicates / Downloads

struct ClutterView: View {
    @EnvironmentObject var state: AppState
    @ObservedObject var store: ClutterStore
    @State private var section: Section = .large

    enum Section: Hashable { case large, downloads }

    var body: some View {
        VStack(spacing: 0) {
            Segmented(items: [
                .init(value: .large, title: "Large & Old", icon: "doc.fill"),
                .init(value: .downloads, title: "Downloads", icon: "arrow.down.circle")
            ], selection: $section)
            .padding(.vertical, 12)
            Rectangle().fill(Theme.line).frame(height: 1)
            switch section {
            case .large: LargeFilesPane(store: store)
            case .downloads: DownloadsPane(store: store)
            }
        }
    }
}

/// Duplicates, its own page under Files: identical files, usually a second copy in Downloads.
struct DuplicatesView: View {
    @EnvironmentObject var state: AppState
    var body: some View { DuplicatesPane(store: state.clutter) }
}

enum FileKind: String, CaseIterable, Identifiable {
    case all = "All", videos = "Videos", archives = "Archives", images = "Disk Images", audio = "Audio", documents = "Documents", other = "Other"
    var id: String { rawValue }

    static func of(_ url: URL) -> FileKind {
        let ext = url.pathExtension.lowercased()
        if ["mov", "mp4", "m4v", "mkv", "avi", "webm", "hevc"].contains(ext) { return .videos }
        if ["zip", "rar", "7z", "tar", "gz", "tgz", "bz2", "xz", "xip"].contains(ext) { return .archives }
        if ["dmg", "iso", "img", "pkg", "sparseimage", "sparsebundle", "ipsw"].contains(ext) { return .images }
        if ["mp3", "wav", "aiff", "flac", "m4a", "aac", "logicx"].contains(ext) { return .audio }
        if ["pdf", "doc", "docx", "key", "pages", "numbers", "ppt", "pptx", "xls", "xlsx", "psd", "ai", "sketch", "fig"].contains(ext) { return .documents }
        return .other
    }

    var icon: String {
        switch self {
        case .all: return "doc.on.doc"
        case .videos: return "film"
        case .archives: return "archivebox"
        case .images: return "opticaldiscdrive"
        case .audio: return "music.note"
        case .documents: return "doc.richtext"
        case .other: return "doc"
        }
    }
}

private struct LargeFilesPane: View {
    @EnvironmentObject var state: AppState
    @ObservedObject var store: ClutterStore
    @State private var minSize: Int64 = 100 * 1024 * 1024
    @State private var age: Int = 0
    @State private var kind: FileKind = .all
    @State private var selected: Set<String> = []
    @State private var confirm = false

    private var filtered: [UserFile] {
        let cutoff = age > 0 ? Date().addingTimeInterval(-Double(age) * 86_400) : nil
        return store.largeFiles.filter { f in
            f.sizeBytes >= minSize
                && (kind == .all || FileKind.of(f.url) == kind)
                && (cutoff == nil || (FileOps.lastOpened(f.url) ?? .distantPast) < cutoff!)
        }
    }
    private var chosen: [UserFile] { filtered.filter { selected.contains($0.id) } }

    private var groupedByKind: [(kind: FileKind, files: [UserFile])] {
        Dictionary(grouping: filtered, by: { FileKind.of($0.url) })
            .map { (kind: $0.key, files: $0.value.sorted { $0.sizeBytes > $1.sizeBytes }) }
            .sorted { $0.files.reduce(0) { $0 + $1.sizeBytes } > $1.files.reduce(0) { $0 + $1.sizeBytes } }
    }

    /// "VIDEOS · 12 files · 38 GB", with a box that ticks the whole group.
    private func kindHeader(_ kind: FileKind, _ files: [UserFile]) -> some View {
        let ids = Set(files.map(\.id))
        let picked = ids.intersection(selected).count
        return HStack(spacing: 10) {
            NativeCheckbox(value: picked == ids.count ? .on : picked > 0 ? .mixed : .off) {
                if picked == ids.count { selected.subtract(ids) } else { selected.formUnion(ids) }
            }
            .fixedSize()
            Image(systemName: kind.icon).font(.system(size: 12, weight: .semibold)).foregroundStyle(Theme.documentsColor)
                .frame(width: 22)
            Text(kind.rawValue.uppercased()).font(Theme.mono(10.5, weight: .semibold)).tracking(0.9)
            Text("\(files.count) file\(files.count == 1 ? "" : "s")").font(.caption).foregroundStyle(.secondary)
            Spacer()
            Text(Format.bytes(files.reduce(0) { $0 + $1.sizeBytes })).font(Theme.mono(11, weight: .semibold)).monospacedDigit()
        }
        .padding(.horizontal, 10).frame(height: 34)
        .background(Theme.canvas)
        .overlay(alignment: .bottom) { Rectangle().fill(Theme.line).frame(height: 1) }
    }

    var body: some View {
        Group {
            if store.isScanningLarge {
                ScanningView(tint: Theme.documentsColor, title: "Finding large files…", status: "Desktop, Documents, Downloads, Movies, Music, Pictures")
            } else if !store.largeScanned {
                ModuleIntro(icon: "doc.fill", tint: Theme.documentsColor, title: "Large & Old Files",
                            message: "Find the biggest files in your folders and the ones you haven't opened in ages.",
                            footnote: "Files are moved to the Trash, never deleted outright.") {
                    Task { await store.scanLargeFiles() }
                }
            } else {
                VStack(spacing: 0) {
                    filters
                    Rectangle().fill(Theme.line).frame(height: 1)
                    if filtered.isEmpty {
                        EmptyHint(systemImage: "doc.text.magnifyingglass", title: "No files match", subtitle: "Try a smaller size or a different age.")
                    } else {
                        // Grouped by kind (videos, disk images, archives…), biggest group first.
                        ScrollView {
                            LazyVStack(spacing: 2, pinnedViews: [.sectionHeaders]) {
                                ForEach(groupedByKind, id: \.kind) { group in
                                    Section {
                                        ForEach(group.files) { f in
                                            HoverRow { FileLine(file: f, selected: selected.contains(f.id), showAge: true) { toggle(f) } }
                                        }
                                    } header: {
                                        kindHeader(group.kind, group.files)
                                    }
                                }
                            }
                            .padding(12)
                        }
                    }
                    ModuleBottomBar {
                        Text("\(chosen.count) selected · \(Format.bytes(chosen.reduce(0) { $0 + $1.sizeBytes }))")
                            .font(.system(size: 14, weight: .semibold))
                    } trailing: {
                        SelectAllButton(allSelected: !filtered.isEmpty && chosen.count == filtered.count, isEmpty: filtered.isEmpty) { on in
                            selected = on ? Set(filtered.map(\.id)) : []
                        }
                        GhostButton(title: "Rescan", icon: "arrow.clockwise") { selected = []; Task { await store.scanLargeFiles() } }
                        PillButton(title: "Move to Trash", icon: "trash", tint: Theme.pressureRed) { if !chosen.isEmpty { confirm = true } }
                            .opacity(chosen.isEmpty ? 0.5 : 1)
                    }
                }
            }
        }
        .confirmationDialog("Move \(chosen.count) file\(chosen.count == 1 ? "" : "s") to the Trash?", isPresented: $confirm, titleVisibility: .visible) {
            Button("Move to Trash", role: .destructive) {
                let freed = store.trash(chosen); selected = []
                state.notify("Moved \(Format.bytes(freed)) to the Trash", .success); state.refreshVolume()
            }
            Button("Cancel", role: .cancel) {}
        }
    }

    private func toggle(_ f: UserFile) { if selected.contains(f.id) { selected.remove(f.id) } else { selected.insert(f.id) } }

    private var filters: some View {
        HStack(spacing: 10) {
            Picker("", selection: $minSize) {
                Text("Over 50 MB").tag(Int64(50 * 1024 * 1024))
                Text("Over 100 MB").tag(Int64(100 * 1024 * 1024))
                Text("Over 500 MB").tag(Int64(500 * 1024 * 1024))
                Text("Over 1 GB").tag(Int64(1024 * 1024 * 1024))
            }.fixedSize()
            Picker("", selection: $age) {
                Text("Any age").tag(0)
                Text("Not opened in 1 month").tag(30)
                Text("Not opened in 6 months").tag(180)
                Text("Not opened in 1 year").tag(365)
            }.fixedSize()
            Picker("", selection: $kind) {
                ForEach(FileKind.allCases) { Text($0.rawValue).tag($0) }
            }.fixedSize()
            Spacer()
            Text("\(filtered.count) files · \(Format.bytes(filtered.reduce(0) { $0 + $1.sizeBytes }))")
                .font(.subheadline).foregroundStyle(.secondary)
        }
        .padding(.horizontal, 18).padding(.vertical, 10)
    }
}

private struct FileLine: View {
    let file: UserFile
    let selected: Bool
    var showAge = false
    var note: String? = nil
    let toggle: () -> Void

    var body: some View {
        HStack(spacing: 11) {
            DSCheck(isOn: selected, tint: Theme.documentsColor, toggle: toggle)
            FileIcon(path: file.url.path, size: 30)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(file.name).font(.system(size: 13, weight: .medium)).lineLimit(1).truncationMode(.middle)
                    if let note { Chip(text: note, tint: Theme.pressureGreen) }
                }
                Text(file.url.deletingLastPathComponent().path.replacingOccurrences(of: FileOps.home.path, with: "~"))
                    .font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
            }
            Spacer(minLength: 8)
            if showAge {
                Text("Opened \(Format.relativeDate(FileOps.lastOpened(file.url)))").font(.caption).foregroundStyle(Theme.faint)
            }
            Text(Format.bytes(file.sizeBytes)).font(.system(size: 12.5, weight: .semibold)).monospacedDigit().frame(minWidth: 70, alignment: .trailing)
            IconButton(icon: "magnifyingglass", help: "Show in Finder") { FileOps.reveal(file.url) }
        }
        .contentShape(Rectangle())
        .onTapGesture(perform: toggle)
        .handCursor()
    }
}

private struct DuplicatesPane: View {
    @EnvironmentObject var state: AppState
    @ObservedObject var store: ClutterStore
    @State private var selected: Set<String> = []
    @State private var confirm = false

    private var chosen: [UserFile] { store.duplicates.flatMap(\.files).filter { selected.contains($0.id) } }

    var body: some View {
        Group {
            if store.isScanningDuplicates {
                ScanningView(tint: Theme.documentsColor, title: "Comparing files…", status: store.duplicateStatus)
            } else if !store.duplicatesScanned {
                ModuleIntro(icon: "doc.on.doc.fill", tint: Theme.documentsColor, title: "Duplicates",
                            message: "Find identical copies of files across your folders, byte for byte. Most often it's a download you already filed somewhere else.",
                            points: [("checkmark.seal", "Compares content, not names — renamed copies are found too"),
                                     ("arrow.down.circle", "Ticks the copies in Downloads, and keeps the one you filed elsewhere"),
                                     ("star", "Otherwise keeps the oldest copy, most likely the original")],
                            footnote: "Files of 1 MB or more in Desktop, Documents, Downloads, Pictures, Movies and Music. Your Photos library is left alone.") {
                    Task { await store.scanDuplicates(); autoSelect() }
                }
            } else if store.duplicates.isEmpty {
                VStack(spacing: 0) {
                    AllClearView(tint: Theme.documentsColor, title: "No duplicates", message: "Every file in your folders is one of a kind.")
                    ModuleBottomBar { EmptyView() } trailing: {
                        GhostButton(title: "Scan Again", icon: "arrow.clockwise") { Task { await store.scanDuplicates(); autoSelect() } }
                    }
                }
            } else {
                VStack(spacing: 0) {
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 12) {
                            ForEach(store.duplicates) { g in
                                Card(padding: 10, cornerRadius: 14) {
                                    VStack(alignment: .leading, spacing: 4) {
                                        HStack {
                                            Text("\(g.files.count) copies of \(g.files.first?.name ?? "")").font(.system(size: 13, weight: .semibold)).lineLimit(1)
                                            Spacer()
                                            Text("\(Format.bytes(g.wasted)) extra").font(.caption).foregroundStyle(Theme.cachesColor)
                                        }
                                        .padding(.horizontal, 8).padding(.top, 4)
                                        ForEach(g.files) { f in
                                            HoverRow {
                                                FileLine(file: f, selected: selected.contains(f.id), note: f.id == g.keep ? "Keep" : nil) { toggle(f, in: g) }
                                            }
                                        }
                                    }
                                }
                            }
                        }
                        .padding(14)
                    }
                    ModuleBottomBar {
                        Text("\(chosen.count) selected · \(Format.bytes(chosen.reduce(0) { $0 + $1.sizeBytes }))").font(.system(size: 14, weight: .semibold))
                    } trailing: {
                        GhostButton(title: "Select All Copies", icon: "wand.and.stars") { autoSelect() }
                            .help("Selects every copy except the one to keep: outside Downloads, or the oldest")
                        GhostButton(title: "Deselect All", icon: "circle") { selected = [] }
                            .disabled(selected.isEmpty)
                        GhostButton(title: "Rescan", icon: "arrow.clockwise") { Task { await store.scanDuplicates(); autoSelect() } }
                        PillButton(title: "Move to Trash", icon: "trash", tint: Theme.pressureRed) { if !chosen.isEmpty { confirm = true } }
                            .opacity(chosen.isEmpty ? 0.5 : 1)
                    }
                }
            }
        }
        .confirmationDialog("Move \(chosen.count) duplicate\(chosen.count == 1 ? "" : "s") to the Trash?", isPresented: $confirm, titleVisibility: .visible) {
            Button("Move to Trash", role: .destructive) {
                let freed = store.trash(chosen); selected = []
                state.notify("Moved \(Format.bytes(freed)) of duplicates to the Trash", .success); state.refreshVolume()
            }
            Button("Cancel", role: .cancel) {}
        }
    }

    private func autoSelect() {
        selected = Set(store.duplicates.flatMap { g in g.files.filter { $0.id != g.keep }.map(\.id) })
    }

    /// Never let every copy in a set be selected.
    private func toggle(_ f: UserFile, in g: DuplicateGroup) {
        if selected.contains(f.id) { selected.remove(f.id); return }
        let others = g.files.filter { $0.id != f.id }
        if others.allSatisfy({ selected.contains($0.id) }) {
            state.notify("At least one copy has to stay.", .info); return
        }
        selected.insert(f.id)
    }
}

private struct DownloadsPane: View {
    @EnvironmentObject var state: AppState
    @ObservedObject var store: ClutterStore
    @State private var selected: Set<String> = []
    @State private var confirm = false

    private var chosen: [UserFile] { store.downloads.filter { selected.contains($0.id) } }

    var body: some View {
        Group {
            if store.isScanningDownloads {
                ScanningView(tint: Theme.downloadsColor, title: "Reading Downloads…", status: "")
            } else if !store.downloadsScanned {
                ModuleIntro(icon: "arrow.down.circle.fill", tint: Theme.downloadsColor, title: "Downloads",
                            message: "Installers, archives and one-off files tend to pile up here. Clear out what you no longer need.",
                            footnote: "Files are moved to the Trash.") { Task { await store.scanDownloads() } }
            } else {
                VStack(spacing: 0) {
                    ScrollView {
                        LazyVStack(spacing: 2) {
                            ForEach(store.downloads) { f in
                                HoverRow { FileLine(file: f, selected: selected.contains(f.id), showAge: true) {
                                    if selected.contains(f.id) { selected.remove(f.id) } else { selected.insert(f.id) }
                                } }
                            }
                        }
                        .padding(12)
                    }
                    ModuleBottomBar {
                        Text("\(chosen.count) selected · \(Format.bytes(chosen.reduce(0) { $0 + $1.sizeBytes }))").font(.system(size: 14, weight: .semibold))
                    } trailing: {
                        GhostButton(title: "Select Installers", icon: "shippingbox") {
                            selected = Set(store.downloads.filter { [.images, .archives].contains(FileKind.of($0.url)) }.map(\.id))
                        }
                        SelectAllButton(allSelected: !store.downloads.isEmpty && selected.count == store.downloads.count,
                                        isEmpty: store.downloads.isEmpty) { on in
                            selected = on ? Set(store.downloads.map(\.id)) : []
                        }
                        GhostButton(title: "Rescan", icon: "arrow.clockwise") { selected = []; Task { await store.scanDownloads() } }
                        PillButton(title: "Move to Trash", icon: "trash", tint: Theme.pressureRed) { if !chosen.isEmpty { confirm = true } }
                            .opacity(chosen.isEmpty ? 0.5 : 1)
                    }
                }
            }
        }
        .confirmationDialog("Move \(chosen.count) item\(chosen.count == 1 ? "" : "s") to the Trash?", isPresented: $confirm, titleVisibility: .visible) {
            Button("Move to Trash", role: .destructive) {
                let freed = store.trash(chosen); selected = []
                state.notify("Moved \(Format.bytes(freed)) to the Trash", .success); state.refreshVolume()
            }
            Button("Cancel", role: .cancel) {}
        }
    }
}

// MARK: - Shredder

struct ShredderView: View {
    @EnvironmentObject var state: AppState
    @State private var files: [URL] = []
    @State private var sizes: [URL: Int64] = [:]
    @State private var targeted = false
    @State private var confirm = false
    @State private var working = false
    @State private var status = ""

    private var total: Int64 { files.reduce(0) { $0 + (sizes[$1] ?? 0) } }

    var body: some View {
        VStack(spacing: 0) {
            if files.isEmpty {
                dropZone.padding(28)
            } else {
                ScrollView {
                    LazyVStack(spacing: 2) {
                        ForEach(files, id: \.self) { url in
                            HoverRow {
                                HStack(spacing: 11) {
                                    FileIcon(path: url.path, size: 30)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(url.lastPathComponent).font(.system(size: 13, weight: .medium)).lineLimit(1)
                                        Text(url.deletingLastPathComponent().path.replacingOccurrences(of: FileOps.home.path, with: "~"))
                                            .font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                                    }
                                    Spacer()
                                    Text(sizes[url].map(Format.bytes) ?? "…").font(.system(size: 12.5, weight: .medium)).monospacedDigit().foregroundStyle(.secondary)
                                    IconButton(icon: "xmark", help: "Remove from list") { files.removeAll { $0 == url } }
                                }
                            }
                        }
                    }
                    .padding(12)
                }
                .onDrop(of: [.fileURL], isTargeted: $targeted, perform: drop)
            }
            ModuleBottomBar {
                VStack(alignment: .leading, spacing: 2) {
                    Text(files.isEmpty ? "No files added" : "\(files.count) item\(files.count == 1 ? "" : "s") · \(Format.bytes(total))")
                        .font(.system(size: 14, weight: .semibold))
                    Text(working ? status : "Overwritten with random data, then deleted. This can't be undone.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            } trailing: {
                GhostButton(title: "Add Files…", icon: "plus") { pick() }
                if !files.isEmpty { GhostButton(title: "Clear") { files = [] } }
                PillButton(title: working ? "Shredding…" : "Shred", icon: "scissors", tint: Theme.trashColor) {
                    if !files.isEmpty && !working { confirm = true }
                }
                .opacity(files.isEmpty ? 0.5 : 1)
            }
        }
        .confirmationDialog("Permanently erase \(files.count) item\(files.count == 1 ? "" : "s")?", isPresented: $confirm, titleVisibility: .visible) {
            Button("Shred", role: .destructive) { shred() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("They won't go to the Trash and can't be recovered. On SSDs, macOS may keep old copies of blocks out of reach of any app; FileVault keeps those encrypted.")
        }
    }

    private var dropZone: some View {
        VStack(spacing: 16) {
            ZStack {
                Rectangle().fill(Theme.trashColor.opacity(targeted ? 0.3 : 0.14)).frame(width: 130, height: 130)
                Image(systemName: "scissors").font(.system(size: 46, weight: .semibold)).foregroundStyle(Theme.trashColor)
            }
            Headline(text: "Drop files or folders", accent: "here", size: 22, alignment: .center)
            Text("Erase sensitive files so ordinary recovery tools can't bring them back.")
                .foregroundStyle(.secondary)
            PillButton(title: "Choose Files…", icon: "folder", tint: Theme.trashColor) { pick() }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Rectangle()
            .strokeBorder(style: StrokeStyle(lineWidth: 2, dash: [8, 6]))
            .foregroundStyle(targeted ? Theme.trashColor : Theme.lineStrong))
        .onDrop(of: [.fileURL], isTargeted: $targeted, perform: drop)
    }

    private func drop(_ providers: [NSItemProvider]) -> Bool {
        for p in providers {
            _ = p.loadObject(ofClass: URL.self) { url, _ in
                if let url { Task { @MainActor in add([url]) } }
            }
        }
        return true
    }

    private func pick() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = true
        panel.prompt = "Add"
        if panel.runModal() == .OK { add(panel.urls) }
    }

    private func add(_ urls: [URL]) {
        for url in urls {
            if FileOps.isProtected(url) {
                state.notify("\(url.lastPathComponent) is a system or top-level folder and can't be shredded.", .warning)
                continue
            }
            if !files.contains(url) { files.append(url) }
            Task.detached { let s = FileOps.size(url); await MainActor.run { sizes[url] = s } }
        }
    }

    private func shred() {
        working = true
        let targets = files
        Task.detached {
            let r = Shredder.shred(targets) { s in Task { @MainActor in status = "Shredding \(s)…" } }
            await MainActor.run {
                working = false
                status = ""
                files.removeAll { !FileOps.exists($0) }
                if r.failed.isEmpty {
                    state.notify("Shredded \(r.removed) item\(r.removed == 1 ? "" : "s") (\(Format.bytes(r.freed)))", .success)
                } else {
                    state.notify("Shredded \(r.removed); couldn't erase \(r.failed.joined(separator: ", "))", .warning)
                }
                state.refreshVolume()
            }
        }
    }
}
