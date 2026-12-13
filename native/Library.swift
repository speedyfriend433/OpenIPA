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
    private(set) var inspecting = false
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

    func changeIdentifier(_ game: Game) {
        prepare(game, launchWith: nil, changeID: true)
    }

    func launch(_ game: Game, profile: Profile, playCoverCopy: Bool = false) {
        guard !preparing && !diagnosing else { return }
        if profile.enabled && !AXIsProcessTrusted() {
            let options = ["AXTrustedCheckOptionPrompt": true] as CFDictionary
            _ = AXIsProcessTrustedWithOptions(options)
            error = "Mapped controls need Accessibility in System Settings → Privacy & Security. Enable OpenIPA and relaunch it, or turn off mapping for native input."
            return
        }
        guard playCoverCopy else {
            prepare(game, launchWith: profile)
            return
        }
        // Keep external URLs out of games, prepare(), diagnostics and removal.
        preparing = true
        Task {
            defer { preparing = false }
            do {
                let path = try await Task.detached(priority: .userInitiated) { [root] in
                    try Core.call("playcover-path", game.id, root: root) as String
                }.value
                try await open(URL(filePath: path, directoryHint: .isDirectory),
                               identifier: game.id, name: game.name, profile: profile, external: true)
            } catch { self.error = error.localizedDescription }
        }
    }

    private func prepare(_ game: Game, launchWith profile: Profile?, changeID: Bool = false) {
        guard !preparing && !diagnosing else { return }
        if (changeID || game.needsUpdate) && !NSRunningApplication.runningApplications(withBundleIdentifier: game.bundleIdentifier).isEmpty {
            error = "Quit \(game.name) before changing its compatibility settings."
            return
        }
        preparing = true
        Task {
            defer { preparing = false }
            do {
                let action = changeID ? (game.usesSuffix ? "prefix-id" : "suffix-id") : "prepare"
                let ready: Game = try await Task.detached(priority: .userInitiated) { [root] in
                    try Core.call(action, game.id, root: root) as Game
                }.value
                if let index = games.firstIndex(where: { $0.id == ready.id }) {
                    games[index] = ready
                }
                guard let profile else { return }
                try await open(ready.url, identifier: ready.bundleIdentifier, name: ready.name,
                               profile: profile, external: false)
            } catch { self.error = error.localizedDescription }
        }
    }

    private func open(_ url: URL, identifier: String, name: String,
                      profile: Profile, external: Bool) async throws {
        let failure = external
            ? "The PlayCover copy of \(name) closed shortly after launch. Check that it opens in PlayCover."
            : "\(name) closed shortly after launch. Choose Run Diagnostics in the options menu to check the exit status."
        let config = NSWorkspace.OpenConfiguration()
        // Ask for the selected path explicitly when an unrelated copy
        // with this bundle identifier is already running.
        let running = NSRunningApplication.runningApplications(withBundleIdentifier: identifier)
        config.createsNewApplicationInstance = !running.isEmpty && !running.contains {
            Self.matches(url, bundle: $0.bundleURL, executable: $0.executableURL)
        }
        let app = try await NSWorkspace.shared.openApplication(at: url, configuration: config)
        for _ in 0..<20 {
            if app.isTerminated || (app.bundleIdentifier != nil && (app.bundleURL != nil || app.executableURL != nil)) {
                break
            }
            try await Task.sleep(for: .milliseconds(50))
        }
        guard !app.isTerminated else {
            error = failure
            return
        }
        guard Self.matches(url, bundle: app.bundleURL, executable: app.executableURL),
              app.bundleIdentifier == identifier else {
            if let actual = app.bundleURL, !Self.matches(url, bundle: actual, executable: nil) {
                error = "macOS opened another copy at \(actual.path). Quit that copy and try again."
            } else {
                error = "macOS could not confirm the path and identifier for \(name). Mapped controls remain off."
            }
            return
        }
        controls.start(app, profile: profile)
        Task {
            try? await Task.sleep(for: .seconds(8))
            if app.isTerminated && !diagnosing && error == nil {
                error = failure
            }
        }
    }

    static func matches(_ expected: URL, bundle: URL?, executable: URL?) -> Bool {
        let target = expected.resolvingSymlinksInPath().standardizedFileURL.path
        if let bundle { return bundle.resolvingSymlinksInPath().standardizedFileURL.path == target }
        return executable?.resolvingSymlinksInPath().deletingLastPathComponent().standardizedFileURL.path == target
    }

    func inspect(_ game: Game) {
        guard !preparing && !diagnosing else { return }
        inspecting = true
        diagnosing = true
        Task {
            defer { diagnosing = false }
            do {
                diagnostic = try await Task.detached(priority: .userInitiated) { [root] in
                    try Core.call("libraries", game.id, root: root) as String
                }.value
            } catch { self.error = error.localizedDescription }
        }
    }

    func diagnose(_ game: Game) {
        guard !preparing && !diagnosing else { return }
        guard NSRunningApplication.runningApplications(withBundleIdentifier: game.bundleIdentifier).isEmpty else {
            error = "Quit \(game.name) before testing its startup."
            return
        }
        inspecting = false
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
