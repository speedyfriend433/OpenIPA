import Foundation

struct Game: Codable, Identifiable, Hashable {
    let id: String
    let name: String
    let version: String
    let path: String

    var url: URL { URL(filePath: path, directoryHint: .isDirectory) }
}
