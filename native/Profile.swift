import Foundation

struct Profile: Codable {
    struct Target: Codable {
        var x: Double
        var y: Double
        var point: OIPoint { OIPoint(x: x, y: y) }
    }

    // Physical Mac key positions. WASD is reserved for movement and left
    // click remains available for direct interaction with the app.
    enum Key: UInt16, Codable, CaseIterable {
        case off = 65535, rightClick = 65534, space = 49
        case b = 11, c = 8, e = 14, f = 3, g = 5, h = 4, i = 34, j = 38, k = 40
        case l = 37, m = 46, n = 45, o = 31, p = 35, q = 12, r = 15, t = 17
        case u = 32, v = 9, x = 7, y = 16, z = 6
        case one = 18, two = 19, three = 20, four = 21, five = 23
        case six = 22, seven = 26, eight = 28, nine = 25, zero = 29

        var label: String {
            switch self {
            case .off: "Off"
            case .rightClick: "Mouse 2"
            case .space: "Space"
            case .one: "1"
            case .two: "2"
            case .three: "3"
            case .four: "4"
            case .five: "5"
            case .six: "6"
            case .seven: "7"
            case .eight: "8"
            case .nine: "9"
            case .zero: "0"
            default: String(describing: self).uppercased()
            }
        }
    }

    enum Button: String, Codable, CaseIterable {
        case off = "Off", a = "A", b = "B", x = "X", y = "Y"
        case l1 = "L1", r1 = "R1", l2 = "L2", r2 = "R2"
    }

    struct Bindings: Codable, Equatable {
        private(set) var keys: [Key] = [.space, .e, .q, .r, .f, .rightClick]
        private(set) var buttons: [Button] = [.a, .b, .x, .y, .l1, .r1]

        // Reusing an input swaps its assignment, so no two actions compete.
        mutating func setKey(_ key: Key, at index: Int) {
            if key != .off, let other = keys.firstIndex(of: key) {
                keys.swapAt(index, other)
            } else {
                keys[index] = key
            }
        }

        mutating func setButton(_ button: Button, at index: Int) {
            if button != .off, let other = buttons.firstIndex(of: button) {
                buttons.swapAt(index, other)
            } else {
                buttons[index] = button
            }
        }

        var isValid: Bool {
            let activeKeys = keys.filter { $0 != .off }
            let activeButtons = buttons.filter { $0 != .off }
            return keys.count == 6 && buttons.count == 6 &&
                Set(activeKeys).count == activeKeys.count && Set(activeButtons).count == activeButtons.count
        }
    }

    // Older profiles only stored coordinates.
    private var customBindings: Bindings?
    var bindings: Bindings {
        get { customBindings ?? Bindings() }
        set { customBindings = newValue }
    }
    var enabled = false
    var radius = 0.12
    var topInset = 28.0
    var targets = [
        Target(x: 0.50, y: 0.50), Target(x: 0.25, y: 0.75), Target(x: 0.75, y: 0.25),
        Target(x: 0.50, y: 0.75), Target(x: 0.75, y: 0.75), Target(x: 0.25, y: 0.25),
        Target(x: 0.18, y: 0.56)
    ]

    init(enabled: Bool = false) { self.enabled = enabled }

    func actionLabel(_ index: Int) -> String {
        guard index < 6 else { return "WASD · Stick" }
        return "\(bindings.keys[index].label) · \(bindings.buttons[index].rawValue)"
    }

    func symbol(_ index: Int) -> String {
        guard index < 6 else { return "✥" }
        let button = bindings.buttons[index]
        return button == .off ? "#\(index + 1)" : button.rawValue
    }

    static func load(_ id: String) -> Self {
        guard let data = UserDefaults.standard.data(forKey: "layout." + id),
              var value = try? JSONDecoder().decode(Self.self, from: data),
              value.targets.count == 7 else { return Self() }
        if !value.bindings.isValid { value.customBindings = nil }
        return value
    }

    func save(_ id: String) {
        UserDefaults.standard.set(try? JSONEncoder().encode(self), forKey: "layout." + id)
    }
}
