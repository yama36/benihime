import Security

/// Only for explicit cleanup of the 1.4.0 item. The updater has no need
/// to read it, even to check if it exists.
public enum LegacyUpdateAccess {
    @discardableResult
    public static func remove() throws -> Bool {
        let identity: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: "com.github.yama36.benihime.update-access",
            kSecAttrAccount as String: "yama36/benihime",
            kSecAttrSynchronizable as String: false
        ]
        switch SecItemDelete(identity as CFDictionary) {
        case errSecSuccess: return true
        case errSecItemNotFound: return false
        default: throw UpdateError.keychain
        }
    }
}
