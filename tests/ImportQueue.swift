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
        print("Mixed file drop, overlapping imports, duplicates and failure recovery passed")
    }
}
