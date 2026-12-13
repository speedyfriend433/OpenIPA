import Foundation

struct Profile: Codable {
    struct Target: Codable {
        var x: Double
        var y: Double
        var point: OIPoint { OIPoint(x: x, y: y) }
    }

    static let labels = ["Space  ·  A", "E  ·  B", "Q  ·  X", "R  ·  Y", "F  ·  L1", "Click 2  ·  R1", "WASD  ·  Stick"]
    static let symbols = ["A","B","X","Y","L1","R1","✥"]
    var enabled = false
    var radius = 0.12
    var topInset = 28.0
    var targets = [
        Target(x: 0.50, y: 0.50), Target(x: 0.25, y: 0.75), Target(x: 0.75, y: 0.25),
        Target(x: 0.50, y: 0.75), Target(x: 0.75, y: 0.75), Target(x: 0.25, y: 0.25),
        Target(x: 0.18, y: 0.56)
    ]

    static func load(_ id: String) -> Self {
        guard let data = UserDefaults.standard.data(forKey: "layout." + id),
              let value = try? JSONDecoder().decode(Self.self, from: data),
              value.targets.count == labels.count else { return Self() }
        return value
    }

    func save(_ id: String) {
        UserDefaults.standard.set(try? JSONEncoder().encode(self), forKey: "layout." + id)
    }
}
