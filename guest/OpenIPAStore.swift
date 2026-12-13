import CryptoKit
import Foundation

/// A small encrypted store for apps that call it directly from their own source.
/// Use one instance per file. The caller supplies the same random key on reopen.
public actor OpenIPAStore {
    public enum StoreError: Error { case invalidKey, missingIdentifier, encodingFailed }

    private let file: URL
    private let key: SymmetricKey
    private let context: Data

    public init(key: SymmetricKey) throws {
        guard let identifier = Bundle.main.bundleIdentifier else { throw StoreError.missingIdentifier }
        let support = try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask,
                                                  appropriateFor: nil, create: true)
        try self.init(key: key, directory: support, identifier: identifier)
    }

    init(key: SymmetricKey, directory: URL, identifier: String) throws {
        guard key.bitCount == 256 else { throw StoreError.invalidKey }
        self.key = key
        file = directory.appendingPathComponent("OpenIPAStore.v1")
        context = Data("OpenIPAStore.v1/\(identifier)".utf8)
    }

    public func value(for name: String) throws -> Data? {
        try read()[name]
    }

    /// Pass nil to remove a value. Authenticate the existing file before
    /// changing it, so a wrong key never silently replaces the store.
    public func set(_ value: Data?, for name: String) throws {
        var records = try read()
        if value == nil && records[name] == nil { return }
        records[name] = value
        if records.isEmpty {
            try FileManager.default.removeItem(at: file)
            return
        }
        let data = try JSONEncoder().encode(records)
        let box = try AES.GCM.seal(data, using: key, authenticating: context)
        guard let sealed = box.combined else { throw StoreError.encodingFailed }
        try sealed.write(to: file, options: .atomic)
    }

    private func read() throws -> [String: Data] {
        let sealed: Data
        do { sealed = try Data(contentsOf: file) }
        catch CocoaError.fileReadNoSuchFile { return [:] }
        let box = try AES.GCM.SealedBox(combined: sealed)
        let plaintext = try AES.GCM.open(box, using: key, authenticating: context)
        return try JSONDecoder().decode([String: Data].self, from: plaintext)
    }
}
