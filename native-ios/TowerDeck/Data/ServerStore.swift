import Foundation
import Security

/// A saved server. The API key lives in the Keychain, never in UserDefaults.
struct ServerConfig: Equatable, Identifiable {
    var id: String
    var name: String
    var baseUrl: URL
    var apiKey: String
    var allowSelfSigned = false
    var certFingerprint: String?

    var isDemo: Bool { id == demoServerId }

    static func demo() -> ServerConfig {
        ServerConfig(id: demoServerId, name: "Demo-Tower", baseUrl: URL(string: "http://demo.invalid")!, apiKey: "demo")
    }

    static func newId() -> String {
        (0..<8).map { _ in String(format: "%02x", UInt8.random(in: 0...255)) }.joined()
    }
}

/// Persists servers: metadata in UserDefaults, API keys in the Keychain.
struct ServerStore {
    var defaults: UserDefaults = .standard
    var keychainService = "io.github.halvar20000.towerdeck.apikeys"

    private let serversKey = "servers"
    private let activeKey = "activeServer"

    private struct Stored: Codable {
        var id: String
        var name: String
        var baseUrl: String
        var allowSelfSigned: Bool
        var certFingerprint: String?
    }

    private func storedList() -> [Stored] {
        guard let data = defaults.data(forKey: serversKey) else { return [] }
        return (try? JSONDecoder().decode([Stored].self, from: data)) ?? []
    }

    func load() -> [ServerConfig] {
        storedList().compactMap { s in
            // Keychain was wiped (e.g. restored backup): drop the server.
            guard let key = readKey(s.id), let url = URL(string: s.baseUrl) else { return nil }
            return ServerConfig(id: s.id, name: s.name, baseUrl: url, apiKey: key,
                                allowSelfSigned: s.allowSelfSigned, certFingerprint: s.certFingerprint)
        }
    }

    func save(_ servers: [ServerConfig]) {
        var previous = Set(storedList().map(\.id))
        for s in servers {
            writeKey(s.id, s.apiKey)
            previous.remove(s.id)
        }
        for removed in previous { deleteKey(removed) }
        let stored = servers.map {
            Stored(id: $0.id, name: $0.name, baseUrl: $0.baseUrl.absoluteString,
                   allowSelfSigned: $0.allowSelfSigned, certFingerprint: $0.certFingerprint)
        }
        defaults.set(try? JSONEncoder().encode(stored), forKey: serversKey)
    }

    func loadActiveId() -> String? { defaults.string(forKey: activeKey) }

    func saveActiveId(_ id: String?) {
        if let id { defaults.set(id, forKey: activeKey) } else { defaults.removeObject(forKey: activeKey) }
    }

    // MARK: Keychain

    private func query(_ id: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: keychainService,
         kSecAttrAccount as String: "apikey_\(id)"]
    }

    private func readKey(_ id: String) -> String? {
        var q = query(id)
        q[kSecReturnData as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: AnyObject?
        guard SecItemCopyMatching(q as CFDictionary, &result) == errSecSuccess,
              let data = result as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    private func writeKey(_ id: String, _ value: String) {
        let data = Data(value.utf8)
        let attrs: [String: Any] = [kSecValueData as String: data,
                                    kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly]
        if SecItemUpdate(query(id) as CFDictionary, attrs as CFDictionary) == errSecItemNotFound {
            SecItemAdd(query(id).merging(attrs) { $1 } as CFDictionary, nil)
        }
    }

    private func deleteKey(_ id: String) {
        SecItemDelete(query(id) as CFDictionary)
    }
}
