import Foundation

@main
struct Bridge {
    static func main() throws {
        let args = CommandLine.arguments
        let library = URL(filePath: args[1])
        let empty: [Game] = try Core.call("list", root: library)
        precondition(empty.isEmpty)
        let game: Game = try Core.call("import", args[2], root: library)
        let games: [Game] = try Core.call("list", root: library)
        precondition(games == [game] && game.name == "Orbit" && game.id == "org.openipa.example.orbit")
        do {
            let _: Game = try Core.call("import", args[2], root: library)
            fatalError("Duplicate import succeeded")
        } catch {
            precondition(error.localizedDescription.contains("Already installed"))
        }
        let points = Profile().targets.map(\.point)
        let down = oi_step(OIPointer(), 1, OIPoint(), points, OIPoint())
        precondition(down.event == 1 && down.at.x == 0.5 && down.at.y == 0.5)
        let up = oi_step(down, 0, OIPoint(), points, OIPoint())
        precondition(up.event == 3 && up.owner == 0)
        print("Swift ↔ Rust import, list, duplicate rejection and tap passed")
    }
}
