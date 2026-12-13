import AppKit

@main
struct External {
    @MainActor static func main() async throws {
        let args = CommandLine.arguments
        let suite = "org.openipa.test.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let root = URL(filePath: args[1])
        let library = Library(root: root, preferences: defaults)
        let expected = URL(filePath: args[2], directoryHint: .isDirectory)
        library.reload()
        guard let game = library.selected, game.id == "org.openipa.example.orbit",
              game.usesSuffix else { fatalError("Missing Orbit fixture") }
        precondition(!Library.matches(game.url, bundle: expected, executable: nil))
        precondition(!library.prefersPlayCover(game))
        let alias = root.deletingLastPathComponent().appending(path: "Shortcut.app/Orbit")
        try FileManager.default.createDirectory(at: alias.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: alias, withDestinationURL: expected.appending(path: "Orbit"))
        precondition(Library.matchesExecutable(expected, executable: alias))
        precondition(!Library.matchesExecutable(expected, executable: game.url.appending(path: "Orbit")))
        try await checkTimeout()
        library.launch(game, profile: Profile(), choice: .rememberPlayCover)
        library.cancelWait()
        try await waitForIdle(library)
        precondition(!library.prefersPlayCover(game))
        print("Launch timeout, late reply, cancellation and shortcut identity passed")
        guard args.contains("--windows") else { return }
        library.launch(game, profile: Profile(enabled: false), choice: .directCopy)
        try await waitForIdle(library)
        precondition(!library.prefersPlayCover(game))
        precondition(!library.preparing && library.selected == game)
        guard let app = NSRunningApplication.runningApplications(withBundleIdentifier: game.id)
            .first(where: { Library.matches(expected, bundle: $0.bundleURL, executable: $0.executableURL) })
        else { fatalError("External Orbit was not launched") }
        defer { app.terminate() }
        for _ in 0..<100 where !app.isTerminated {
            let windows = CGWindowListCopyWindowInfo(.optionOnScreenOnly, kCGNullWindowID) as? [[String: Any]]
            if app.isFinishedLaunching && windows?.contains(where: {
                $0[kCGWindowOwnerPID as String] as? Int32 == app.processIdentifier &&
                $0[kCGWindowLayer as String] as? Int == 0
            }) == true {
                library.reload()
                precondition(library.games == [game])
                print("Verified visible external Orbit window and unchanged OpenIPA selection")
                precondition(Library.runningCopy(game.url, identifier: game.id) == nil)
                precondition(Library.runningCopy(expected, identifier: game.bundleIdentifier) == nil)
                let found = try await LaunchWait.run(for: .seconds(3), message: "Missed the running app", running: {
                    Library.runningCopy(expected, identifier: game.id)
                }) {
                    try await Task.sleep(for: .seconds(10))
                    fatalError("The process observer should have won")
                }
                precondition(found.processIdentifier == app.processIdentifier)
                print("Missing open reply recovered by matching the running executable and identifier")
                library.launch(game, profile: Profile(), choice: .rememberPlayCover)
                try await waitForIdle(library)
                let restored = Library(root: root, preferences: defaults)
                restored.reload()
                precondition(restored.prefersPlayCover(game))
                restored.launch(game, profile: Profile())
                try await waitForIdle(restored)
                precondition(NSRunningApplication.runningApplications(withBundleIdentifier: game.bundleIdentifier).isEmpty)
                restored.useOpenIPA(game)
                precondition(!Library(root: root, preferences: defaults).prefersPlayCover(game))
                print("Running game recognition, saved launch choice and reset passed")
                return
            }
            try await Task.sleep(for: .milliseconds(100))
        }
        fatalError("No visible external app window")
    }

    @MainActor static func waitForIdle(_ library: Library) async throws {
        for _ in 0..<300 where library.preparing {
            try await Task.sleep(for: .milliseconds(50))
        }
        if let error = library.error { fatalError(error) }
        precondition(!library.preparing && library.launchStatus == nil)
    }

    @MainActor static func checkTimeout() async throws {
        var reply: CheckedContinuation<Int, Never>?
        do {
            _ = try await LaunchWait.run(for: .milliseconds(100), message: "timed out") {
                await withCheckedContinuation { reply = $0 }
            }
            fatalError("Expected launch timeout")
        } catch let error as LaunchWait.Timeout {
            precondition(error.message == "timed out")
        }
        guard let reply else { fatalError("Missing delayed launch request") }
        reply.resume(returning: 1)
        let value = try await LaunchWait.run(for: .seconds(1), message: "retry failed") { 2 }
        precondition(value == 2)
    }
}
