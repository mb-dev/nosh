import Foundation
import NoshCore
import Security

/// The server address and token, in this phone's Keychain only.
enum ServerKeychain {
    private static var query: [String: Any] { [
        kSecClass as String: kSecClassGenericPassword,
        kSecAttrService as String: "com.moshechen.nosh.server",
        kSecAttrAccount as String: "server",
    ] }

    static func load() -> ServerSettings? {
        var result: CFTypeRef?
        guard SecItemCopyMatching(query.merging([kSecReturnData as String: true]) { $1 } as CFDictionary, &result) == errSecSuccess,
              let data = result as? Data else { return nil }
        return try? JSONDecoder().decode(ServerSettings.self, from: data)
    }

    static func save(_ settings: ServerSettings?) {
        SecItemDelete(query as CFDictionary)
        guard let settings, let data = try? JSONEncoder().encode(settings) else { return }
        SecItemAdd(query.merging([
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
        ]) { $1 } as CFDictionary, nil)
    }
}
