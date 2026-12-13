import SwiftUI

struct StorageView: View {
    @EnvironmentObject var state: AppState
    @EnvironmentObject var store: AnalyzerStore

    var body: some View {
        VStack(spacing: 0) {
            Card(padding: 14) {
                if state.isScanningStorage && state.categories.isEmpty {
                    HStack { ProgressView().controlSize(.small); Text(state.scanStatus.isEmpty ? "Reading disk…" : state.scanStatus).foregroundStyle(.secondary) }
                        .frame(maxWidth: .infinity)
                } else {
                    StorageBar(volume: state.volume, categories: state.categories) { cat in
                        store.setRoot(url(for: cat.id), title: cat.name)
                    }
                }
            }
            .padding([.horizontal, .top], 16)

            .padding(.bottom, 14)

            Rectangle().fill(Theme.line).frame(height: 1)

            AnalyzerBrowser()
        }
        .onAppear { if state.categories.isEmpty { state.scanStorage() } }
    }

    private func url(for id: String) -> URL {
        let home = FileManager.default.homeDirectoryForCurrentUser
        switch id {
        case "apps": return URL(fileURLWithPath: "/Applications")
        case "documents": return home.appendingPathComponent("Documents")
        case "media": return home.appendingPathComponent("Pictures")
        case "downloads": return home.appendingPathComponent("Downloads")
        case "caches": return home.appendingPathComponent("Library/Caches")
        case "developer": return home.appendingPathComponent("Library/Developer")
        case "trash": return home.appendingPathComponent(".Trash")
        default: return URL(fileURLWithPath: "/")
        }
    }
}
