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
        final class Input {
            var key: CGKeyCode?
            var rightClick = false
        }
        let input = Input()
        let controls = Controls {
            Controls.sample(pad: pad, rightClick: input.rightClick) { $0 == input.key }
        }
        controls.start(app, profile: Profile(enabled: true))
        defer { controls.stop() }
        let keys: [CGKeyCode?] = [49, nil, 12, 15, 3, nil]
        for index in 0..<6 {
            precondition(app.isActive && !app.isTerminated)
            pad.buttonB.setValue(index == 1 ? 1 : 0)
            input.key = keys[index]
            input.rightClick = index == 5
            try await Task.sleep(for: .milliseconds(160))
            input.key = nil
            input.rightClick = false
            pad.buttonB.setValue(0)
            try await Task.sleep(for: .milliseconds(260))
            let title = windowTitle(pid)
            guard title.contains("\(index + 1) stars") else {
                fatalError("Expected hit \(index+1), got \(title) for frame \(frame)")
            }
        }
        print("Orbit acknowledged six mapped inputs")
        pad.leftThumbstick.setValueForXAxis(1, yAxis: 0)
        try await Task.sleep(for: .milliseconds(350))
        pad.leftThumbstick.setValueForXAxis(0, yAxis: 0)
        try await Task.sleep(for: .milliseconds(350))
        let title = windowTitle(pid)
        guard title.contains("Stick moved") else { fatalError("Drag missed, got \(title)") }
        print("Orbit acknowledged a held stick drag")
    }

    static func windowTitle(_ pid: pid_t) -> String {
        let element = AXUIElementCreateApplication(pid)
        var window: CFTypeRef?
        var title: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXFocusedWindowAttribute as CFString, &window) == .success,
              let window else { fatalError("No focused window") }
        AXUIElementCopyAttributeValue(window as! AXUIElement, kAXTitleAttribute as CFString, &title)
        return (title as? String) ?? "(missing)"
    }
}
