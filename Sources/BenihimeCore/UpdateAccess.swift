import Foundation
import Security

/// Accept only a fine-grained PAT supplied in the app's secure input field.
/// The repository scope and permissions are selected on GitHub.
public struct UpdateToken: Sendable, CustomStringConvertible, CustomDebugStringConvertible {
    fileprivate let bytes: Data
    public var description: String { "<private>" }
    public var debugDescription: String { description }

    public init?(_ text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard (20...512).contains(trimmed.utf8.count), trimmed.hasPrefix("github_pat_"),
              trimmed.utf8.allSatisfy({ (65...90).contains($0) || (97...122).contains($0) ||
                  (48...57).contains($0) || $0 == 95 }) else { return nil }
        bytes = Data(trimmed.utf8)
    }

    func authorize(_ request: inout URLRequest) {
        request.setValue("Bearer " + String(decoding: bytes, as: UTF8.self), forHTTPHeaderField: "Authorization")
    }
}

protocol UpdateCredentialStore: Sendable {
    func containsToken() -> Bool
    func load() throws -> UpdateToken?
    func save(_ token: UpdateToken) throws
    func remove() throws
}

/// A separate, non-synchronizing item. Do not read credentials belonging to
/// gh, other applications or the release signing tool.
struct UpdateKeychain: UpdateCredentialStore {
    private var identity: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: "com.github.yama36.benihime.update-access",
         kSecAttrAccount as String: "yama36/benihime",
         kSecAttrSynchronizable as String: false]
    }

    // Opening settings only needs to know if the item exists. Do not
    // request the secret or prompt for permission to read it here.
    func containsToken() -> Bool {
        var query = identity
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        return SecItemCopyMatching(query as CFDictionary, nil) == errSecSuccess
    }

    func load() throws -> UpdateToken? {
        var query = identity
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = item as? Data,
              let token = UpdateToken(String(decoding: data, as: UTF8.self)) else { throw UpdateError.keychain }
        return token
    }

    func save(_ token: UpdateToken) throws {
        let data = [kSecValueData as String: token.bytes]
        var record = identity
        record[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        record[kSecAttrLabel as String] = "benihime 更新用 GitHub 読み取りトークン"
        record[kSecValueData as String] = token.bytes
        var status = SecItemAdd(record as CFDictionary, nil)
        if status == errSecDuplicateItem {
            status = SecItemUpdate(identity as CFDictionary, data as CFDictionary)
        }
        guard status == errSecSuccess else { throw UpdateError.keychain }
    }

    func remove() throws {
        let status = SecItemDelete(identity as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw UpdateError.keychain }
    }
}

public struct UpdateAccess: Sendable {
    private let store: any UpdateCredentialStore
    public init() { store = UpdateKeychain() }
    init(store: any UpdateCredentialStore) { self.store = store }

    public func hasToken() async -> Bool { store.containsToken() }
    public func remove() throws { try store.remove() }

    /// Only replace a saved credential after it downloads a genuine signed
    /// release. A typo, network error or cancellation leaves it untouched.
    public func check(installed: ReleaseVersion?, registering token: UpdateToken? = nil,
                      progress: @Sendable (UpdatePhase) async -> Void = { _ in }) async throws -> UpdateResult {
        try await check(installed: installed, registering: token) { version, access in
            try await UpdateSource.check(installed: version, token: access, progress: progress)
        }
    }

    func check(installed: ReleaseVersion?, registering token: UpdateToken?,
               fetch: (ReleaseVersion?, UpdateToken?) async throws -> UpdateResult) async throws -> UpdateResult {
        try Task.checkCancellation()
        let credential = try token ?? store.load()
        let result = try await fetch(token == nil ? installed : nil, credential)
        try Task.checkCancellation()
        if let token {
            guard case .downloaded = result else { throw UpdateError.release }
            try store.save(token)
        }
        return result
    }
}
