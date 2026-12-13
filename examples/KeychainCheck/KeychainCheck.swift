import SwiftUI
import Security

@main
struct KeychainCheck: App {
    @ViewState private var status = "Ready"
    @ViewState private var testing = false

    var body: some Scene {
        WindowGroup {
            VStack(alignment: .leading, spacing: 18) {
                Label("Keychain Check", systemImage: "lock.shield").font(.largeTitle.bold())
                Text(Bundle.main.bundleIdentifier ?? "No bundle ID").foregroundStyle(.secondary)
                Text("Create a fresh test item, check its value, then delete just that item.")
                Button("Run Keychain Check") {
                    testing = true
                    Task {
                        status = await Task.detached { Self.check() }.value
                        testing = false
                    }
                }
                .buttonStyle(.borderedProminent).disabled(testing)
                Text(testing ? "Testing…" : status).textSelection(.enabled)
            }
            .padding(32)
        }
    }

    nonisolated private static func check() -> String {
        let test: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: "org.openipa.example.keychain-check",
            kSecAttrAccount as String: UUID().uuidString,
            kSecUseDataProtectionKeychain as String: true
        ]
        let sample = Data(UUID().uuidString.utf8)
        var item = test
        item[kSecValueData as String] = sample
        item[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        let add = SecItemAdd(item as CFDictionary, nil)
        guard add == errSecSuccess else {
            return add == errSecMissingEntitlement
                ? "Write failed (−34018). Check your team, signing profile and app ID in Xcode."
                : "Write failed (\(add))."
        }
        var query = test
        query[kSecReturnData as String] = true
        var value: CFTypeRef?
        let read = SecItemCopyMatching(query as CFDictionary, &value)
        let deleted = SecItemDelete(test as CFDictionary)
        guard deleted == errSecSuccess else { return "Test item cleanup failed (\(deleted))." }
        guard read == errSecSuccess else { return "Read failed (\(read)). Test item deleted." }
        guard value as? Data == sample else { return "Value mismatch. Test item deleted." }
        return "Passed. Created, read and deleted the test item."
    }
}

private typealias ViewState<Value> = SwiftUI.State<Value>
