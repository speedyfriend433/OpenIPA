import SwiftUI

struct GameView: View {
    let game: Game
    let library: Library
    @ViewState private var profile: Profile
    @ViewState private var confirmRemoval = false

    init(game: Game, library: Library) {
        self.game = game
        self.library = library
        _profile = State(initialValue: Profile.load(game.id))
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                HStack(spacing: 16) {
                    Image(nsImage: NSWorkspace.shared.icon(forFile: game.path))
                        .resizable().frame(width: 72, height: 72).accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 5) {
                        Text(game.name).font(.largeTitle.bold()).lineLimit(2)
                        Text(game.id).foregroundStyle(.secondary).textSelection(.enabled)
                        Text("Compatibility revision \(game.layout)").font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    if library.preparing || library.diagnosing { ProgressView().controlSize(.small) }
                    Button(library.diagnosing ? "Testing…" : (library.preparing ? "Preparing…" : "Play"), systemImage: "play.fill") { library.launch(game, profile: profile) }
                        .buttonStyle(.borderedProminent).controlSize(.large)
                        .keyboardShortcut(.return, modifiers: [])
                        .disabled(library.preparing || library.diagnosing)
                    Menu("Options", systemImage: "ellipsis.circle") {
                        Button("Run Diagnostics", systemImage: "stethoscope") { library.diagnose(game) }
                        Button("Show in Finder", systemImage: "folder") {
                            NSWorkspace.shared.activateFileViewerSelecting([game.url])
                        }
                        Button("Move to Trash…", systemImage: "trash", role: .destructive) { confirmRemoval = true }
                    }.disabled(library.preparing || library.diagnosing).labelStyle(.iconOnly).menuStyle(.borderlessButton).fixedSize()
                }
                if game.needsUpdate {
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
                if profile.enabled {
                    LayoutEditor(profile: $profile)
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
        .alert("Move \(game.name) to Trash?", isPresented: $confirmRemoval) {
            Button("Cancel", role: .cancel) {}
            Button("Move to Trash", role: .destructive) { library.remove(game) }
        } message: {
            Text("This removes the imported copy. Your original IPA and control layout are kept.")
        }
    }
}
