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
        let config = NSWorkspace.OpenConfiguration()
        config.createsNewApplicationInstance = true
        let app = try await NSWorkspace.shared.openApplication(at: URL(filePath: args[1]), configuration: config)
        defer { app.terminate() }
        try await Task.sleep(for: .seconds(2))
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
                return
            }
        }
        fatalError("Did not install both dropped IPAs. Drag started = \(files.started)")
    }
}
