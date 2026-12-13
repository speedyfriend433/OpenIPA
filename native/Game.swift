import Foundation

struct Game: Codable, Identifiable, Hashable {
    let id: String
    let name: String
    let version: String
    let path: String
    let layout: UInt32

    var needsUpdate: Bool { layout < oi_layout_version() }

    var url: URL { URL(filePath: path, directoryHint: .isDirectory) }
}
