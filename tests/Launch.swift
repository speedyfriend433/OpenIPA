import AppKit

@main
struct Launch {
    @MainActor static func main() async throws {
        for path in CommandLine.arguments.dropFirst() {
            let url = URL(filePath: path, directoryHint: .isDirectory)
            guard let executable = Bundle(url: url)?.executableURL else {
                fatalError("Bundle has no executable at \(path)")
            }
            print("Opening \(executable.path)")
            let configuration = NSWorkspace.OpenConfiguration()
            configuration.createsNewApplicationInstance = true
            let app = try await NSWorkspace.shared.openApplication(at: url, configuration: configuration)
            defer { app.terminate() }
            for _ in 0..<100 where !app.isFinishedLaunching && !app.isTerminated {
                try await Task.sleep(for: .milliseconds(100))
            }
            try await Task.sleep(for: .seconds(2))
            precondition(app.isFinishedLaunching && !app.isTerminated)
            let windows = CGWindowListCopyWindowInfo(.optionOnScreenOnly, kCGNullWindowID) as? [[String: Any]]
            let visible = windows?.contains { entry in
                entry[kCGWindowOwnerPID as String] as? Int32 == app.processIdentifier &&
                entry[kCGWindowLayer as String] as? Int == 0
            }
            precondition(visible == true, "No normal window found")
            print("Visible window verified for \(url.lastPathComponent)")
        }
    }
}
