import SwiftUI
import UniformTypeIdentifiers

@MainActor @Observable
final class Library {
    var games: [Game] = []
    var selection: String?
    var busy = false
    var error: String?
    let controls = Controls()

    var selected: Game? { games.first { $0.id == selection } }

    func reload() {
        do {
            games = try Core.call("list")
            if selected == nil { selection = games.first?.id }
        } catch { self.error = error.localizedDescription }
    }

    func choose() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [UTType(filenameExtension: "ipa") ?? .archive]
        panel.message = "Choose a trusted, unencrypted iOS device build. OpenIPA adapts and signs a local copy."
        if panel.runModal() == .OK, let url = panel.url { add(url) }
    }

    func add(_ url: URL) {
        guard !busy else { return }
        busy = true
        Task {
            defer { busy = false }
            do {
                let game: Game = try await Task.detached(priority: .userInitiated) {
                    try Core.call("import", url.path) as Game
                }.value
                reload()
                selection = game.id
            } catch { self.error = error.localizedDescription }
        }
    }

    func launch(_ game: Game, profile: Profile) {
        if profile.enabled && !AXIsProcessTrusted() {
            let options = ["AXTrustedCheckOptionPrompt": true] as CFDictionary
            _ = AXIsProcessTrustedWithOptions(options)
            error = "Mapped controls need Accessibility in System Settings → Privacy & Security. Enable OpenIPA and relaunch it, or turn off mapping for native input."
            return
        }
        Task {
            do {
                let app = try await NSWorkspace.shared.openApplication(at: game.url, configuration: .init())
                guard app.bundleURL?.resolvingSymlinksInPath().path == game.url.resolvingSymlinksInPath().path else {
                    error = "macOS opened a different copy. Quit it and launch this one again."
                    return
                }
                controls.start(app, profile: profile)
            } catch { self.error = error.localizedDescription }
        }
    }

    func remove(_ game: Game) {
        do {
            try FileManager.default.trashItem(at: game.url.deletingLastPathComponent(), resultingItemURL: nil)
            reload()
        } catch { self.error = error.localizedDescription }
    }
}
