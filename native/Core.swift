import Foundation

enum Core {
    static let root = URL.applicationSupportDirectory.appending(path: "OpenIPA/Apps")

    private struct Failure: Decodable, LocalizedError {
        let error: String
        var errorDescription: String? { error }
    }

    static func call<T: Decodable>(_ action: String, _ arg: String = "", root: URL = root) throws -> T {
        let response = oi_request(action, arg, root.path)
        defer { oi_free(response) }
        let data = Data(String(cString: response).utf8)
        let decoder = JSONDecoder()
        if let failure = try? decoder.decode(Failure.self, from: data) { throw failure }
        return try decoder.decode(T.self, from: data)
    }
}
