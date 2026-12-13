import SwiftUI

struct LibraryView: View {
    @Bindable var library: Library
    @ViewState private var hovering = false
    @ViewState private var notice = false
    @ViewState private var search = ""

    var body: some View {
        NavigationSplitView {
            List(selection: $library.selection) {
                Section("Library") {
                    ForEach(library.games.filter { search.isEmpty || $0.name.localizedStandardContains(search) }) { game in
                        HStack(spacing: 10) {
                            Image(nsImage: NSWorkspace.shared.icon(forFile: game.path))
                                .resizable().frame(width: 34, height: 34).accessibilityHidden(true)
                            VStack(alignment: .leading) {
                                Text(game.name).font(.headline).lineLimit(1)
                                Text(game.version).font(.caption).foregroundStyle(.secondary)
                            }
                        }
                        .padding(.vertical, 3)
                        .tag(game.id)
                    }
                }
            }
            .searchable(text: $search, prompt: "Search apps")
            .navigationSplitViewColumnWidth(min: 190, ideal: 224, max: 320)
            .safeAreaInset(edge: .bottom) {
                Button("Import IPA…", systemImage: "plus.circle", action: library.choose)
                    .disabled(library.busy).controlSize(.large).padding()
            }
        } detail: {
            if let file = library.installing {
                ProgressView("Installing \(file)…").padding()
            } else if let game = library.selected {
                GameView(game: game, library: library).id(game.id)
            } else {
                ContentUnavailableView {
                    Label("Your iOS library", systemImage: "square.stack.3d.up.fill")
                        .symbolRenderingMode(.hierarchical).foregroundStyle(.teal)
                } description: {
                    Text("Drop trusted, unencrypted .ipa files here from Finder to install them.")
                        .frame(maxWidth: 330)
                } actions: {
                    if let demo = Bundle.main.url(forResource: "Orbit", withExtension: "ipa") {
                        Button("Try Orbit", systemImage: "star.fill") { library.enqueue([demo]) }
                            .controlSize(.large)
                    }
                    Button("Import IPA…", action: library.choose)
                        .buttonStyle(.borderedProminent).controlSize(.large)
                }
            }
        }
        .contentShape(.rect)
        .dropDestination(for: URL.self, action: { urls, _ in
            guard library.enqueue(urls) else { return false }
            search = ""
            return true
        }, isTargeted: { hovering = $0 })
        .overlay {
            if hovering {
                RoundedRectangle(cornerRadius: 18)
                    .fill(.regularMaterial)
                    .strokeBorder(.teal, style: StrokeStyle(lineWidth: 3, dash: [10, 6]))
                    .overlay {
                        Label("Drop to install IPAs", systemImage: "square.and.arrow.down.fill")
                            .font(.title.bold()).foregroundStyle(.primary)
                    }
                    .padding(14).allowsHitTesting(false)
            }
        }
        .onChange(of: library.error) { notice = library.error != nil }
        .alert("OpenIPA", isPresented: $notice) {
            Button("OK") { library.error = nil }
        } message: { Text(library.error ?? "") }
    }
}
