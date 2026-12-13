import SwiftUI
import UniformTypeIdentifiers

// NSWorkspace may never complete a launch request. Stop waiting without
// letting a late response start controls or change the saved launch choice.
@MainActor
enum LaunchWait {
    struct Timeout: LocalizedError {
        let message: String
        var errorDescription: String? { message }
    }

    static func run<Value: Sendable>(for limit: Duration, message: String,
                                     running: (@MainActor () -> Value?)? = nil,
                                     operation: @escaping @MainActor () async throws -> Value) async throws -> Value {
        try Task.checkCancellation()
        let (stream, continuation) = AsyncThrowingStream<Value, Error>.makeStream()
        let work = Task {
            do {
                try Task.checkCancellation()
                continuation.yield(try await operation())
                continuation.finish()
            } catch { continuation.finish(throwing: error) }
        }
        let timer = Task {
            try await Task.sleep(for: limit)
            continuation.finish(throwing: Timeout(message: message))
        }
        // Launch Services can publish a running app before it replies to openApplication.
        // This observer never issues a second open request.
        let observer = Task {
            guard let running else { return }
            while !Task.isCancelled {
                try await Task.sleep(for: .milliseconds(250))
                if let value = running() {
                    continuation.yield(value)
                    continuation.finish()
                    return
                }
            }
        }
        defer {
            work.cancel()
            timer.cancel()
            observer.cancel()
            continuation.finish()
        }
        for try await value in stream {
            try Task.checkCancellation()
            return value
        }
        throw CancellationError()
    }
}

@MainActor @Observable
final class Library {
    var games: [Game] = []
    var selection: String?
    private let root: URL
    private(set) var installing: String?
    private(set) var preparing = false
    var busy: Bool { installing != nil }
    private var pending = [URL]()

    enum LaunchChoice { case preferred, directCopy, playCoverOnce, rememberPlayCover }
    private(set) var launchStatus: String?
    private var launchTask: Task<Void, Never>?
    func cancelWait() { launchTask?.cancel() }
    private let preferences: UserDefaults
    private var playCoverIDs: Set<String>
    private static let preferenceKey = "preferredPlayCoverCopies"
    private var links: [CatalystBuild]
    private var linksKey: String { "catalystBuilds." + root.standardizedFileURL.path }

    init(root: URL = Core.root, preferences: UserDefaults = .standard) {
        self.root = root
        self.preferences = preferences
        playCoverIDs = Set(preferences.stringArray(forKey: Self.preferenceKey) ?? [])
        links = []
        if let data = preferences.data(forKey: linksKey) {
            links = (try? JSONDecoder().decode([CatalystBuild].self, from: data)) ?? []
        }
    }

    func prefersPlayCover(_ game: Game) -> Bool { playCoverIDs.contains(game.id) }

    func useOpenIPA(_ game: Game) {
        playCoverIDs.remove(game.id)
        preferences.set(playCoverIDs.sorted(), forKey: Self.preferenceKey)
    }

    var error: String?
    var diagnostic: String?
    private(set) var diagnosticGame: Game?
    private(set) var inspecting = false
    private(set) var diagnosing = false
    let controls = Controls()

    var selected: Game? { games.first { $0.id == selection } }

    func reload() {
        do {
            let managed: [Game] = try Core.call("list", root: root)
            games = (managed + links.map(Game.init(link:))).sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
            if selected == nil { selection = games.first?.id }
        } catch { self.error = error.localizedDescription }
    }

    private func saveLinks(_ builds: [CatalystBuild]) throws {
        preferences.set(try JSONEncoder().encode(builds), forKey: linksKey)
        links = builds
        reload()
    }

    func chooseBuild() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.applicationBundle]
        panel.message = "Choose your team-signed .app built for My Mac (Mac Catalyst). It stays in its current location and keeps its original signature."
        if panel.runModal() == .OK { enqueue(panel.urls) }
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
        let files = urls.filter { $0.isFileURL && ["ipa", "app"].contains($0.pathExtension.lowercased()) }
        guard !files.isEmpty else {
            error = "Choose an IPA or a signed Mac Catalyst .app from Finder."
            return false
        }
        pending.append(contentsOf: files)
        guard !busy else { return true }
        installing = files[0].lastPathComponent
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
                    if url.pathExtension.lowercased() == "app" {
                        let build: CatalystBuild = try Core.call("catalyst-build", url.path, root: root)
                        return Game(link: build)
                    }
                    return try Core.call("import", url.path, root: root) as Game
                }.value
                if let build = game.linked {
                    try saveLinks(links.filter { $0.id != build.id } + [build])
                } else { reload() }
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

    func launch(_ game: Game, profile: Profile, choice: LaunchChoice = .preferred) {
        guard !preparing && !diagnosing else { return }
        if profile.enabled && !AXIsProcessTrusted() {
            let options = ["AXTrustedCheckOptionPrompt": true] as CFDictionary
            _ = AXIsProcessTrustedWithOptions(options)
            error = "Mapped controls need Accessibility in System Settings → Privacy & Security. Enable OpenIPA and relaunch it, or turn off mapping for native input."
            return
        }
        if let build = game.linked {
            preparing = true
            launchTask = Task {
                defer { preparing = false; launchStatus = nil; launchTask = nil }
                launchStatus = "Verifying the signed build of \(game.name)…"
                do {
                    let current = try await LaunchWait.run(for: .seconds(90), message: "Checking the signed build timed out.") { [root] in
                        try await Task.detached(priority: .userInitiated) { try build.recheck(root: root) }.value
                    }
                    if current != build { try saveLinks(links.map { $0.id == build.id ? current : $0 }) }
                    try await open(game.url, identifier: game.bundleIdentifier, name: current.name,
                                   profile: profile, source: .signed)
                } catch is CancellationError { return }
                catch { self.error = error.localizedDescription }
            }
            return
        }
        guard choice != .preferred || prefersPlayCover(game) else {
            prepare(game, launchWith: profile)
            return
        }
        // Keep external URLs out of games, prepare(), diagnostics and removal.
        preparing = true
        launchTask = Task {
            defer { preparing = false; launchStatus = nil; launchTask = nil }
            do {
                if choice == .directCopy {
                    let url = try await verifiedCopy(game)
                    try await open(url, identifier: game.id, name: game.name, profile: profile, source: .playCover)
                    return
                }
                try await followPlayCover(game, profile: profile, remember: choice == .rememberPlayCover)
            } catch is CancellationError {
                return
            } catch { self.error = error.localizedDescription }
        }
    }

    private func verifiedCopy(_ game: Game) async throws -> URL {
        launchStatus = "Verifying the PlayCover copy of \(game.name)…"
        let path = try await LaunchWait.run(for: .seconds(90), message: "Signature verification for \(game.name) timed out. No controls were connected.") { [root] in
            try await Task.detached(priority: .userInitiated) {
                try Core.call("playcover-path", game.id, root: root) as String
            }.value
        }
        return URL(filePath: path, directoryHint: .isDirectory)
    }

    private func requestOpen(_ url: URL, identifier: String, target: String, config: NSWorkspace.OpenConfiguration) async throws -> NSRunningApplication {
        launchStatus = "Waiting for macOS to open \(target)…"
        let message = "macOS didn’t confirm startup for \(target) within 30 seconds. No matching, fully launched app was detected. Check for an open window before retrying."
        return try await LaunchWait.run(for: .seconds(30), message: message, running: {
            Self.runningCopy(url, identifier: identifier)
        }) {
            try await NSWorkspace.shared.openApplication(at: url, configuration: config)
        }
    }

    static func runningCopy(_ url: URL, identifier: String) -> NSRunningApplication? {
        NSRunningApplication.runningApplications(withBundleIdentifier: identifier).first {
            !$0.isTerminated && $0.isFinishedLaunching && $0.bundleIdentifier == identifier &&
            matchesExecutable(url, executable: $0.executableURL)
        }
    }

    // PlayCover creates a directory of links in ~/Applications. Its bundle URL
    // can differ from the signed installation even when the executable is identical.
    static func matchesExecutable(_ expected: URL, executable: URL?) -> Bool {
        guard let executable, let target = Bundle(url: expected)?.executableURL else { return false }
        return executable.resolvingSymlinksInPath().standardizedFileURL.path ==
            target.resolvingSymlinksInPath().standardizedFileURL.path
    }

    private func followPlayCover(_ game: Game, profile: Profile, remember: Bool) async throws {
        try Task.checkCancellation()
        let workspace = NSWorkspace.shared
        func candidates() -> [NSRunningApplication] {
            NSRunningApplication.runningApplications(withBundleIdentifier: game.id)
                .filter { !$0.isTerminated }
        }
        if candidates().isEmpty {
            guard let launcher = workspace.urlForApplication(withBundleIdentifier: "io.playcover.PlayCover") else {
                error = "PlayCover is unavailable. Open PlayCover and start \(game.name), then try again."
                return
            }
            _ = try await requestOpen(launcher, identifier: "io.playcover.PlayCover", target: "the PlayCover launcher", config: .init())
        }
        launchStatus = "Start \(game.name) inside PlayCover. OpenIPA will check the running game."
        for _ in 0..<480 {
            try Task.checkCancellation()
            let running = candidates().filter { $0.isFinishedLaunching && $0.executableURL != nil }
            if !running.isEmpty {
                // PlayCover can update the app on launch. Verify the resulting copy.
                let url = try await verifiedCopy(game)
                guard let app = running.first(where: { Self.matchesExecutable(url, executable: $0.executableURL) }) else {
                    error = "Another copy of \(game.name) is running. Quit it and start the game inside PlayCover."
                    return
                }
                guard !app.isTerminated else {
                    error = "\(game.name) closed in PlayCover before OpenIPA could connect."
                    return
                }
                if remember {
                    playCoverIDs.insert(game.id)
                    preferences.set(playCoverIDs.sorted(), forKey: Self.preferenceKey)
                }
                controls.start(app, profile: profile)
                app.activate()
                return
            }
            try await Task.sleep(for: .milliseconds(250))
        }
        error = "OpenIPA didn’t see \(game.name) running in PlayCover within two minutes. Start the game there and try again."
    }

    private func prepare(_ game: Game, launchWith profile: Profile?, changeID: Bool = false) {
        guard game.linked == nil && !preparing && !diagnosing else { return }
        if (changeID || game.needsUpdate) && !NSRunningApplication.runningApplications(withBundleIdentifier: game.bundleIdentifier).isEmpty {
            error = "Quit \(game.name) before changing its compatibility settings."
            return
        }
        preparing = true
        launchTask = Task {
            defer { preparing = false; launchStatus = nil; launchTask = nil }
            do {
                let action = changeID ? (game.usesSuffix ? "prefix-id" : "suffix-id") : "prepare"
                let ready: Game = try await Task.detached(priority: .userInitiated) { [root] in
                    try Core.call(action, game.id, root: root) as Game
                }.value
                if let index = games.firstIndex(where: { $0.id == ready.id }) {
                    games[index] = ready
                }
                guard let profile, !Task.isCancelled else { return }
                try await open(ready.url, identifier: ready.bundleIdentifier, name: ready.name,
                               profile: profile, source: .managed)
            } catch is CancellationError {
                return
            } catch { self.error = error.localizedDescription }
        }
    }

    private enum Source { case signed, managed, playCover }

    private func open(_ url: URL, identifier: String, name: String,
                      profile: Profile, source: Source) async throws {
        let target: String
        let failure: String
        switch source {
        case .managed:
            target = "the OpenIPA copy of \(name)"
            failure = "The OpenIPA copy of \(name) closed shortly after launch. Choose Diagnose OpenIPA Copy in the options menu to check the exit status."
        case .playCover:
            target = "the PlayCover copy of \(name) directly"
            failure = "The PlayCover copy of \(name) closed after a direct launch. Choose Open in PlayCover and start the game there."
        case .signed:
            target = "the signed build of \(name)"
            failure = "The signed build of \(name) closed shortly after launch. Run it from Xcode to see its diagnostics."
        }
        let external = source != .managed
        let config = NSWorkspace.OpenConfiguration()
        // Ask for the selected path explicitly when an unrelated copy
        // with this bundle identifier is already running.
        let running = NSRunningApplication.runningApplications(withBundleIdentifier: identifier)
        config.createsNewApplicationInstance = !running.isEmpty && !running.contains {
            Self.matches(url, bundle: $0.bundleURL, executable: $0.executableURL)
        }
        let app = try await requestOpen(url, identifier: identifier, target: target, config: config)
        for _ in 0..<20 {
            if app.isTerminated || (app.bundleIdentifier != nil && (app.executableURL != nil || (!external && app.bundleURL != nil))) {
                break
            }
            try await Task.sleep(for: .milliseconds(50))
        }
        guard !app.isTerminated else {
            error = failure
            return
        }
        let matchesCopy = external ? Self.matchesExecutable(url, executable: app.executableURL)
                                   : Self.matches(url, bundle: app.bundleURL, executable: app.executableURL)
        guard matchesCopy,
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

    func exportProject(_ game: Game) {
        guard game.linked == nil && !game.needsUpdate && !busy && !preparing && !diagnosing else { return }
        preparing = true
        Task {
            defer { preparing = false }
            do {
                let path = try await Task.detached(priority: .userInitiated) { [root] in
                    try Core.call("export-project", game.id, root: root) as String
                }.value
                NSWorkspace.shared.activateFileViewerSelecting([URL(filePath: path, directoryHint: .isDirectory)])
            } catch { self.error = error.localizedDescription }
        }
    }

    func inspect(_ game: Game) {
        guard game.linked == nil && !preparing && !diagnosing else { return }
        diagnosticGame = nil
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
        guard game.linked == nil && !preparing && !diagnosing else { return }
        guard NSRunningApplication.runningApplications(withBundleIdentifier: game.bundleIdentifier).isEmpty else {
            error = "Quit \(game.name) before testing its startup."
            return
        }
        inspecting = false
        diagnosticGame = game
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
            if game.linked != nil {
                try saveLinks(links.filter { $0.id != game.id })
                return
            }
            try FileManager.default.trashItem(at: game.url.deletingLastPathComponent(), resultingItemURL: nil)
            useOpenIPA(game)
            reload()
        } catch { self.error = error.localizedDescription }
    }
}
