import Foundation

struct Game: Decodable, Identifiable, Hashable {
    let id: String
    let name: String
    let version: String
    let path: String
    let layout: UInt32

    let bundleIdentifier: String
    var supportsSuffix: Bool { !id.lowercased().hasPrefix("org.openipa.guest.") }
    var usesSuffix: Bool { bundleIdentifier == id + ".openipa.guest" }

    private enum CodingKeys: String, CodingKey { case id, name, version, path, layout }
    private struct AppInfo: Decodable { let CFBundleIdentifier: String }

    init(from decoder: Decoder) throws {
        let fields = try decoder.container(keyedBy: CodingKeys.self)
        id = try fields.decode(String.self, forKey: .id)
        name = try fields.decode(String.self, forKey: .name)
        version = try fields.decode(String.self, forKey: .version)
        path = try fields.decode(String.self, forKey: .path)
        layout = try fields.decode(UInt32.self, forKey: .layout)
        // Bundle(url:) can cache values across an atomic app replacement.
        let plist = URL(filePath: path).appending(path: "Info.plist")
        let info = try? PropertyListDecoder().decode(AppInfo.self, from: Data(contentsOf: plist))
        bundleIdentifier = info?.CFBundleIdentifier ?? (id.lowercased().hasPrefix("org.openipa.guest.") ? "org.openipa.guest." + id : id + ".openipa.guest")
    }

    var needsUpdate: Bool { layout < oi_layout_version() }

    var url: URL { URL(filePath: path, directoryHint: .isDirectory) }
}
