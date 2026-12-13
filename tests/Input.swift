import AppKit
import GameController
import ImageIO

@main
struct Input {
    @MainActor static func main() {
        let url = URL(filePath: "dist/OpenIPA.app", directoryHint: .isDirectory)
        guard let bundle = Bundle(url: url),
              let file = bundle.object(forInfoDictionaryKey: "CFBundleIconFile") as? String,
              let icon = bundle.url(forResource: file, withExtension: nil),
              let source = CGImageSourceCreateWithURL(icon as CFURL, nil) else {
            fatalError("Missing app icon in the launcher bundle")
        }
        let sizes = (0..<CGImageSourceGetCount(source)).compactMap { index -> Int? in
            guard let image = CGImageSourceCreateImageAtIndex(source, index, nil),
                  image.height == image.width else { return nil }
            return image.width
        }
        precondition(Set(sizes).isSuperset(of: [16, 32, 64, 128, 256, 512, 1024]))
        print("Verified packaged OpenIPA icon representations", sizes.sorted())

        let testID = "org.openipa.test.\(UUID().uuidString)"
        defer { UserDefaults.standard.removeObject(forKey: "layout." + testID) }
        var profile = Profile(enabled: true)
        profile.targets[0].x = 0.35
        profile.save(testID)
        let old = Profile.load(testID)
        precondition(old.enabled && old.targets[0].x == 0.35 && old.bindings == Profile.Bindings())
        profile.bindings.setKey(.rightClick, at: 0)
        profile.bindings.setKey(.one, at: 1)
        profile.bindings.setButton(.b, at: 0)
        profile.bindings.setButton(.r2, at: 2)
        profile.bindings.setButton(.off, at: 3)
        profile.bindings.setButton(.off, at: 4)
        profile.bindings.setKey(.off, at: 4)
        profile.save(testID)
        let saved = Profile.load(testID)
        precondition(saved.bindings == profile.bindings && saved.targets[0].x == 0.35)
        precondition(saved.bindings.keys[5] == .space && saved.bindings.buttons[1] == .a)
        precondition(saved.actionLabel(1) == "1 · A" && saved.symbol(2) == "R2")
        precondition(saved.actionLabel(0) == "Mouse 2 · B" && saved.symbol(4) == "#5")
        let (customMask, _) = Controls.sample(pad: nil, rightClick: true, bindings: saved.bindings) {
            precondition($0 != 3 && $0 != 14 && $0 < 128, "Polled an unassigned key")
            return $0 == 18 || $0 == 49
        }
        precondition(customMask == 0b100011)
        print("Legacy layouts, saved remaps, swaps and disabled bindings passed")

        var click = Controls.SecondaryClick()
        precondition(!click.sample(false))
        for _ in 0..<30 { precondition(!click.sample(true)) }
        precondition(click.sample(false))
        for _ in 0..<10 { _ = click.sample(false) }
        precondition(!click.sample(false))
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
        pad.buttonA.setValue(1)
        pad.rightTrigger.setValue(1)
        pad.buttonY.setValue(1)
        let (mapped, _) = Controls.sample(pad: pad, rightClick: false, bindings: saved.bindings) { _ in false }
        precondition(mapped == 0b000110)
        pad.buttonA.setValue(0)
        pad.rightTrigger.setValue(0)
        pad.buttonY.setValue(0)
        pad.dpad.setValueForXAxis(-1, yAxis: 0)
        let (_, dpad) = Controls.sample(pad: pad, rightClick: false) { _ in false }
        precondition(dpad.x < 0 && dpad.y == 0)
        pad.dpad.setValueForXAxis(0, yAxis: 0)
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
