import CryptoKit
import Foundation

@main
struct StandaloneStore {
    static func main() async throws {
        let manager = FileManager.default
        let directory = manager.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try manager.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? manager.removeItem(at: directory) }
        let key = SymmetricKey(size: .bits256)
        let identifier = Bundle.main.bundleIdentifier!
        let first = try OpenIPAStore(key: key, directory: directory, identifier: identifier)
        let record = Data("Example game settings".utf8)
        try await first.set(record, for: "settings")
        let file = directory.appendingPathComponent("OpenIPAStore.v1")
        let original = try Data(contentsOf: file)
        precondition(original.range(of: record) == nil)
        let reopened = try OpenIPAStore(key: key, directory: directory, identifier: identifier)
        let read = try await reopened.value(for: "settings")
        precondition(read == record)
        for invalid in [
            try OpenIPAStore(key: SymmetricKey(size: .bits256), directory: directory, identifier: identifier),
            try OpenIPAStore(key: key, directory: directory, identifier: identifier + ".different")
        ] {
            do {
                try await invalid.set(Data(), for: "settings")
                fatalError("Unauthenticated update succeeded")
            } catch CryptoKitError.authenticationFailure {}
        }
        let unchanged = try Data(contentsOf: file)
        precondition(unchanged == original)
        try await reopened.set(Data([0, 1]), for: "settings")
        let updated = try await reopened.value(for: "settings")
        precondition(updated == Data([0, 1]))
        try await reopened.set(nil, for: "settings")
        precondition(!manager.fileExists(atPath: file.path))
        var damaged = original
        damaged[0] ^= 1
        try damaged.write(to: file)
        do {
            _ = try await reopened.value(for: "settings")
            fatalError("Modified store was accepted")
        } catch CryptoKitError.authenticationFailure {}
        print("Standalone encrypted storage checks passed")
    }
}
