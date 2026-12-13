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
            let isOrbit = Bundle(url: url)?.bundleIdentifier == "org.openipa.example.orbit.openipa.guest"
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
        guard let pad = controller.extendedGamepad else { fatalError("Missing gamepad snapshot") }
        // A visible window may precede its focused Accessibility element.
        if !app.isActive { app.activate() }
        var readyFrame: CGRect?
        for _ in 0..<50 where !app.isTerminated {
            if app.isActive, let frame = Controls.contentFrame(pid, inset: 28) {
                readyFrame = frame
                break
            }
            try await Task.sleep(for: .milliseconds(100))
        }
        guard let frame = readyFrame else { fatalError("No focused game window for live input") }
        // Use the production poller and mapping logic. Substitute only an
        // Apple gamepad snapshot for the connected controller.
        let controls = Controls(gamepad: { pad })
        defer { controls.stop() }
        var profile = Profile(enabled: true)
        profile.bindings.setButton(.b, at: 0)
        profile.bindings.setButton(.l2, at: 4)
        profile.bindings.setButton(.r2, at: 5)
        controls.start(app, profile: profile)
        let buttons = [pad.buttonB, pad.buttonA, pad.buttonX, pad.buttonY, pad.leftTrigger, pad.rightTrigger]
        for (index, button) in buttons.enumerated() {
            precondition(app.isActive && !app.isTerminated)
            button.setValue(1)
            try await Task.sleep(for: .milliseconds(160))
            button.setValue(0)
            try await Task.sleep(for: .milliseconds(260))
            let title = windowTitle(pid)
            guard title.contains("\(index + 1) stars") else {
                fatalError("Expected hit \(index+1), got \(title) for frame \(frame)")
            }
        }
        print("Orbit acknowledged six remapped controller actions including both triggers")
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
