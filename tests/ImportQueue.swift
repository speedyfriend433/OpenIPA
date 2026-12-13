import Foundation

@main
struct ImportQueue {
    @MainActor static func main() async throws {
        let args = CommandLine.arguments
        let root = URL(filePath: args[1])
        let orbit = URL(filePath: args[2])
        let pad = URL(filePath: args[3])
        let library = Library(root: root.appending(path: "Queue"))
        let invalid = root.appending(path: "invalid.ipa")
        let upper = root.appending(path: "Test app.IPA")
        try Data("invalid".utf8).write(to: invalid)
        try FileManager.default.copyItem(at: pad, to: upper)
        let ignored = root.appending(path: "other.txt")
        precondition(!library.enqueue([ignored]))
        library.error = nil
        precondition(library.enqueue([ignored, orbit, invalid]))
        precondition(library.busy && library.enqueue([orbit, upper]))
        for _ in 0..<500 where library.busy {
            try await Task.sleep(for: .milliseconds(50))
        }
        precondition(!library.busy)
        precondition(library.games.map(\.name) == ["Orbit", "Scratchpad"])
        precondition(library.selected?.name == "Scratchpad")
        precondition(library.error?.contains("invalid.ipa") == true)
        precondition(library.error?.contains("Already installed") == true)
        let metadata = library.games[0].url.deletingLastPathComponent().appending(path: "app.json")
        var record = try JSONSerialization.jsonObject(with: Data(contentsOf: metadata)) as! [String: Any]
        record.removeValue(forKey: "layout")
        try JSONSerialization.data(withJSONObject: record).write(to: metadata)
        library.reload()
        precondition(library.games[0].needsUpdate)
        library.error = nil
        library.update(library.games[0])
        for _ in 0..<500 where library.preparing {
            try await Task.sleep(for: .milliseconds(50))
        }
        precondition(!library.preparing && library.error == nil && !library.games[0].needsUpdate)
        precondition(library.selected?.name == "Scratchpad")
        let game = library.games[0]
        precondition(Library.matches(game.url, bundle: game.url, executable: nil))
        precondition(Library.matches(game.url, bundle: nil, executable: game.url.appending(path: "Orbit")))
        precondition(!Library.matches(game.url, bundle: nil, executable: nil))
        precondition(!Library.matches(game.url, bundle: library.games[1].url, executable: nil))
        library.inspect(game)
        for _ in 0..<200 where library.diagnosing {
            try await Task.sleep(for: .milliseconds(50))
        }
        guard let report = library.diagnostic else { fatalError("No dependency report") }
        precondition(report.contains("Required · present\n@executable_path/Score.ios.dylib"))
        precondition(report.contains("Required · present\n@rpath/Star.framework/Star"))
        library.diagnostic = nil
        precondition(library.games.allSatisfy(\.usesSuffix))
        for suffix in [false, true] {
            library.changeIdentifier(library.games[0])
            for _ in 0..<500 where library.preparing {
                try await Task.sleep(for: .milliseconds(50))
            }
            precondition(!library.preparing && library.error == nil)
            precondition(library.games[0].usesSuffix == suffix)
            precondition(library.games[0].id == game.id && library.games[0].path == game.path)
            library.reload()
            precondition(library.games[0].usesSuffix == suffix)
        }
        print("Launch identity and bundled library inspection passed")
        print("Manual compatibility update and revision refresh passed")
        print("Mixed file drop, overlapping imports, duplicates and failure recovery passed")
        try await checkLinkedBuild(root, managed: game)
    }

    @MainActor static func checkLinkedBuild(_ root: URL, managed: Game) async throws {
        let suite = "org.openipa.links.\(UUID().uuidString)"
        let preferences = UserDefaults(suiteName: suite)!
        defer { preferences.removePersistentDomain(forName: suite) }
        // Restore a stale reference to a fixture with the same original ID.
        // Cached metadata must never substitute for verification at launch.
        let queue = root.appending(path: "Queue")
        let stale = CatalystBuild(path: managed.path, identifier: managed.id, name: managed.name,
                                  version: "1", team: "ABC1234567")
        preferences.set(try JSONEncoder().encode([stale]), forKey: "catalystBuilds." + queue.standardizedFileURL.path)
        let library = Library(root: queue, preferences: preferences)
        library.reload()
        guard let link = library.games.first(where: { $0.linked != nil }) else { fatalError("No restored link") }
        precondition(library.games.count == 3 && link.id != managed.id && link.bundleIdentifier == managed.id)
        precondition(!link.supportsSuffix && !link.needsUpdate)
        library.changeIdentifier(link)
        library.update(link)
        library.diagnose(link)
        library.inspect(link)
        precondition(!library.preparing && !library.diagnosing)
        library.launch(link, profile: Profile())
        for _ in 0..<100 where library.preparing { try await Task.sleep(for: .milliseconds(50)) }
        precondition(!library.preparing && library.error?.contains("Contents/Info.plist") == true)
        library.remove(link)
        precondition(library.games.count == 2 && FileManager.default.fileExists(atPath: managed.path))
        let restored = Library(root: queue, preferences: preferences)
        restored.reload()
        precondition(restored.games == library.games)
        print("Linked build revalidation, isolated identity and non-destructive removal passed")
    }
}
