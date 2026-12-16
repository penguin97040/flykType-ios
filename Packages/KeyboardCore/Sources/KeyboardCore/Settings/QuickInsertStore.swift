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
    /// Forgets anything worked out about the Keychain (such as which group to use), so the
    /// next call finds it again.
    func reset()
}

extension KeychainItemAccess {
    public func reset() {}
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

    /// The store backed by the real Keychain; see `SharedKeychainItem` for how the access group
    /// is chosen.
    public static func system(accessGroup: String?, sharedGroupName: String? = nil) -> QuickInsertStore {
        QuickInsertStore(keychain: SharedKeychainItem(
            backend: SystemKeychainBackend(), service: service, account: account,
            accessGroup: accessGroup, sharedGroupName: sharedGroupName
        ))
    }

    /// `errSecDecode`: the item is there but isn't a list of quick inserts.
    public static let undecodableStatus: Int32 = -26275

    /// The saved quick inserts, or nil if none were ever saved here. Throws `KeychainError` if
    /// the Keychain can't be read, or if the item can't be decoded: the Keychain then counts as
    /// unavailable and the item is left alone, rather than read as empty and written over.
    public func load() throws -> [QuickInsert]? {
        guard let data = try keychain.read() else { return nil }
        guard let items = try? JSONDecoder().decode([QuickInsert].self, from: data) else {
            throw KeychainError(status: Self.undecodableStatus)
        }
        return items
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

    /// Lets the next call work out the Keychain group again.
    public func reset() {
        keychain.reset()
    }
}

/// Raw Keychain calls on one kind of generic password item, with the access group spelt out
/// (nil for the default group). Behind a protocol so the group choice can be tested.
public protocol KeychainBackend: Sendable {
    /// The group a new item goes in when none is named.
    func defaultAccessGroup() throws -> String?
    /// The item's bytes and the group it is in, or nil if there is no item.
    func read(service: String, account: String, group: String?) throws -> (data: Data, group: String?)?
    /// Creates the item or replaces its bytes. Returns the group it is in.
    @discardableResult
    func write(_ data: Data, service: String, account: String, group: String?) throws -> String?
    /// Removes the item. No item is not an error.
    func delete(service: String, account: String, group: String?) throws
}

/// The quick inserts item, in the Keychain group the app and the keyboard share.
///
/// The group is `<app identifier prefix>.<sharedGroupName>`. A signed build has the prefix in
/// its Info.plist and passes the whole group as `accessGroup`. An unsigned build (such as the
/// release IPA, re-signed by whoever installs it) doesn't know its prefix, so it finds it: the
/// default group's name starts with it. It then writes and removes a throwaway item in
/// `<prefix>.<sharedGroupName>` to check the build may use that group, and names it from then on.
/// (Reading or deleting in a group the build may not use can simply find nothing, so only a
/// write shows whether the group is usable.) Otherwise, if the default group is itself the
/// shared group (an unsigned simulator build), no group is named. If neither works (such as a
/// build re-signed without Keychain sharing, where each target's default group is its own), the
/// Keychain counts as unavailable (`KeychainError.isMissingEntitlement`), so the caller keeps its
/// data elsewhere.
///
/// A usable group, once found, is kept for the life of the process.
public final class SharedKeychainItem: KeychainItemAccess, @unchecked Sendable {
    /// How the item is looked up.
    enum Mode: Equatable {
        /// This group is named in every call.
        case named(String)
        /// No group is named; the item must turn out to be in the shared group.
        case defaultGroup
        /// No shared group can be used.
        case unavailable
    }

    /// The throwaway item used to find and check the group.
    static let probeService = "app.flyktype.groupProbe"
    static let probeAccount = "probe"

    public let service: String
    public let account: String
    public let accessGroup: String?
    public let sharedGroupName: String?
    private let backend: any KeychainBackend
    private let lock = NSLock()
    private var resolved: Mode?

    public init(backend: any KeychainBackend, service: String, account: String, accessGroup: String?, sharedGroupName: String?) {
        self.backend = backend
        self.service = service
        self.account = account
        self.accessGroup = accessGroup
        self.sharedGroupName = sharedGroupName
    }

    /// The app identifier prefix at the start of a Keychain group (ten capital letters or digits,
    /// then a full stop), or nil.
    public static func appIdentifierPrefix(of group: String?) -> String? {
        guard let group, let dot = group.firstIndex(of: ".") else { return nil }
        let prefix = group[..<dot]
        guard prefix.count == 10, prefix.allSatisfy({ $0.isASCII && ($0.isUppercase || $0.isNumber) }) else { return nil }
        return String(prefix)
    }

    /// True if `group` is the shared group, with or without the app identifier prefix.
    static func isShared(_ group: String?, name: String) -> Bool {
        guard let group else { return false }
        return group == name || group.hasSuffix("." + name)
    }

    /// The way the item is being looked up, worked out on first use. A failure to find out
    /// (other than the group being unusable) is thrown and not remembered.
    var mode: Mode {
        get throws {
            if let resolved = lock.withLock({ resolved }) { return resolved }
            let found = try resolve()
            lock.withLock { resolved = found }
            return found
        }
    }

    private func resolve() throws -> Mode {
        if let accessGroup { return .named(accessGroup) }
        guard let sharedGroupName else { return .defaultGroup }
        let defaultGroup = try backend.defaultAccessGroup()
        if let prefix = Self.appIdentifierPrefix(of: defaultGroup) {
            let candidate = "\(prefix).\(sharedGroupName)"
            do {
                try backend.write(Data(), service: Self.probeService, account: Self.probeAccount, group: candidate)
                try backend.delete(service: Self.probeService, account: Self.probeAccount, group: candidate)
                return .named(candidate)
            } catch let error as KeychainError where error.isMissingEntitlement {
                // Not allowed to use it: see whether the default group will do.
            }
        }
        return Self.isShared(defaultGroup, name: sharedGroupName) ? .defaultGroup : .unavailable
    }

    /// Lets the next call look for a usable group again, if none was found. A group that was
    /// found is kept.
    public func reset() {
        lock.withLock { if resolved == .unavailable { resolved = nil } }
    }

    private var missingEntitlement: KeychainError { KeychainError(status: KeychainError.missingEntitlementStatus) }

    public func read() throws -> Data? {
        switch try mode {
        case .named(let group):
            return try backend.read(service: service, account: account, group: group)?.data
        case .defaultGroup:
            guard let found = try backend.read(service: service, account: account, group: nil) else { return nil }
            if let sharedGroupName, !Self.isShared(found.group, name: sharedGroupName) { throw missingEntitlement }
            return found.data
        case .unavailable:
            throw missingEntitlement
        }
    }

    public func write(_ data: Data) throws {
        switch try mode {
        case .named(let group):
            try backend.write(data, service: service, account: account, group: group)
        case .defaultGroup:
            let group = try backend.write(data, service: service, account: account, group: nil)
            if let sharedGroupName, !Self.isShared(group, name: sharedGroupName) {
                try? backend.delete(service: service, account: account, group: nil)
                throw missingEntitlement
            }
        case .unavailable:
            throw missingEntitlement
        }
    }

    public func delete() throws {
        switch try mode {
        case .named(let group): try backend.delete(service: service, account: account, group: group)
        case .defaultGroup: try backend.delete(service: service, account: account, group: nil)
        case .unavailable: throw missingEntitlement
        }
    }
}

/// The system Keychain. Items are generic passwords readable after the first unlock since the
/// device started, not limited to this device, so they come back with an encrypted backup.
public struct SystemKeychainBackend: KeychainBackend {
    public init() {}

    #if canImport(Security)
    private func query(service: String, account: String, group: String?) -> [String: Any] {
        var query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecUseDataProtectionKeychain as String: true,
        ]
        if let group { query[kSecAttrAccessGroup as String] = group }
        return query
    }

    /// Adds a throwaway item without naming a group, reads which group it went in, and removes
    /// it. The item has a fixed name, so one left behind by an earlier run is removed first.
    public func defaultAccessGroup() throws -> String? {
        let probe = query(service: SharedKeychainItem.probeService, account: SharedKeychainItem.probeAccount, group: nil)
        try Self.check(SecItemDelete(probe as CFDictionary))
        var add = probe
        add[kSecValueData as String] = Data()
        add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        add[kSecReturnAttributes as String] = true
        var result: CFTypeRef?
        let status = SecItemAdd(add as CFDictionary, &result)
        guard status == errSecSuccess else { throw KeychainError(status: status) }
        try Self.check(SecItemDelete(probe as CFDictionary))
        return (result as? [String: Any])?[kSecAttrAccessGroup as String] as? String
    }

    /// Throws unless a delete removed something or found nothing to remove.
    private static func check(_ deleteStatus: OSStatus) throws {
        guard deleteStatus == errSecSuccess || deleteStatus == errSecItemNotFound else { throw KeychainError(status: deleteStatus) }
    }

    public func read(service: String, account: String, group: String?) throws -> (data: Data, group: String?)? {
        var query = query(service: service, account: account, group: group)
        query[kSecReturnData as String] = true
        query[kSecReturnAttributes as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess else { throw KeychainError(status: status) }
        let attributes = result as? [String: Any] ?? [:]
        return (attributes[kSecValueData as String] as? Data ?? Data(), attributes[kSecAttrAccessGroup as String] as? String)
    }

    @discardableResult
    public func write(_ data: Data, service: String, account: String, group: String?) throws -> String? {
        let base = query(service: service, account: account, group: group)
        let attributes: [String: Any] = [
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlock,
        ]
        let status = SecItemUpdate(base as CFDictionary, attributes as CFDictionary)
        if status != errSecSuccess {
            guard status == errSecItemNotFound else { throw KeychainError(status: status) }
            var add = base
            for (key, value) in attributes { add[key] = value }
            let added = SecItemAdd(add as CFDictionary, nil)
            guard added == errSecSuccess else { throw KeychainError(status: added) }
        }
        if let group { return group }
        return try read(service: service, account: account, group: nil)?.group
    }

    public func delete(service: String, account: String, group: String?) throws {
        try Self.check(SecItemDelete(query(service: service, account: account, group: group) as CFDictionary))
    }
    #else
    public func defaultAccessGroup() throws -> String? { throw KeychainError(status: -4) }
    public func read(service: String, account: String, group: String?) throws -> (data: Data, group: String?)? { throw KeychainError(status: -4) }
    public func write(_ data: Data, service: String, account: String, group: String?) throws -> String? { throw KeychainError(status: -4) }
    public func delete(service: String, account: String, group: String?) throws { throw KeychainError(status: -4) }
    #endif
}
