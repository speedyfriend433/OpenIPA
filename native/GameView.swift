import SwiftUI

struct GameView: View {
    let game: Game
    let library: Library
    let requestPlayCover: () -> Void
    @ViewState private var profile: Profile
    @ViewState private var confirmIdentifier = false
    @ViewState private var confirmDirectLaunch = false
    @ViewState private var confirmRemoval = false
    @ViewState private var confirmExport = false

    init(game: Game, library: Library, requestPlayCover: @escaping () -> Void) {
        self.game = game
        self.library = library
        self.requestPlayCover = requestPlayCover
        _profile = State(initialValue: Profile.load(game.id))
    }

    private var playTitle: String {
        if library.diagnosing { return "Testing…" }
        if library.launchStatus != nil { return "Waiting…" }
        if library.preparing { return "Preparing…" }
        return library.prefersPlayCover(game) ? "Play via PlayCover" : "Play"
    }

    var body: some View {
        let external = library.prefersPlayCover(game)
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                HStack(spacing: 16) {
                    Image(nsImage: NSWorkspace.shared.icon(forFile: game.path))
                        .resizable().frame(width: 72, height: 72).accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 5) {
                        Text(game.name).font(.largeTitle.bold()).lineLimit(2)
                        Text(external ? game.id : game.bundleIdentifier).foregroundStyle(.secondary).textSelection(.enabled)
                        Text(game.linked.map { "Signed Catalyst build · Team \($0.team)" } ?? (external ? "PlayCover copy · Separate saves" : "OpenIPA copy · Compatibility revision \(game.layout)"))
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    if library.preparing || library.diagnosing { ProgressView().controlSize(.small) }
                    Button(playTitle, systemImage: "play.fill") { library.launch(game, profile: profile) }
                        .buttonStyle(.borderedProminent).controlSize(.large)
                        .accessibilityIdentifier("openipa.play")
                        .keyboardShortcut(.return, modifiers: [])
                        .disabled(library.preparing || library.diagnosing)
                    Menu("Options", systemImage: "ellipsis.circle") {
                        if game.linked == nil {
                            Button("Open in PlayCover…", systemImage: "arrow.up.forward.app", action: requestPlayCover)
                            Button("Launch PlayCover Copy Directly…", systemImage: "play") {
                                confirmDirectLaunch = true
                            }
                            if external {
                                Button("Use OpenIPA Copy for Play", systemImage: "arrow.uturn.backward") {
                                    library.useOpenIPA(game)
                                }
                            }
                            Divider()
                            Text("OpenIPA copy")
                            if game.supportsSuffix {
                                Button(game.usesSuffix ? "Use Legacy Identifier Prefix…" : "Use Identifier Suffix…", systemImage: "tag") {
                                    confirmIdentifier = true
                                }
                            }
                            Button("Inspect Libraries", systemImage: "shippingbox") { library.inspect(game) }
                            Button("Diagnose OpenIPA Copy", systemImage: "stethoscope") { library.diagnose(game) }
                            Button("Export Signing Project…", systemImage: "hammer") { confirmExport = true }
                                .disabled(game.needsUpdate || library.busy)
                        }
                        Button("Show in Finder", systemImage: "folder") {
                            NSWorkspace.shared.activateFileViewerSelecting([game.url])
                        }
                        if game.linked != nil {
                            Button("Remove Link", systemImage: "link.badge.minus") { library.remove(game) }
                        } else {
                            Button("Move OpenIPA Copy to Trash…", systemImage: "trash", role: .destructive) { confirmRemoval = true }
                        }
                    }.disabled(library.preparing || library.diagnosing).labelStyle(.iconOnly).menuStyle(.borderlessButton).fixedSize()
                }
                if game.needsUpdate && !external {
                    HStack {
                        Label("A compatibility update will apply when you press Play.", systemImage: "arrow.triangle.2.circlepath")
                        Spacer()
                        Button("Update Now") { library.update(game) }
                            .disabled(library.preparing || library.diagnosing)
                    }
                    .padding(14).background(.teal.opacity(0.1), in: .rect(cornerRadius: 12))
                }
                Divider()
                Toggle(isOn: $profile.enabled) {
                    Label("Map controls", systemImage: "gamecontroller").font(.title2.bold())
                }.toggleStyle(.switch)
                    .disabled(library.launchStatus != nil)
                    .accessibilityIdentifier("openipa.mapping")
                if profile.enabled {
                    LayoutEditor(profile: $profile).disabled(library.launchStatus != nil)
                } else {
                    VStack(alignment: .leading, spacing: 14) {
                        Label("Mouse clicks and drags go directly to the app.", systemImage: "computermouse")
                        Label("Keyboard and controller input depend on the game.", systemImage: "keyboard")
                        Label("Enable mapping to turn keys and buttons into taps or stick movement.", systemImage: "hand.tap")
                    }
                    .padding(20).frame(maxWidth: .infinity, alignment: .leading)
                    .background(.quaternary, in: .rect(cornerRadius: 16))
                }
            }.padding(28)
        }
        .onChange(of: profile.enabled) { if !profile.enabled { library.controls.stop() } }
        .onChange(of: try? JSONEncoder().encode(profile)) { profile.save(game.id) }
        .alert("Launch the PlayCover copy directly?", isPresented: $confirmDirectLaunch) {
            Button("Cancel", role: .cancel) {}
            Button("Launch Directly") { library.launch(game, profile: profile, choice: .directCopy) }
        } message: {
            Text("This asks macOS to open \(game.name) without PlayCover’s startup steps. If it fails, choose Open in PlayCover… and start the game there.")
        }
        .alert(game.usesSuffix ? "Use the legacy identifier prefix?" : "Use an identifier suffix?", isPresented: $confirmIdentifier) {
            Button("Cancel", role: .cancel) {}
            Button("Apply") { library.changeIdentifier(game) }
        } message: {
            Text("OpenIPA will sign this copy as \(game.usesSuffix ? "org.openipa.guest." + game.id : game.id + ".openipa.guest"). Saves and preferences may be separate. Switch back here to use the previous container. Your controls stay the same.")
        }
        .alert("Export a signing project for \(game.name)?", isPresented: $confirmExport) {
            Button("Cancel", role: .cancel) {}
            Button("Export") { library.exportProject(game) }
        } message: {
            Text("Only sign builds and embedded libraries you trust and have permission to sign. OpenIPA will reveal a new Xcode project in Finder. Its app ID, saves and Keychain group are separate. Your installed copy stays unchanged.")
        }
        .alert("Move \(game.name) to Trash?", isPresented: $confirmRemoval) {
            Button("Cancel", role: .cancel) {}
            Button("Move to Trash", role: .destructive) { library.remove(game) }
        } message: {
            Text("This removes the imported copy. Your original IPA and control layout are kept.")
        }
    }
}
