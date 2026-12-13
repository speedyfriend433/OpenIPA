import AppKit
import GameController

@MainActor
final class Controls {
    private var task: Task<Void, Never>?
    private var state = OIPointer()
    private var frame = CGRect.zero
    private var secondary = SecondaryClick()

    // UIKit can ignore a mapped primary click while the physical secondary
    // button is down. Emit one short tap after the secondary button goes up.
    struct SecondaryClick {
        private var pressed = false
        private var remaining = 0

        mutating func sample(_ down: Bool) -> Bool {
            defer { pressed = down }
            if down { remaining = 0; return false }
            if pressed { remaining = 5 }
            guard remaining > 0 else { return false }
            remaining -= 1
            return true
        }
    }
    private var app: NSRunningApplication?
    private var points: [OIPoint] = []

    func stop() {
        task?.cancel()
        task = nil
        if let app, !app.isTerminated { release(app.processIdentifier) }
        state = OIPointer()
        secondary = SecondaryClick()
        app = nil
        GCController.shouldMonitorBackgroundEvents = false
    }

    func start(_ app: NSRunningApplication, profile: Profile) {
        stop()
        guard profile.enabled, AXIsProcessTrusted() else { return }
        self.app = app
        bindings = profile.bindings
        points = profile.targets.map(\.point)
        GCController.shouldMonitorBackgroundEvents = true
        task = Task { [weak self] in
            while !Task.isCancelled && !app.isTerminated {
                guard let self else { return }
                if app.isActive {
                    self.tick(app.processIdentifier, profile)
                } else {
                    self.secondary = SecondaryClick()
                    self.release(app.processIdentifier)
                }
                try? await Task.sleep(for: .milliseconds(app.isActive ? 8 : 150))
            }
            if !Task.isCancelled { self?.stop() }
        }
    }

    private var bindings = Profile.Bindings()
    private let gamepad: @MainActor () -> GCExtendedGamepad?

    init(gamepad: @escaping @MainActor () -> GCExtendedGamepad? = {
        GCController.controllers().first(where: { $0.extendedGamepad != nil })?.extendedGamepad
    }) {
        self.gamepad = gamepad
    }

    // Read only the configured keys while the selected game has focus.
    private func tick(_ pid: pid_t, _ profile: Profile) {
        let click = bindings.keys.contains(.rightClick) &&
            secondary.sample(CGEventSource.buttonState(.combinedSessionState, button: .right))
        let (mask, axis) = Self.sample(pad: gamepad(), rightClick: click, bindings: bindings) {
            CGEventSource.keyState(.combinedSessionState, key: $0)
        }
        if state.owner == 0 {
            guard mask != 0 || hypot(axis.x, axis.y) > 0.18,
                  let area = Self.contentFrame(pid, inset: profile.topInset) else { return }
            frame = area
        }
        let radius = min(frame.width, frame.height) * profile.radius
        state = oi_step(state, mask, axis, points, OIPoint(x: radius/frame.width, y: radius/frame.height))
        send(pid)
    }

    static func sample(pad: GCExtendedGamepad?, rightClick: Bool,
                       bindings: Profile.Bindings = .init(), held: (CGKeyCode) -> Bool) -> (UInt32, OIPoint) {
        func pressed(_ button: Profile.Button) -> Bool {
            guard let pad else { return false }
            return switch button {
            case .off: false
            case .a: pad.buttonA.isPressed
            case .b: pad.buttonB.isPressed
            case .x: pad.buttonX.isPressed
            case .y: pad.buttonY.isPressed
            case .l1: pad.leftShoulder.isPressed
            case .r1: pad.rightShoulder.isPressed
            case .l2: pad.leftTrigger.isPressed
            case .r2: pad.rightTrigger.isPressed
            }
        }
        var mask: UInt32 = 0
        for index in 0..<6 {
            let key = bindings.keys[index]
            let active = switch key {
            case .off: false
            case .rightClick: rightClick
            default: held(key.rawValue)
            }
            if active || pressed(bindings.buttons[index]) { mask |= 1 << index }
        }
        let x = Double((pad?.leftThumbstick.xAxis.value ?? 0) + (pad?.dpad.xAxis.value ?? 0))
        let y = Double((pad?.leftThumbstick.yAxis.value ?? 0) + (pad?.dpad.yAxis.value ?? 0))
        let axis = OIPoint(x: x + (held(2) ? 1 : 0) - (held(0) ? 1 : 0),
                           y: -y + (held(1) ? 1 : 0) - (held(13) ? 1 : 0))
        return (mask, axis)
    }

    private func release(_ pid: pid_t) {
        guard state.owner != 0 else { return }
        state = oi_step(state, 0, OIPoint(), points, OIPoint())
        send(pid)
    }

    private func send(_ pid: pid_t) {
        if !Self.deliver(state, frame: frame, to: pid), state.event == 1 {
            state = OIPointer()
        }
    }

    // Route through WindowServer so UIKit receives window-local coordinates.
    // Refuse to start a gesture over another app, including floating panels.
    private static func deliver(_ state: OIPointer, frame: CGRect, to pid: pid_t) -> Bool {
        guard let event = event(for: state, frame: frame) else { return false }
        if state.event == 1 {
            var hit: AXUIElement?
            var owner: pid_t = 0
            guard NSWorkspace.shared.frontmostApplication?.processIdentifier == pid,
                  AXUIElementCopyElementAtPosition(AXUIElementCreateSystemWide(),
                     Float(event.location.x), Float(event.location.y), &hit) == .success,
                  let hit, AXUIElementGetPid(hit, &owner) == .success, owner == pid else { return false }
        }
        event.post(tap: .cghidEventTap)
        return true
    }

    static func event(for state: OIPointer, frame: CGRect) -> CGEvent? {
        let type: CGEventType
        switch state.event {
        case 1: type = .leftMouseDown
        case 2: type = .leftMouseDragged
        case 3: type = .leftMouseUp
        default: return nil
        }
        let position = CGPoint(x: frame.minX + frame.width * state.at.x,
                               y: frame.minY + frame.height * state.at.y)
        let event = CGEvent(mouseEventSource: nil, mouseType: type,
                            mouseCursorPosition: position, mouseButton: .left)
        event?.setIntegerValueField(.mouseEventClickState, value: 1)
        return event
    }

    static func contentFrame(_ pid: pid_t, inset: Double) -> CGRect? {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.1)
        var window: CFTypeRef?
        guard AXUIElementCopyAttributeValue(app, kAXFocusedWindowAttribute as CFString, &window) == .success,
              let window, CFGetTypeID(window) == AXUIElementGetTypeID() else { return nil }
        func value(_ key: String) -> AXValue? {
            var result: CFTypeRef?
            guard AXUIElementCopyAttributeValue(window as! AXUIElement, key as CFString, &result) == .success,
                  let result, CFGetTypeID(result) == AXValueGetTypeID() else { return nil }
            return (result as! AXValue)
        }
        var origin = CGPoint.zero
        var size = CGSize.zero
        guard let position = value(kAXPositionAttribute), let dimensions = value(kAXSizeAttribute),
              AXValueGetValue(position, .cgPoint, &origin), AXValueGetValue(dimensions, .cgSize, &size),
              size.height > inset + 40, size.width > 40 else { return nil }
        return CGRect(x: origin.x, y: origin.y + inset, width: size.width, height: size.height - inset)
    }
}
