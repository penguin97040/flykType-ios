import Foundation
import Testing
@testable import KeyboardCore

/// An in-memory stand-in for the Keychain item. `failure` makes every call throw.
final class FakeKeychainItem: KeychainItemAccess, @unchecked Sendable {
    private let lock = NSLock()
    private var stored: Data?
    private var error: KeychainError?
    private(set) var writes = 0

    init(data: Data? = nil, failure: KeychainError? = nil) {
        stored = data
        error = failure
    }

    var data: Data? { lock.withLock { stored } }
    var failure: KeychainError? {
        get { lock.withLock { error } }
        set { lock.withLock { error = newValue } }
    }

    func read() throws -> Data? {
        try lock.withLock {
            if let error { throw error }
            return stored
        }
    }

    func write(_ data: Data) throws {
        try lock.withLock {
            if let error { throw error }
            stored = data
            writes += 1
        }
    }

    func delete() throws {
        try lock.withLock {
            if let error { throw error }
            stored = nil
        }
    }
}

@Suite struct QuickInsertStoreTests {
    static let email = QuickInsert(label: "Email", text: "someone@example.co.nz")
    static let mobile = QuickInsert(label: "Mobile", text: "021 000 0000")

    /// Settings saved by an earlier version, with quick inserts inside.
    static func oldBlob(_ items: [QuickInsert]) throws -> Data {
        let inserts = String(decoding: try JSONEncoder().encode(items), as: UTF8.self)
        return Data(#"{"enabledLanguages":["en-NZ","ru-RU"],"currentLanguage":"ru-RU","keyStyle":"joined","quickInserts":\#(inserts)}"#.utf8)
    }

    static func freshDefaults() -> UserDefaults {
        let name = "KeyboardCoreTests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defaults.removePersistentDomain(forName: name)
        return defaults
    }

    static func blobText(_ defaults: UserDefaults) -> String {
        String(decoding: defaults.data(forKey: SettingsStore.settingsKey) ?? Data(), as: UTF8.self)
    }

    @Test func storeRoundTripsAndDeletes() throws {
        let fake = FakeKeychainItem()
        let store = QuickInsertStore(keychain: fake)
        #expect(try store.load() == nil)
        try store.save([Self.email, Self.mobile])
        #expect(try store.load() == [Self.email, Self.mobile])
        try store.save([])
        #expect(fake.data == nil)
        #expect(try store.load() == nil)
        try store.save([Self.email])
        try store.delete()
        #expect(try store.load() == nil)
        // A damaged item reads as an empty list rather than failing.
        try fake.write(Data("not json".utf8))
        #expect(try store.load() == [])
    }

    @Test func quickInsertsMoveFromTheSettingsToTheKeychain() throws {
        let defaults = Self.freshDefaults()
        defaults.set(try Self.oldBlob([Self.email, Self.mobile]), forKey: SettingsStore.settingsKey)
        let fake = FakeKeychainItem()
        let store = SettingsStore(appGroupID: nil, quickInsertStore: QuickInsertStore(keychain: fake), defaults: defaults)

        let settings = store.load()
        #expect(settings.quickInserts == [Self.email, Self.mobile])
        #expect(settings.currentLanguage == .ruRU)
        #expect(settings.keyStyle == .joined)
        #expect(try QuickInsertStore(keychain: fake).load() == [Self.email, Self.mobile])
        #expect(!store.quickInsertsInSettingsFile)

        // The settings no longer hold them, and nothing else in them was lost.
        let text = Self.blobText(defaults)
        #expect(!text.contains("quickInserts"))
        #expect(!text.contains("someone@example"))
        let reread = try JSONDecoder().decode(KeyboardSettings.self, from: try #require(defaults.data(forKey: SettingsStore.settingsKey)))
        #expect(reread.quickInserts.isEmpty)
        #expect(reread.currentLanguage == .ruRU)
        #expect(reread.keyStyle == .joined)

        // Another copy (the keyboard) reads them from the Keychain.
        let keyboard = SettingsStore(appGroupID: nil, quickInsertStore: QuickInsertStore(keychain: fake), defaults: defaults)
        #expect(keyboard.load().quickInserts == [Self.email, Self.mobile])
    }

    @Test func savingWritesChangedQuickInsertsToTheKeychainOnly() throws {
        let defaults = Self.freshDefaults()
        let fake = FakeKeychainItem()
        let store = SettingsStore(appGroupID: nil, quickInsertStore: QuickInsertStore(keychain: fake), defaults: defaults)
        var settings = store.load()
        settings.quickInserts = [Self.email]
        store.save(settings)
        #expect(try QuickInsertStore(keychain: fake).load() == [Self.email])
        #expect(!Self.blobText(defaults).contains("someone@example"))
        #expect(store.load().quickInserts == [Self.email])

        // Saving other settings doesn't touch the Keychain.
        let writes = fake.writes
        settings.currentLanguage = .ruRU
        store.save(settings)
        #expect(fake.writes == writes)

        // Removing the last one removes the item.
        settings.quickInserts = []
        store.save(settings)
        #expect(fake.data == nil)
        #expect(store.load().quickInserts.isEmpty)
    }

    @Test func aCopyThatCantReadTheKeychainNeverOverwritesIt() throws {
        let defaults = Self.freshDefaults()
        let saved = FakeKeychainItem()
        try QuickInsertStore(keychain: saved).save([Self.email])
        // The keyboard without access: reads fail, but say a write would get through.
        let flaky = FakeKeychainItem(failure: KeychainError(status: -25308))
        let keyboard = SettingsStore(appGroupID: nil, quickInsertStore: QuickInsertStore(keychain: flaky), defaults: defaults)
        var settings = keyboard.load()
        #expect(settings.quickInserts.isEmpty)
        flaky.failure = nil
        try flaky.write(saved.data!)
        let writes = flaky.writes
        settings.currentLanguage = .ruRU
        keyboard.save(settings)
        #expect(flaky.writes == writes)
        #expect(try QuickInsertStore(keychain: flaky).load() == [Self.email])
    }

    @Test func withoutTheEntitlementQuickInsertsStayInTheSettings() throws {
        let defaults = Self.freshDefaults()
        defaults.set(try Self.oldBlob([Self.email]), forKey: SettingsStore.settingsKey)
        let fake = FakeKeychainItem(failure: KeychainError(status: KeychainError.missingEntitlementStatus))
        #expect(fake.failure?.isMissingEntitlement == true)
        let store = SettingsStore(appGroupID: nil, quickInsertStore: QuickInsertStore(keychain: fake), defaults: defaults)

        var settings = store.load()
        #expect(settings.quickInserts == [Self.email])
        #expect(store.quickInsertsInSettingsFile)
        #expect(Self.blobText(defaults).contains("someone@example"))

        // Changes are kept in the settings too, and other changes don't lose them.
        settings.quickInserts.append(Self.mobile)
        store.save(settings)
        #expect(store.quickInsertsInSettingsFile)
        settings.keyStyle = .outlineFree
        store.save(settings)
        let reopened = SettingsStore(appGroupID: nil, quickInsertStore: QuickInsertStore(keychain: fake), defaults: defaults)
        #expect(reopened.load().quickInserts == [Self.email, Self.mobile])

        // Once the Keychain works, they move there.
        fake.failure = nil
        let later = SettingsStore(appGroupID: nil, quickInsertStore: QuickInsertStore(keychain: fake), defaults: defaults)
        #expect(later.load().quickInserts == [Self.email, Self.mobile])
        #expect(!later.quickInsertsInSettingsFile)
        #expect(!Self.blobText(defaults).contains("someone@example"))
        #expect(try QuickInsertStore(keychain: fake).load() == [Self.email, Self.mobile])
    }

    @Test func withoutAKeychainStoreQuickInsertsStayInTheSettings() throws {
        let defaults = Self.freshDefaults()
        let store = SettingsStore(appGroupID: nil, defaults: defaults)
        var settings = store.load()
        settings.quickInserts = [Self.email]
        store.save(settings)
        #expect(store.load().quickInserts == [Self.email])
        #expect(!store.quickInsertsInSettingsFile)
    }

    @Test func anOldSettingsBlobStillDecodes() throws {
        let settings = try JSONDecoder().decode(KeyboardSettings.self, from: try Self.oldBlob([Self.email]))
        #expect(settings.quickInserts == [Self.email])
        #expect(settings.currentLanguage == .ruRU)
        #expect(settings.keyStyle == .joined)
        // A damaged quick inserts list doesn't spoil the rest.
        let damaged = try JSONDecoder().decode(KeyboardSettings.self, from: Data(#"{"quickInserts":"nope","autocorrect":false}"#.utf8))
        #expect(damaged.quickInserts.isEmpty)
        #expect(damaged.autocorrect == false)
    }

    @Test func keychainGroupNeedsAnAppIdentifierPrefix() {
        #expect(SettingsStore.prefixedKeychainGroup("ABCDE12345.app.flyktype.ios.shared") == "ABCDE12345.app.flyktype.ios.shared")
        #expect(SettingsStore.prefixedKeychainGroup("app.flyktype.ios.shared") == nil)
        #expect(SettingsStore.prefixedKeychainGroup(".app.flyktype.ios.shared") == nil)
        #expect(SettingsStore.prefixedKeychainGroup("ABCDE12345.") == nil)
        #expect(SettingsStore.prefixedKeychainGroup("") == nil)
        #expect(SettingsStore.prefixedKeychainGroup(nil) == nil)
        #if !targetEnvironment(simulator)
        #expect(SettingsStore.keychainAccessGroup(fromInfoValue: "ABCDE12345.app.flyktype.ios.shared") == "ABCDE12345.app.flyktype.ios.shared")
        #endif
        #expect(SettingsStore.keychainAccessGroup(fromInfoValue: "app.flyktype.ios.shared") == nil)
        #expect(SettingsStore.keychainGroupName(fromInfoValue: "ABCDE12345.app.flyktype.ios.shared") == "app.flyktype.ios.shared")
        #expect(SettingsStore.keychainGroupName(fromInfoValue: "app.flyktype.ios.shared") == "app.flyktype.ios.shared")
        #expect(SettingsStore.keychainGroupName(fromInfoValue: nil) == nil)
    }

    @Test func onlyTheSharedGroupCounts() {
        let name = "app.flyktype.ios.shared"
        #expect(SystemKeychainItem.isShared("ABCDE12345.app.flyktype.ios.shared", name: name))
        #expect(SystemKeychainItem.isShared("app.flyktype.ios.shared", name: name))
        #expect(!SystemKeychainItem.isShared("ABCDE12345.app.flyktype.ios", name: name))
        #expect(!SystemKeychainItem.isShared("ABCDE12345.app.flyktype.ios.keyboard", name: name))
        #expect(!SystemKeychainItem.isShared("ABCDE12345.xapp.flyktype.ios.shared", name: name))
        #expect(!SystemKeychainItem.isShared(nil, name: name))
    }
}
