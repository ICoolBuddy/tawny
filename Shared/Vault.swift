import Foundation
import Security
import TawnyKit

/// The logins live in the Keychain of each device and nowhere else.
enum Vault {
    enum Content { case book(AccountBook), nothing, locked }

    private static func item(_ service: String, _ account: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service, kSecAttrAccount as String: account]
    }
    private static let list = item("tawny.accounts", "list")
    /// Up to 0.3.0 there was one login.
    private static let old = item("tawny.login", "site")

    static func read() -> Content {
        switch load(list) {
        case .success(let data?): return (try? JSONDecoder().decode(AccountBook.self, from: data)).map(Content.book) ?? .nothing
        case .failure: return .locked
        case .success(nil): break
        }
        switch load(old) {
        case .success(let data?):
            guard let login = try? JSONDecoder().decode(Login.self, from: data) else { return .nothing }
            let book = AccountBook([login])
            // The old one goes only when the new one can really be read again.
            if save(book), case .success(.some) = load(list) { SecItemDelete(old as CFDictionary) }
            return .book(book)
        case .failure: return .locked
        case .success(nil): return .nothing
        }
    }

    @discardableResult
    static func write(_ book: AccountBook) -> Bool {
        guard book.isEmpty else { return save(book) }
        SecItemDelete(old as CFDictionary)
        let status = SecItemDelete(list as CFDictionary)
        return status == errSecSuccess || status == errSecItemNotFound
    }

    private struct Refused: Error {}

    /// Nil when there is none. A Keychain that cannot be read now is another matter: nobody has signed out.
    private static func load(_ item: [String: Any]) -> Result<Data?, Refused> {
        var query = item
        query[kSecReturnData as String] = true
        var result: AnyObject?
        switch SecItemCopyMatching(query as CFDictionary, &result) {
        case errSecSuccess: return .success(result as? Data)
        case errSecItemNotFound: return .success(nil)
        default: return .failure(Refused())
        }
    }

    /// Changed in place: removed first, a failure in between would lose the logins.
    private static func save(_ book: AccountBook) -> Bool {
        guard let data = try? JSONEncoder().encode(book) else { return false }
        // Readable with the wrist down, never in a backup or on another device.
        let values: [String: Any] = [kSecValueData as String: data, kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly]
        let status = SecItemUpdate(list as CFDictionary, values as CFDictionary)
        if status == errSecSuccess { return true }
        guard status == errSecItemNotFound else { return false }
        return SecItemAdd(list.merging(values) { $1 } as CFDictionary, nil) == errSecSuccess
    }
}
