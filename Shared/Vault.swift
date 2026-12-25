import Foundation
import Security
import TawnyKit

/// The login lives in the Keychain of each device and nowhere else.
enum Vault {
    private static let item: [String: Any] = [
        kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: "tawny.login", kSecAttrAccount as String: "site",
    ]

    static func read() -> Login? {
        var query = item
        query[kSecReturnData as String] = true
        var result: AnyObject?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess, let data = result as? Data else { return nil }
        return try? JSONDecoder().decode(Login.self, from: data)
    }

    @discardableResult
    static func write(_ login: Login?) -> Bool {
        SecItemDelete(item as CFDictionary)
        guard let login else { return true }
        guard let data = try? JSONEncoder().encode(login) else { return false }
        var new = item
        new[kSecValueData as String] = data
        // Readable with the wrist down, never in a backup or on another device.
        new[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        return SecItemAdd(new as CFDictionary, nil) == errSecSuccess
    }
}
