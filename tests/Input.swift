import AppKit
import GameController

@main
struct Input {
    @MainActor static func main() {
        let controller = GCController.withExtendedGamepad()
        guard let pad = controller.extendedGamepad else { fatalError("No extended gamepad") }
        let buttons = [pad.buttonA, pad.buttonB, pad.buttonX, pad.buttonY, pad.leftShoulder, pad.rightShoulder]
        let keys: [CGKeyCode] = [49, 14, 12, 15, 3]
        let points = Profile().targets.map(\.point)
        let frame = CGRect(x: -1200, y: 100, width: 1000, height: 600)
        for (index, button) in buttons.enumerated() {
            button.setValue(1)
            let (mask, axis) = Controls.sample(pad: pad, rightClick: false) { _ in false }
            precondition(mask == 1 << index)
            button.setValue(0)
            let (keyMask, _) = Controls.sample(pad: nil, rightClick: index == 5) { key in
                index < keys.count && key == keys[index]
            }
            precondition(keyMask == mask)
            let state = oi_step(OIPointer(), mask, axis, points, OIPoint())
            let event = Controls.event(for: state, frame: frame)
            precondition(event?.type == .leftMouseDown)
            let location = CGPoint(x: frame.minX + points[index].x * frame.width,
                                   y: frame.minY + points[index].y * frame.height)
            precondition(event?.location == location)
            let up = oi_step(state, 0, OIPoint(), points, OIPoint())
            precondition(Controls.event(for: up, frame: frame)?.type == .leftMouseUp)
        }
        pad.leftThumbstick.setValueForXAxis(1, yAxis: 1)
        let (_, stick) = Controls.sample(pad: pad, rightClick: false) { _ in false }
        let (_, keysAxis) = Controls.sample(pad: nil, rightClick: false) { $0 == 13 || $0 == 2 }
        precondition(stick.x == keysAxis.x && stick.y == keysAxis.y && stick.x > 0 && stick.y < 0)
        let down = oi_step(OIPointer(), 0, stick, points, OIPoint())
        let drag = oi_step(down, 0, stick, points, OIPoint(x: 0.1, y: 0.1))
        precondition(Controls.event(for: drag, frame: frame)?.type == .leftMouseDragged)
        print("GameController snapshot, keyboard, right mouse button and Quartz event construction passed")
    }
}
