import AppKit
import GameController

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
            let isOrbit = Bundle(url: url)?.bundleIdentifier == "org.openipa.guest.org.openipa.example.orbit"
            if isOrbit { configuration.arguments = ["--test-controls"] }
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
            if isOrbit { try await exercise(app) }
        }
    }

    @MainActor static func exercise(_ app: NSRunningApplication) async throws {
        guard AXIsProcessTrusted() else {
            print("SKIP live input delivery. This test process lacks Accessibility permission.")
            return
        }
        let pid = app.processIdentifier
        let controller = GCController.withExtendedGamepad()
        guard let pad = controller.extendedGamepad, let frame = Controls.contentFrame(pid, inset: 28) else {
            fatalError("Unable to locate the game window or gamepad")
        }
        let points = Profile().targets.map(\.point)
        let keys: [CGKeyCode] = [49, 14, 12, 15, 3]
        for index in 0..<6 {
            precondition(app.isActive && !app.isTerminated)
            pad.buttonB.setValue(index == 1 ? 1 : 0)
            let (mask, axis) = Controls.sample(pad: pad, rightClick: index == 5) { key in
                index != 1 && index < keys.count && keys[index] == key
            }
            let down = oi_step(OIPointer(), mask, axis, points, OIPoint())
            Controls.event(for: down, frame: frame)?.postToPid(pid)
            try await Task.sleep(for: .milliseconds(80))
            let up = oi_step(down, 0, OIPoint(), points, OIPoint())
            Controls.event(for: up, frame: frame)?.postToPid(pid)
            try await Task.sleep(for: .milliseconds(260))
        }
        // Orbit changes its window title only after six hits in test mode.
        try await Task.sleep(for: .seconds(1))
        let element = AXUIElementCreateApplication(pid)
        var window: CFTypeRef?
        var title: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXFocusedWindowAttribute as CFString, &window) == .success,
              let window else { fatalError("No focused window") }
        AXUIElementCopyAttributeValue(window as! AXUIElement, kAXTitleAttribute as CFString, &title)
        precondition(!app.isTerminated && (title as? String)?.contains("Six stars") == true,
                     "Orbit did not acknowledge all six inputs")
        print("Orbit acknowledged six mapped inputs")
    }
}
