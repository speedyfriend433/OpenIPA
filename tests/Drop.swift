import AppKit

/// Supply real file URLs to the release app using an AppKit drag session.
/// Run only in the dedicated CI desktop, never on a developer's desktop.
@main
@MainActor
final class Drop: NSView, NSDraggingSource {
    private var urls = [URL]()
    private var started = false

    func draggingSession(_ session: NSDraggingSession,
                         sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation { .copy }

    override func mouseDragged(with event: NSEvent) {
        guard !started else { return }
        started = true
        let items = urls.map { url in
            let item = NSDraggingItem(pasteboardWriter: url as NSURL)
            item.setDraggingFrame(NSRect(x: 10, y: 10, width: 32, height: 32),
                                  contents: NSWorkspace.shared.icon(forFile: url.path))
            return item
        }
        beginDraggingSession(with: items, event: event, source: self)
    }

    static func main() {
        guard ProcessInfo.processInfo.environment["GITHUB_ACTIONS"] == "true",
              ProcessInfo.processInfo.environment["RUNNER_ENVIRONMENT"] == "github-hosted" else { return }
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        Task {
            do { try await runTest() }
            catch { fatalError("File drop failed: \(error)") }
            app.terminate(nil)
        }
        app.run()
    }

    static func runTest() async throws {
        let args = CommandLine.arguments
        // Run the actual release executable as a test child, like the other
        // UI tests. Keep its console output attached to the CI log.
        let child = Process()
        child.executableURL = Bundle(url: URL(filePath: args[1]))?.executableURL
        try child.run()
        defer { if child.isRunning { child.terminate() } }
        try await Task.sleep(for: .seconds(2))
        guard let app = NSRunningApplication(processIdentifier: child.processIdentifier) else {
            fatalError("Launcher exited")
        }
        app.activate()
        try await Task.sleep(for: .milliseconds(500))
        guard let frame = Controls.contentFrame(app.processIdentifier, inset: 28) else {
            fatalError("No launcher window for drop test")
        }
        let target = CGPoint(x: frame.midX + 80, y: frame.midY)
        let start = CGPoint(x: frame.minX + 80, y: frame.midY)
        let screenHeight = NSScreen.screens[0].frame.height
        let rect = NSRect(x: start.x - 40, y: screenHeight - start.y - 40, width: 80, height: 80)
        let source = NSWindow(contentRect: rect, styleMask: .borderless, backing: .buffered, defer: false)
        source.level = .floating
        let files = Drop(frame: NSRect(origin: .zero, size: rect.size))
        files.urls = args.dropFirst(2).map { URL(filePath: $0) }
        source.contentView = files
        source.orderFrontRegardless()
        defer { source.orderOut(nil) }
        try await Task.sleep(for: .milliseconds(400))
        func post(_ type: CGEventType, _ point: CGPoint) {
            CGEvent(mouseEventSource: nil, mouseType: type, mouseCursorPosition: point,
                    mouseButton: .left)?.post(tap: .cghidEventTap)
        }
        post(.mouseMoved, start)
        try await Task.sleep(for: .milliseconds(150))
        post(.leftMouseDown, start)
        for step in 1...20 {
            try await Task.sleep(for: .milliseconds(40))
            post(.leftMouseDragged, CGPoint(x: start.x + (target.x-start.x)*CGFloat(step)/20, y: start.y))
        }
        try await Task.sleep(for: .milliseconds(300))
        post(.leftMouseUp, target)
        for _ in 0..<100 {
            try await Task.sleep(for: .milliseconds(100))
            let games: [Game] = try Core.call("list")
            if files.started && games.map(\.name) == ["Orbit", "Scratchpad"] {
                print("AppKit drop installed two IPAs in the running OpenIPA library")
                source.orderOut(nil)
                try await play(launcher: app, orbit: games[0])
                return
            }
        }
        fatalError("Did not install both dropped IPAs. Drag started = \(files.started)")
    }

    private static func attribute(_ element: AXUIElement, _ key: String) -> CFTypeRef? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, key as CFString, &value) == .success else { return nil }
        return value
    }

    private static func find(_ identifier: String, in element: AXUIElement, depth: Int = 0) -> AXUIElement? {
        if attribute(element, kAXIdentifierAttribute) as? String == identifier ||
            (attribute(element, kAXRoleAttribute) as? String == kAXStaticTextRole &&
             attribute(element, kAXValueAttribute) as? String == identifier) { return element }
        guard depth < 24, let children = attribute(element, kAXChildrenAttribute) as? [AXUIElement] else { return nil }
        for child in children {
            if let match = find(identifier, in: child, depth: depth + 1) { return match }
        }
        return nil
    }

    // Exercise the release launcher with session input, without substituting a
    // sample closure for Controls.hardware(). Only send events to the CI game.
    private static func play(launcher: NSRunningApplication, orbit: Game) async throws {
        let launcherAX = AXUIElementCreateApplication(launcher.processIdentifier)
        func press(_ identifier: String) async throws {
            for _ in 0..<40 {
                if let control = find(identifier, in: launcherAX),
                   AXUIElementPerformAction(control, kAXPressAction as CFString) == .success {
                    try await Task.sleep(for: .milliseconds(400))
                    return
                }
                try await Task.sleep(for: .milliseconds(100))
            }
            fatalError("Cannot press \(identifier)")
        }
        try await Task.sleep(for: .milliseconds(500))
        // AppKit can deliver the two dropped URLs in either order. Select
        // the game in the sidebar if the editor was imported last.
        if find(orbit.bundleIdentifier, in: launcherAX) == nil {
            guard let label = find(orbit.name, in: launcherAX),
                  let origin = attribute(label, kAXPositionAttribute),
                  let size = attribute(label, kAXSizeAttribute) else { fatalError("Orbit row missing") }
            var point = CGPoint.zero
            var extent = CGSize.zero
            guard AXValueGetValue(origin as! AXValue, .cgPoint, &point),
                  AXValueGetValue(size as! AXValue, .cgSize, &extent) else { fatalError("No Orbit row frame") }
            point.x += extent.width / 2
            point.y += extent.height / 2
            launcher.activate()
            try await Task.sleep(for: .milliseconds(200))
            for type in [CGEventType.mouseMoved, .leftMouseDown, .leftMouseUp] {
                CGEvent(mouseEventSource: nil, mouseType: type, mouseCursorPosition: point,
                        mouseButton: .left)?.post(tap: .cghidEventTap)
                try await Task.sleep(for: .milliseconds(80))
            }
            try await Task.sleep(for: .milliseconds(400))
        }
        precondition(find(orbit.bundleIdentifier, in: launcherAX) != nil, "Orbit is not selected")
        if let toggle = find("openipa.mapping", in: launcherAX),
           (attribute(toggle, kAXValueAttribute) as? NSNumber)?.boolValue == true {
            print("Control mapping was already enabled")
        } else {
            try await press("openipa.mapping")
        }
        try await press("openipa.play")
        var guest: NSRunningApplication?
        for _ in 0..<100 {
            if let active = NSWorkspace.shared.frontmostApplication,
               active.bundleURL?.resolvingSymlinksInPath().path == orbit.url.resolvingSymlinksInPath().path {
                guest = active
                break
            }
            try await Task.sleep(for: .milliseconds(100))
        }
        guard let guest else {
            func labels(_ element: AXUIElement, depth: Int = 0) -> [String] {
                guard depth < 24 else { return [] }
                let own = [kAXTitleAttribute, kAXValueAttribute].compactMap { attribute(element, $0) as? String }
                let children = attribute(element, kAXChildrenAttribute) as? [AXUIElement] ?? []
                return own + children.flatMap { labels($0, depth: depth + 1) }
            }
            let windows = attribute(launcherAX, kAXWindowsAttribute) as? [AXUIElement] ?? []
            let summary = windows.flatMap { labels($0) }.joined(separator: " ")
            fatalError("Play did not foreground the dropped Orbit app. Active app: \(NSWorkspace.shared.frontmostApplication?.localizedName ?? "unknown"). Launcher: \(summary)")
        }
        defer { guest.terminate() }
        try await Task.sleep(for: .seconds(2))
        let pid = guest.processIdentifier
        let gameAX = AXUIElementCreateApplication(pid)
        guard let frame = Controls.contentFrame(pid, inset: 28) else { fatalError("No Orbit window") }
        let neutral = CGPoint(x: frame.midX, y: frame.maxY - 45)
        for (index, key) in ([49, 14, 12, 15, 3, nil] as [CGKeyCode?]).enumerated() {
            guard guest.isActive, !guest.isTerminated else { fatalError("Orbit lost focus") }
            func event(down: Bool) -> CGEvent? {
                if let key { return CGEvent(keyboardEventSource: nil, virtualKey: key, keyDown: down) }
                return CGEvent(mouseEventSource: nil, mouseType: down ? .rightMouseDown : .rightMouseUp,
                               mouseCursorPosition: neutral, mouseButton: .right)
            }
            guard let down = event(down: true), let up = event(down: false) else { fatalError("Missing input event") }
            down.post(tap: .cghidEventTap)
            try? await Task.sleep(for: .milliseconds(180))
            if key == nil {
                let pressed = CGEventSource.buttonState(.combinedSessionState, button: .right)
                up.post(tap: .cghidEventTap)
                precondition(pressed, "WindowServer did not register secondary button down")
            } else {
                up.post(tap: .cghidEventTap)
            }
            var title = ""
            for _ in 0..<25 {
                try await Task.sleep(for: .milliseconds(80))
                if let window = attribute(gameAX, kAXFocusedWindowAttribute) {
                    title = attribute(window as! AXUIElement, kAXTitleAttribute) as? String ?? ""
                }
                if title.contains("\(index + 1) stars") { break }
            }
            guard title.contains("\(index + 1) stars") else {
                fatalError("Expected \(index + 1) stars from session input. Got \(title)")
            }
        }
        print("Release launcher Play, five keyboard actions and right-click verified through WindowServer")
    }
}
