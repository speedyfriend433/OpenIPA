import AppKit

@main
struct External {
    @MainActor static func main() async throws {
        let args = CommandLine.arguments
        let library = Library(root: URL(filePath: args[1]))
        let expected = URL(filePath: args[2], directoryHint: .isDirectory)
        library.reload()
        guard let game = library.selected, game.id == "org.openipa.example.orbit",
              game.usesSuffix else { fatalError("Missing Orbit fixture") }
        precondition(!Library.matches(game.url, bundle: expected, executable: nil))
        library.launch(game, profile: Profile(enabled: false), playCoverCopy: true)
        for _ in 0..<300 where library.preparing {
            try await Task.sleep(for: .milliseconds(50))
        }
        if let error = library.error { fatalError(error) }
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
                return
            }
            try await Task.sleep(for: .milliseconds(100))
        }
        fatalError("No visible external app window")
    }
}
