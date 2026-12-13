import SwiftUI
import UniformTypeIdentifiers

@MainActor @Observable
final class Library {
    var games: [Game] = []
    var selection: String?
    private let root: URL
    private(set) var installing: String?
    private(set) var preparing = false
    var busy: Bool { installing != nil }
    private var pending = [URL]()

    init(root: URL = Core.root) { self.root = root }

    var error: String?
    var diagnostic: String?
    private(set) var diagnosing = false
    let controls = Controls()

    var selected: Game? { games.first { $0.id == selection } }

    func reload() {
        do {
            games = try Core.call("list", root: root)
            if selected == nil { selection = games.first?.id }
        } catch { self.error = error.localizedDescription }
    }

    func choose() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.allowedContentTypes = [UTType(filenameExtension: "ipa") ?? .archive]
        panel.message = "Choose a trusted, unencrypted iOS device build. OpenIPA adapts and signs a local copy."
        if panel.runModal() == .OK { enqueue(panel.urls) }
    }

    // Finder and the file picker share one queue. A second drop during a
    // large import is appended, and one failed file never cancels the batch.
    @discardableResult
    func enqueue(_ urls: [URL]) -> Bool {
        let ipas = urls.filter { $0.isFileURL && $0.pathExtension.lowercased() == "ipa" }
        guard !ipas.isEmpty else {
            error = "Choose one or more .ipa files from Finder."
            return false
        }
        pending.append(contentsOf: ipas)
        guard !busy else { return true }
        installing = ipas[0].lastPathComponent
        Task { await drain() }
        return true
    }

    private func drain() async {
        var failures = [String]()
        while !pending.isEmpty {
            let url = pending.removeFirst()
            installing = url.lastPathComponent
            do {
                let game: Game = try await Task.detached(priority: .userInitiated) { [root] in
                    let granted = url.startAccessingSecurityScopedResource()
                    defer { if granted { url.stopAccessingSecurityScopedResource() } }
                    return try Core.call("import", url.path, root: root) as Game
                }.value
                reload()
                selection = game.id
            } catch { failures.append("\(url.lastPathComponent) — \(error.localizedDescription)") }
        }
        installing = nil
        if !failures.isEmpty { error = failures.joined(separator: "\n\n") }
    }

    func update(_ game: Game) {
        prepare(game, launchWith: nil)
    }

    func launch(_ game: Game, profile: Profile) {
        if profile.enabled && !AXIsProcessTrusted() {
            let options = ["AXTrustedCheckOptionPrompt": true] as CFDictionary
            _ = AXIsProcessTrustedWithOptions(options)
            error = "Mapped controls need Accessibility in System Settings → Privacy & Security. Enable OpenIPA and relaunch it, or turn off mapping for native input."
            return
        }
        prepare(game, launchWith: profile)
    }

    private func prepare(_ game: Game, launchWith profile: Profile?) {
        guard !preparing && !diagnosing else { return }
        if game.needsUpdate && !NSRunningApplication.runningApplications(withBundleIdentifier: "org.openipa.guest." + game.id).isEmpty {
            error = "Quit \(game.name) before applying its compatibility update."
            return
        }
        preparing = true
        Task {
            defer { preparing = false }
            do {
                let ready: Game = try await Task.detached(priority: .userInitiated) { [root] in
                    try Core.call("prepare", game.id, root: root) as Game
                }.value
                if let index = games.firstIndex(where: { $0.id == ready.id }) {
                    games[index] = ready
                }
                guard let profile else { return }
                let app = try await NSWorkspace.shared.openApplication(at: ready.url, configuration: .init())
                guard app.bundleURL?.resolvingSymlinksInPath().path == game.url.resolvingSymlinksInPath().path else {
                    error = "macOS opened a different copy. Quit it and launch this one again."
                    return
                }
                controls.start(app, profile: profile)
                Task {
                    try? await Task.sleep(for: .seconds(4))
                    if app.isTerminated && !diagnosing && error == nil {
                        error = "\(game.name) closed shortly after launch. For the exit status and startup messages, choose Run Diagnostics in its options menu."
                    }
                }
            } catch { self.error = error.localizedDescription }
        }
    }

    func diagnose(_ game: Game) {
        guard !preparing && !diagnosing else { return }
        guard NSRunningApplication.runningApplications(withBundleIdentifier: "org.openipa.guest." + game.id).isEmpty else {
            error = "Quit \(game.name) before testing its startup."
            return
        }
        diagnosing = true
        Task {
            defer { diagnosing = false; reload() }
            do {
                diagnostic = try await Task.detached(priority: .userInitiated) { [root] in
                    try Core.call("diagnose", game.id, root: root) as String
                }.value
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
