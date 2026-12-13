import Foundation

// Stored separately from Rust's managed IPA library. A developer can rebuild
// the product at this path without losing their layout or signing identity.
struct CatalystBuild: Codable, Hashable {
    let path, identifier, name, version, team: String
    var id: String { "catalyst:\(team):\(identifier)" }

    func recheck(root: URL) throws -> CatalystBuild {
        let current: CatalystBuild = try Core.call("catalyst-build", path, root: root)
        guard current.id == id && current.path == path else {
            throw NSError(domain: "OpenIPA", code: 1, userInfo: [
                NSLocalizedDescriptionKey: "The signed build changed teams, bundle IDs or locations. Link it again to review the new build."
            ])
        }
        return current
    }
}

struct Game: Decodable, Identifiable, Hashable {
    let id: String
    let name: String
    let version: String
    let path: String
    let layout: UInt32
    let linked: CatalystBuild?

    let bundleIdentifier: String
    var supportsSuffix: Bool { linked == nil && !id.lowercased().hasPrefix("org.openipa.guest.") }
    var usesSuffix: Bool { bundleIdentifier == id + ".openipa.guest" }

    private enum CodingKeys: String, CodingKey { case id, name, version, path, layout }
    private struct AppInfo: Decodable { let CFBundleIdentifier: String }

    init(link: CatalystBuild) {
        linked = link
        id = link.id
        name = link.name
        version = link.version
        path = link.path
        layout = 0
        bundleIdentifier = link.identifier
    }

    init(from decoder: Decoder) throws {
        linked = nil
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

    var needsUpdate: Bool { linked == nil && layout < oi_layout_version() }

    var url: URL { URL(filePath: path, directoryHint: .isDirectory) }
}
