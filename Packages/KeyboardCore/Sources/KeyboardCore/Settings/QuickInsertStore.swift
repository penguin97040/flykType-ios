import Foundation
#if canImport(Security)
import Security
#endif

/// Why the Keychain couldn't be used. `status` is the Security framework's `OSStatus`.
public struct KeychainError: Error, Hashable, Sendable {
    public var status: Int32

    public init(status: Int32) { self.status = status }

    /// `errSecMissingEntitlement`: the build isn't signed with the Keychain sharing entitlement.
    public static let missingEntitlementStatus: Int32 = -34018
    public var isMissingEntitlement: Bool { status == Self.missingEntitlementStatus }
}

/// One Keychain item, holding bytes. Behind a protocol so tests can use an in-memory fake.
public protocol KeychainItemAccess: Sendable {
    /// The item's bytes, or nil if there is no item.
    func read() throws -> Data?
    /// Creates the item or replaces its bytes.
    func write(_ data: Data) throws
    /// Removes the item. No item is not an error.
    func delete() throws
}

/// The user's quick inserts (email address, phone number and so on), kept as one item in a
/// Keychain access group shared by the app and the keyboard rather than in the plain-text
/// settings file. The item holds the JSON of `[QuickInsert]`.
public final class QuickInsertStore: Sendable {
    /// Fixed names for the item.
    public static let service = "app.flyktype.quickInserts"
    public static let account = "quickInserts"

    private let keychain: any KeychainItemAccess

    public init(keychain: any KeychainItemAccess) {
        self.keychain = keychain
    }

    /// The store backed by the real Keychain. Pass nil for `accessGroup` to use the default
    /// group (the first one in the Keychain sharing entitlement, if there is one); then
    /// `sharedGroupName` is checked, see `SystemKeychainItem`.
    public static func system(accessGroup: String?, sharedGroupName: String? = nil) -> QuickInsertStore {
        QuickInsertStore(keychain: SystemKeychainItem(service: service, account: account, accessGroup: accessGroup, sharedGroupName: sharedGroupName))
    }

    /// The saved quick inserts, or nil if none were ever saved here. Throws `KeychainError` if
    /// the Keychain can't be read. An item that can't be decoded reads as an empty list.
    public func load() throws -> [QuickInsert]? {
        guard let data = try keychain.read() else { return nil }
        return (try? JSONDecoder().decode([QuickInsert].self, from: data)) ?? []
    }

    /// Saves the list; an empty list removes the item. Throws `KeychainError` on failure.
    public func save(_ items: [QuickInsert]) throws {
        if items.isEmpty {
            try keychain.delete()
        } else {
            try keychain.write(JSONEncoder().encode(items))
        }
    }

    public func delete() throws {
        try keychain.delete()
    }
}

/// A generic password item in the system Keychain, readable after the first unlock since the
/// device started. Not limited to this device, so it comes back with an encrypted backup.
///
/// With no `accessGroup`, the item goes in the default group. That is the shared group only if
/// the build was signed with the Keychain sharing entitlement; a re-signed build may instead
/// use each target's own group, which the other can't see. So when `sharedGroupName` is given,
/// an item whose group isn't that name (with or without a prefix) counts as a missing
/// entitlement: a written one is removed again, and the caller keeps its data elsewhere.
public struct SystemKeychainItem: KeychainItemAccess {
    public let service: String
    public let account: String
    public let accessGroup: String?
    public let sharedGroupName: String?

    public init(service: String, account: String, accessGroup: String?, sharedGroupName: String? = nil) {
        self.service = service
        self.account = account
        self.accessGroup = accessGroup
        self.sharedGroupName = sharedGroupName
    }

    /// True if `group` is the shared group, with or without the app identifier prefix.
    static func isShared(_ group: String?, name: String) -> Bool {
        guard let group else { return false }
        return group == name || group.hasSuffix("." + name)
    }

    #if canImport(Security)
    private var baseQuery: [String: Any] {
        var query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecUseDataProtectionKeychain as String: true,
        ]
        if let accessGroup { query[kSecAttrAccessGroup as String] = accessGroup }
        return query
    }

    /// The group still to be checked: nil once an explicit group is used.
    private var groupToCheck: String? { accessGroup == nil ? sharedGroupName : nil }

    public func read() throws -> Data? {
        var query = baseQuery
        query[kSecReturnData as String] = true
        query[kSecReturnAttributes as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess else { throw KeychainError(status: status) }
        let attributes = result as? [String: Any] ?? [:]
        if let name = groupToCheck, !Self.isShared(attributes[kSecAttrAccessGroup as String] as? String, name: name) {
            throw KeychainError(status: KeychainError.missingEntitlementStatus)
        }
        return attributes[kSecValueData as String] as? Data ?? Data()
    }

    public func write(_ data: Data) throws {
        let attributes: [String: Any] = [
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlock,
        ]
        let status = SecItemUpdate(baseQuery as CFDictionary, attributes as CFDictionary)
        if status != errSecSuccess {
            guard status == errSecItemNotFound else { throw KeychainError(status: status) }
            var add = baseQuery
            for (key, value) in attributes { add[key] = value }
            let added = SecItemAdd(add as CFDictionary, nil)
            guard added == errSecSuccess else { throw KeychainError(status: added) }
        }
        if let name = groupToCheck {
            var query = baseQuery
            query[kSecReturnAttributes as String] = true
            query[kSecMatchLimit as String] = kSecMatchLimitOne
            var result: CFTypeRef?
            let found = SecItemCopyMatching(query as CFDictionary, &result)
            let group = (result as? [String: Any])?[kSecAttrAccessGroup as String] as? String
            if found != errSecSuccess || !Self.isShared(group, name: name) {
                SecItemDelete(baseQuery as CFDictionary)
                throw KeychainError(status: KeychainError.missingEntitlementStatus)
            }
        }
    }

    public func delete() throws {
        let status = SecItemDelete(baseQuery as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw KeychainError(status: status) }
    }
    #else
    public func read() throws -> Data? { throw KeychainError(status: -4) }
    public func write(_ data: Data) throws { throw KeychainError(status: -4) }
    public func delete() throws { throw KeychainError(status: -4) }
    #endif
}
