import SwiftUI

struct LibraryView: View {
    @Bindable var library: Library
    @ViewState private var showReport = false
    @ViewState private var playCoverGame: Game?
    @ViewState private var showLaunch = false
    @ViewState private var launchAfterReport = false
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
                                Text(game.linked == nil ? game.version : "Signed · " + game.version).font(.caption).foregroundStyle(.secondary)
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
                VStack(spacing: 8) {
                    Button("Import IPA…", systemImage: "plus.circle", action: library.choose)
                        .controlSize(.large)
                    Button("Link Signed Build…", systemImage: "link", action: library.chooseBuild)
                }.disabled(library.busy || library.preparing).padding()
            }
        } detail: {
            if let file = library.installing {
                ProgressView(file.lowercased().hasSuffix(".app") ? "Checking \(file)…" : "Installing \(file)…").padding()
            } else if let game = library.selected {
                GameView(game: game, library: library) {
                    playCoverGame = game
                    showLaunch = true
                }.id(game.id)
            } else {
                ContentUnavailableView {
                    Label("Your iOS library", systemImage: "square.stack.3d.up.fill")
                        .symbolRenderingMode(.hierarchical).foregroundStyle(.teal)
                } description: {
                    Text("Drop a trusted, unencrypted IPA or link your signed Mac Catalyst app.")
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
                        Label("Drop to install IPAs or link signed apps", systemImage: "square.and.arrow.down.fill")
                            .font(.title.bold()).foregroundStyle(.primary)
                    }
                    .padding(14).allowsHitTesting(false)
            }
        }
        .safeAreaInset(edge: .bottom) {
            if let status = library.launchStatus {
                HStack {
                    ProgressView().controlSize(.small)
                    Text(status)
                    Spacer()
                    Button("Stop Waiting") { library.cancelWait() }
                }.padding().background(.bar)
            }
        }
        .alert("Launch \(playCoverGame?.name ?? "game") using PlayCover?", isPresented: $showLaunch,
               presenting: playCoverGame) { game in
            Button("Open PlayCover") {
                library.launch(game, profile: Profile.load(game.id), choice: .playCoverOnce)
            }
            if !library.prefersPlayCover(game) {
                Button("Open & Remember") {
                    library.launch(game, profile: Profile.load(game.id), choice: .rememberPlayCover)
                }
            }
            Button("Cancel", role: .cancel) {}
        } message: { game in
            Text("Start \(game.name) inside PlayCover to use its setup and saves. OpenIPA will wait for the game and apply your control layout if enabled. Choose Open & Remember to use PlayCover for future launches.")
        }
        .onChange(of: library.diagnostic) { showReport = library.diagnostic != nil }
        .sheet(isPresented: $showReport, onDismiss: {
            library.diagnostic = nil
            if launchAfterReport {
                launchAfterReport = false
                showLaunch = true
            }
        }) {
            VStack(alignment: .leading, spacing: 16) {
                if library.inspecting {
                    Label("Bundled libraries", systemImage: "shippingbox").font(.title2.bold())
                    Text("This compares linked names with files in the app. A present library may still fail to load at runtime.").foregroundStyle(.secondary)
                } else {
                    Label("Startup diagnostics · OpenIPA copy", systemImage: "stethoscope").font(.title2.bold())
                    Text("This test only launches the OpenIPA installation, even if Play uses PlayCover. Review the output for personal data before sharing.").foregroundStyle(.secondary)
                }
                ScrollView {
                    Text(library.diagnostic ?? "").font(.body.monospaced()).textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding().background(.quaternary, in: .rect(cornerRadius: 12))
                HStack {
                    Button("Copy Report", systemImage: "doc.on.doc") {
                        guard let report = library.diagnostic else { return }
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(report, forType: .string)
                    }
                    Spacer()
                    if let game = library.diagnosticGame {
                        Button("Open in PlayCover…") {
                            playCoverGame = game
                            launchAfterReport = true
                            showReport = false
                        }
                    }
                    Button("Done") { showReport = false }.keyboardShortcut(.defaultAction)
                }
            }.padding(24).frame(width: 580, height: 390)
        }
        .onChange(of: library.error) { notice = library.error != nil }
        .alert("OpenIPA", isPresented: $notice) {
            Button("OK") { library.error = nil }
        } message: { Text(library.error ?? "") }
    }
}
