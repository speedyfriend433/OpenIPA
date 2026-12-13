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

    func launch(_ game: Game, profile: Profile) {
        if profile.enabled && !AXIsProcessTrusted() {
            let options = ["AXTrustedCheckOptionPrompt": true] as CFDictionary
            _ = AXIsProcessTrustedWithOptions(options)
            error = "Mapped controls need Accessibility in System Settings → Privacy & Security. Enable OpenIPA and relaunch it, or turn off mapping for native input."
            return
        }
        prepare(game, launchWith: profile)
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
                let config = NSWorkspace.OpenConfiguration()
                // Ask for the selected path explicitly when an unrelated copy
                // with this bundle identifier is already running.
                let running = NSRunningApplication.runningApplications(withBundleIdentifier: ready.bundleIdentifier)
                config.createsNewApplicationInstance = !running.isEmpty && !running.contains {
                    Self.matches(ready.url, bundle: $0.bundleURL, executable: $0.executableURL)
                }
                let app = try await NSWorkspace.shared.openApplication(at: ready.url, configuration: config)
                for _ in 0..<20 where !app.isTerminated && app.bundleURL == nil && app.executableURL == nil {
                    try await Task.sleep(for: .milliseconds(50))
                }
                guard !app.isTerminated else {
                    error = "\(game.name) exited during startup. Choose Run Diagnostics in the options menu to check the exit status."
                    return
                }
                guard Self.matches(ready.url, bundle: app.bundleURL, executable: app.executableURL) else {
                    if let actual = app.bundleURL {
                        error = "macOS opened another copy at \(actual.path). Quit that copy and try again."
                    } else {
                        error = "macOS did not confirm the path for \(game.name). Mapped controls remain off. Try Run Diagnostics."
                    }
                    return
                }
                controls.start(app, profile: profile)
                Task {
                    try? await Task.sleep(for: .seconds(8))
                    if app.isTerminated && !diagnosing && error == nil {
                        error = "\(game.name) closed shortly after launch. For the exit status and startup messages, choose Run Diagnostics in its options menu."
                    }
                }
            } catch { self.error = error.localizedDescription }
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
