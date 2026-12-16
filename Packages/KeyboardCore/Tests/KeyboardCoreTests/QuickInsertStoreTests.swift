import Foundation
import Testing
@testable import KeyboardCore

/// An in-memory stand-in for the Keychain item. `failure` makes every call throw.
final class FakeKeychainItem: KeychainItemAccess, @unchecked Sendable {
    private let lock = NSLock()
    private var stored: Data?
    private var error: KeychainError?
    private var writeError: KeychainError?
    private(set) var writes = 0
    private(set) var writeAttempts = 0
    /// Runs during each successful write, as if another process acted at that moment.
    var onWrite: (@Sendable () -> Void)?

    init(data: Data? = nil, failure: KeychainError? = nil) {
        stored = data
        error = failure
    }

    var data: Data? { lock.withLock { stored } }
    var failure: KeychainError? {
        get { lock.withLock { error } }
        set { lock.withLock { error = newValue } }
    }
    /// Makes only writes fail.
    var writeFailure: KeychainError? {
        get { lock.withLock { writeError } }
        set { lock.withLock { writeError = newValue } }
    }

    func read() throws -> Data? {
        try lock.withLock {
            if let error { throw error }
            return stored
        }
    }

    func write(_ data: Data) throws {
        try lock.withLock {
            writeAttempts += 1
            if let error { throw error }
            if let writeError { throw writeError }
            stored = data
            writes += 1
        }
        onWrite?()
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
        // A damaged item is an error, not an empty list, so nothing writes over it.
        try fake.write(Data("not json".utf8))
        #expect(throws: KeychainError(status: QuickInsertStore.undecodableStatus)) { try store.load() }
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
        #expect(SharedKeychainItem.isShared("ABCDE12345.app.flyktype.ios.shared", name: name))
        #expect(SharedKeychainItem.isShared("app.flyktype.ios.shared", name: name))
        #expect(!SharedKeychainItem.isShared("ABCDE12345.app.flyktype.ios", name: name))
        #expect(!SharedKeychainItem.isShared("ABCDE12345.app.flyktype.ios.keyboard", name: name))
        #expect(!SharedKeychainItem.isShared("ABCDE12345.xapp.flyktype.ios.shared", name: name))
        #expect(!SharedKeychainItem.isShared(nil, name: name))
    }

    // MARK: Merging with what the Keychain already has

    static let work = QuickInsert(label: "Work email", text: "work@example.co.nz")

    @Test func settingsQuickInsertsAreMergedIntoTheKeychainNotWrittenOverIt() throws {
        let defaults = Self.freshDefaults()
        let fake = FakeKeychainItem()
        // Saved in the Keychain by an earlier, signed install.
        try QuickInsertStore(keychain: fake).save([Self.email, Self.mobile])
        // A build without the Keychain kept a new one, and an edit of Email, in the settings.
        var edited = Self.email
        edited.text = "new@example.co.nz"
        defaults.set(try Self.oldBlob([Self.work, edited]), forKey: SettingsStore.settingsKey)

        let store = SettingsStore(appGroupID: nil, quickInsertStore: QuickInsertStore(keychain: fake), defaults: defaults)
        let expected = [edited, Self.mobile, Self.work]
        #expect(store.load().quickInserts == expected)
        #expect(try QuickInsertStore(keychain: fake).load() == expected)
        #expect(!Self.blobText(defaults).contains("quickInserts"))
    }

    @Test func mergeKeepsKeychainOrderAndPrefersTheSettingsCopy() {
        var edited = Self.mobile
        edited.label = "Phone"
        let merged = SettingsStore.mergeQuickInserts(keychain: [Self.email, Self.mobile], settings: [Self.work, edited])
        #expect(merged == [Self.email, edited, Self.work])
        #expect(SettingsStore.mergeQuickInserts(keychain: [], settings: [Self.work]) == [Self.work])
        #expect(SettingsStore.mergeQuickInserts(keychain: [Self.email], settings: []) == [Self.email])
    }

    @Test func afterAFailedReadChangesStayInTheSettings() throws {
        let defaults = Self.freshDefaults()
        let fake = FakeKeychainItem()
        try QuickInsertStore(keychain: fake).save([Self.email, Self.mobile])
        fake.failure = KeychainError(status: -25300 - 8) // any error other than "not found"
        let app = SettingsStore(appGroupID: nil, quickInsertStore: QuickInsertStore(keychain: fake), defaults: defaults)
        var settings = app.load()
        #expect(settings.quickInserts.isEmpty)
        #expect(app.quickInsertsInSettingsFile)

        // The Keychain comes back, but this copy's list was built on a failed read.
        fake.failure = nil
        let writes = fake.writes
        settings.quickInserts = [Self.work]
        app.save(settings)
        #expect(fake.writes == writes)
        #expect(try QuickInsertStore(keychain: fake).load() == [Self.email, Self.mobile])
        #expect(Self.blobText(defaults).contains("work@example"))

        // When the app comes back to the front, they are merged.
        app.retryKeychain()
        #expect(app.load().quickInserts == [Self.email, Self.mobile, Self.work])
        #expect(!app.quickInsertsInSettingsFile)
        #expect(try QuickInsertStore(keychain: fake).load() == [Self.email, Self.mobile, Self.work])
    }

    // MARK: Deleting and editing while the Keychain can't be written

    /// A store whose Keychain held [email, mobile] and was read, then stopped taking writes.
    static func storeInFallback(_ defaults: UserDefaults, _ fake: FakeKeychainItem) throws -> (SettingsStore, KeyboardSettings) {
        try QuickInsertStore(keychain: fake).save([Self.email, Self.mobile])
        let store = SettingsStore(appGroupID: nil, quickInsertStore: QuickInsertStore(keychain: fake), defaults: defaults)
        let settings = store.load()
        #expect(settings.quickInserts == [Self.email, Self.mobile])
        fake.writeFailure = KeychainError(status: KeychainError.missingEntitlementStatus)
        return (store, settings)
    }

    @Test func aQuickInsertDeletedInFallbackStaysDeleted() throws {
        let defaults = Self.freshDefaults()
        let fake = FakeKeychainItem()
        var (store, settings) = try Self.storeInFallback(defaults, fake)
        settings.quickInserts.removeAll { $0.id == Self.mobile.id }
        settings.quickInserts.append(Self.work)
        store.save(settings)
        #expect(store.quickInsertsInSettingsFile)
        #expect(Self.blobText(defaults).contains(Self.mobile.id.uuidString))
        // Another change in fallback keeps the record.
        settings.keyStyle = .joined
        store.save(settings)
        #expect(Self.blobText(defaults).contains(Self.mobile.id.uuidString))
        #expect(try QuickInsertStore(keychain: fake).load() == [Self.email, Self.mobile])

        fake.writeFailure = nil
        store.retryKeychain()
        #expect(store.load().quickInserts == [Self.email, Self.work])
        #expect(try QuickInsertStore(keychain: fake).load() == [Self.email, Self.work])
        #expect(!store.quickInsertsInSettingsFile)

        // The record goes with the quick inserts once they're in the Keychain.
        let text = Self.blobText(defaults)
        #expect(!text.contains("deletedQuickInsertIDs"))
        #expect(!text.contains("quickInserts"))
        #expect(!text.contains(Self.mobile.id.uuidString))
        #expect(text.contains("joined"))
        // And another copy reading afterwards sees the same.
        let other = SettingsStore(appGroupID: nil, quickInsertStore: QuickInsertStore(keychain: fake), defaults: defaults)
        #expect(other.load().quickInserts == [Self.email, Self.work])
    }

    @Test func deletingEveryQuickInsertInFallbackStaysDeleted() throws {
        let defaults = Self.freshDefaults()
        let fake = FakeKeychainItem()
        var (store, settings) = try Self.storeInFallback(defaults, fake)
        settings.quickInserts = []
        store.save(settings)
        fake.writeFailure = nil
        store.retryKeychain()
        #expect(store.load().quickInserts.isEmpty)
        #expect(fake.data == nil)
        #expect(!Self.blobText(defaults).contains("deletedQuickInsertIDs"))
    }

    @Test func anEditInFallbackWinsOverTheKeychainCopy() throws {
        let defaults = Self.freshDefaults()
        let fake = FakeKeychainItem()
        var (store, settings) = try Self.storeInFallback(defaults, fake)
        settings.quickInserts[1].text = "027 111 1111"
        store.save(settings)
        fake.writeFailure = nil
        store.retryKeychain()
        let expected = [Self.email, QuickInsert(id: Self.mobile.id, label: "Mobile", text: "027 111 1111")]
        #expect(store.load().quickInserts == expected)
        #expect(try QuickInsertStore(keychain: fake).load() == expected)
    }

    @Test func aDeletedThenReAddedQuickInsertIsKept() {
        let merged = SettingsStore.mergeQuickInserts(keychain: [Self.email, Self.mobile], settings: [Self.mobile], deleted: [Self.mobile.id, Self.email.id])
        #expect(merged == [Self.mobile])
    }

    @Test func settingsWithoutADeletionRecordStillLoad() throws {
        // Saved by 0.1.1 and by builds before the record existed.
        let defaults = Self.freshDefaults()
        defaults.set(try Self.oldBlob([Self.work]), forKey: SettingsStore.settingsKey)
        let fake = FakeKeychainItem()
        try QuickInsertStore(keychain: fake).save([Self.email])
        let store = SettingsStore(appGroupID: nil, quickInsertStore: QuickInsertStore(keychain: fake), defaults: defaults)
        let settings = store.load()
        #expect(settings.quickInserts == [Self.email, Self.work])
        #expect(settings.keyStyle == .joined)
        // A damaged record is ignored, and the settings still decode with it present.
        let damaged = Data(#"{"keyStyle":"joined","deletedQuickInsertIDs":[7,"not-a-uuid"]}"#.utf8)
        #expect(try JSONDecoder().decode(KeyboardSettings.self, from: damaged).keyStyle == .joined)
        let other = Self.freshDefaults()
        other.set(damaged, forKey: SettingsStore.settingsKey)
        let reader = SettingsStore(appGroupID: nil, quickInsertStore: QuickInsertStore(keychain: fake), defaults: other)
        #expect(reader.load().quickInserts == [Self.email, Self.work])
    }

    // MARK: Damaged items, fresh installs that can't finish, and changes meanwhile

    @Test func aDamagedKeychainItemIsLeftAlone() throws {
        let defaults = Self.freshDefaults()
        defaults.set(try Self.oldBlob([Self.work]), forKey: SettingsStore.settingsKey)
        let fake = FakeKeychainItem(data: Data("not json".utf8))
        let store = SettingsStore(appGroupID: nil, quickInsertStore: QuickInsertStore(keychain: fake), defaults: defaults)
        var settings = store.load()
        #expect(settings.quickInserts == [Self.work])
        #expect(store.quickInsertsInSettingsFile)
        settings.quickInserts.append(Self.mobile)
        store.save(settings)
        #expect(fake.data == Data("not json".utf8))
        #expect(fake.writeAttempts == 0)
        #expect(Self.blobText(defaults).contains("021 000 0000"))
    }

    @Test func aFreshInstallWipeThatFailsIsFinishedLater() throws {
        let defaults = Self.freshDefaults()
        let fake = FakeKeychainItem()
        // Left in the Keychain by the previous install.
        try QuickInsertStore(keychain: fake).save([Self.email, Self.mobile])
        fake.failure = KeychainError(status: -25308)
        let store = SettingsStore(appGroupID: nil, quickInsertStore: QuickInsertStore(keychain: fake), defaults: defaults,
                                  checksForFreshInstall: true)
        var settings = store.load()
        #expect(settings.quickInserts.isEmpty)
        #expect(defaults.bool(forKey: SettingsStore.wipePendingKey))
        #expect(!defaults.bool(forKey: SettingsStore.installMarkerKey))

        // The user adds one and changes a setting, so there are settings now.
        settings.quickInserts = [Self.work]
        settings.keyStyle = .joined
        store.save(settings)
        #expect(defaults.data(forKey: SettingsStore.settingsKey) != nil)

        // Another copy, even with the Keychain working, leaves it alone while the wipe waits.
        fake.failure = nil
        let other = SettingsStore(appGroupID: nil, quickInsertStore: QuickInsertStore(keychain: fake), defaults: defaults)
        #expect(other.load().quickInserts == [Self.work])
        #expect(try QuickInsertStore(keychain: fake).load() == [Self.email, Self.mobile])

        store.retryKeychain()
        #expect(store.load().quickInserts == [Self.work])
        #expect(try QuickInsertStore(keychain: fake).load() == [Self.work])
        #expect(defaults.bool(forKey: SettingsStore.installMarkerKey))
        #expect(!defaults.bool(forKey: SettingsStore.wipePendingKey))
        #expect(!Self.blobText(defaults).contains("quickInserts"))
    }

    @Test func quickInsertsChangedDuringTheMoveAreLeftForTheNextLoad() throws {
        let defaults = Self.freshDefaults()
        defaults.set(try Self.oldBlob([Self.email]), forKey: SettingsStore.settingsKey)
        let fake = FakeKeychainItem()
        // While this copy writes the Keychain, the other one (in fallback) adds a quick insert.
        nonisolated(unsafe) let shared = defaults
        fake.onWrite = {
            shared.set(try! Self.oldBlob([Self.email, Self.work]), forKey: SettingsStore.settingsKey)
        }
        let store = SettingsStore(appGroupID: nil, quickInsertStore: QuickInsertStore(keychain: fake), defaults: defaults)
        #expect(store.load().quickInserts == [Self.email])
        fake.onWrite = nil
        // Not removed, because it changed since it was merged.
        #expect(Self.blobText(defaults).contains("work@example"))
        #expect(store.load().quickInserts == [Self.email, Self.work])
        #expect(!Self.blobText(defaults).contains("quickInserts"))
        #expect(try QuickInsertStore(keychain: fake).load() == [Self.email, Self.work])
    }

    // MARK: Retrying and the settings file

    @Test func aFailedWriteIsNotRetriedUntilTheAppComesBack() throws {
        let defaults = Self.freshDefaults()
        defaults.set(try Self.oldBlob([Self.email]), forKey: SettingsStore.settingsKey)
        let fake = FakeKeychainItem()
        fake.writeFailure = KeychainError(status: KeychainError.missingEntitlementStatus)
        let store = SettingsStore(appGroupID: nil, quickInsertStore: QuickInsertStore(keychain: fake), defaults: defaults)
        for _ in 0..<5 { #expect(store.load().quickInserts == [Self.email]) }
        #expect(fake.writeAttempts == 1)
        #expect(store.quickInsertsInSettingsFile)
        store.retryKeychain()
        _ = store.load()
        #expect(fake.writeAttempts == 2)
        fake.writeFailure = nil
        store.retryKeychain()
        #expect(store.load().quickInserts == [Self.email])
        #expect(!store.quickInsertsInSettingsFile)
        #expect(!Self.blobText(defaults).contains("someone@example"))
    }

    @Test func movingQuickInsertsOutKeepsASettingSavedMeanwhile() throws {
        let defaults = Self.freshDefaults()
        defaults.set(try Self.oldBlob([Self.email]), forKey: SettingsStore.settingsKey)
        let fake = FakeKeychainItem()
        // While this copy writes the Keychain, the other process saves a new key style.
        nonisolated(unsafe) let shared = defaults
        fake.onWrite = {
            let other = SettingsStore(appGroupID: nil, defaults: shared)
            var settings = other.load()
            settings.keyStyle = .outlineFree
            settings.quickInserts = []
            other.save(settings)
            // Put the quick inserts back as they were, as the other copy never touched them.
            var object = (try? JSONSerialization.jsonObject(with: shared.data(forKey: SettingsStore.settingsKey)!)) as! [String: Any]
            object["quickInserts"] = [["id": Self.email.id.uuidString, "label": Self.email.label, "text": Self.email.text]]
            shared.set(try! JSONSerialization.data(withJSONObject: object), forKey: SettingsStore.settingsKey)
        }
        let store = SettingsStore(appGroupID: nil, quickInsertStore: QuickInsertStore(keychain: fake), defaults: defaults)
        #expect(store.load().quickInserts == [Self.email])
        fake.onWrite = nil
        let latest = try JSONDecoder().decode(KeyboardSettings.self, from: try #require(defaults.data(forKey: SettingsStore.settingsKey)))
        #expect(latest.keyStyle == .outlineFree)
        #expect(latest.quickInserts.isEmpty)
    }

    // MARK: Fresh installs

    @Test func aFreshInstallDeletesQuickInsertsLeftInTheKeychain() throws {
        let defaults = Self.freshDefaults()
        let fake = FakeKeychainItem()
        try QuickInsertStore(keychain: fake).save([Self.email])
        let store = SettingsStore(appGroupID: nil, quickInsertStore: QuickInsertStore(keychain: fake), defaults: defaults,
                                  checksForFreshInstall: true)
        #expect(store.load().quickInserts.isEmpty)
        #expect(fake.data == nil)
        #expect(defaults.bool(forKey: SettingsStore.installMarkerKey))

        // Only the first run counts: quick inserts added afterwards stay.
        var settings = store.load()
        settings.quickInserts = [Self.mobile]
        store.save(settings)
        let later = SettingsStore(appGroupID: nil, quickInsertStore: QuickInsertStore(keychain: fake), defaults: defaults,
                                  checksForFreshInstall: true)
        #expect(later.load().quickInserts == [Self.mobile])
    }

    @Test func anUpgradeIsNotAFreshInstall() throws {
        // Settings from 0.1.1, with no install marker.
        let defaults = Self.freshDefaults()
        defaults.set(Data(#"{"keyStyle":"joined"}"#.utf8), forKey: SettingsStore.settingsKey)
        let fake = FakeKeychainItem()
        try QuickInsertStore(keychain: fake).save([Self.email])
        let store = SettingsStore(appGroupID: nil, quickInsertStore: QuickInsertStore(keychain: fake), defaults: defaults,
                                  checksForFreshInstall: true)
        #expect(store.load().quickInserts == [Self.email])
        #expect(defaults.bool(forKey: SettingsStore.installMarkerKey))
    }

    @Test func aCopyThatCantSeeTheSharedSettingsNeverDeletes() throws {
        let fake = FakeKeychainItem()
        try QuickInsertStore(keychain: fake).save([Self.email])
        let keyboard = SettingsStore(appGroupID: nil, quickInsertStore: QuickInsertStore(keychain: fake), defaults: Self.freshDefaults(),
                                     checksForFreshInstall: false)
        #expect(keyboard.load().quickInserts == [Self.email])
        #expect(fake.data != nil)
    }

    @Test func aFreshInstallCheckThatFailsIsTriedAgain() throws {
        let defaults = Self.freshDefaults()
        let fake = FakeKeychainItem()
        try QuickInsertStore(keychain: fake).save([Self.email])
        fake.failure = KeychainError(status: KeychainError.missingEntitlementStatus)
        let store = SettingsStore(appGroupID: nil, quickInsertStore: QuickInsertStore(keychain: fake), defaults: defaults,
                                  checksForFreshInstall: true)
        _ = store.load()
        #expect(!defaults.bool(forKey: SettingsStore.installMarkerKey))
        fake.failure = nil
        store.retryKeychain()
        #expect(store.load().quickInserts.isEmpty)
        #expect(fake.data == nil)
        #expect(defaults.bool(forKey: SettingsStore.installMarkerKey))
    }
}

/// A Keychain with entitlements, for testing how the shared group is chosen.
final class FakeKeychainBackend: KeychainBackend, @unchecked Sendable {
    private let lock = NSLock()
    /// The group items go in when none is named.
    let defaultGroup: String
    /// Groups that may be named.
    let allowedGroups: Set<String>
    /// Like iOS can: reads and deletes in a group the build may not use find nothing instead of
    /// failing. Writes there always fail.
    let unallowedReadsFindNothing: Bool
    private var items: [String: Data] = [:]
    private(set) var probes = 0
    private(set) var probeWrites = 0
    private(set) var writes = 0

    init(defaultGroup: String, allowedGroups: Set<String>, unallowedReadsFindNothing: Bool = false) {
        self.defaultGroup = defaultGroup
        self.allowedGroups = allowedGroups
        self.unallowedReadsFindNothing = unallowedReadsFindNothing
    }

    private static func key(_ group: String, _ service: String, _ account: String) -> String { "\(group)|\(service)|\(account)" }

    func contents(of group: String, service: String = "s", account: String = "a") -> Data? {
        lock.withLock { items[Self.key(group, service, account)] }
    }

    func put(_ data: Data, in group: String, service: String = "s", account: String = "a") {
        lock.withLock { items[Self.key(group, service, account)] = data }
    }

    private func isAllowed(_ group: String) -> Bool { group == defaultGroup || allowedGroups.contains(group) }
    private var denied: KeychainError { KeychainError(status: KeychainError.missingEntitlementStatus) }

    func defaultAccessGroup() throws -> String? {
        lock.withLock { probes += 1 }
        return defaultGroup
    }

    func read(service: String, account: String, group: String?) throws -> (data: Data, group: String?)? {
        if let group {
            guard isAllowed(group) else {
                if unallowedReadsFindNothing { return nil }
                throw denied
            }
            return lock.withLock { items[Self.key(group, service, account)].map { ($0, group) } }
        }
        // Without a group, every allowed group is searched.
        return lock.withLock {
            for candidate in [defaultGroup] + allowedGroups.sorted() {
                if let data = items[Self.key(candidate, service, account)] { return (data, candidate) }
            }
            return nil
        }
    }

    func write(_ data: Data, service: String, account: String, group: String?) throws -> String? {
        let target = group ?? defaultGroup
        guard isAllowed(target) else { throw denied }
        lock.withLock {
            items[Self.key(target, service, account)] = data
            if service == SharedKeychainItem.probeService { probeWrites += 1 } else { writes += 1 }
        }
        return target
    }

    func delete(service: String, account: String, group: String?) throws {
        let target = group ?? defaultGroup
        guard isAllowed(target) else {
            if unallowedReadsFindNothing { return }
            throw denied
        }
        lock.withLock { items[Self.key(target, service, account)] = nil }
    }
}

@Suite struct SharedKeychainGroupTests {
    static let name = "app.flyktype.ios.shared"
    static let team = "ABCDE12345"
    static var shared: String { "\(team).\(name)" }

    static func item(_ backend: FakeKeychainBackend, accessGroup: String? = nil) -> SharedKeychainItem {
        SharedKeychainItem(backend: backend, service: "s", account: "a", accessGroup: accessGroup, sharedGroupName: name)
    }

    static func store(_ backend: FakeKeychainBackend, defaults: UserDefaults) -> SettingsStore {
        let keychain = SharedKeychainItem(backend: backend, service: QuickInsertStore.service, account: QuickInsertStore.account,
                                          accessGroup: nil, sharedGroupName: name)
        return SettingsStore(appGroupID: nil, quickInsertStore: QuickInsertStore(keychain: keychain), defaults: defaults)
    }

    @Test func prefixParsing() {
        #expect(SharedKeychainItem.appIdentifierPrefix(of: "ABCDE12345.app.flyktype.ios") == "ABCDE12345")
        #expect(SharedKeychainItem.appIdentifierPrefix(of: "ABCDE12345.app.flyktype.ios.shared") == "ABCDE12345")
        #expect(SharedKeychainItem.appIdentifierPrefix(of: "app.flyktype.ios.shared") == nil)
        #expect(SharedKeychainItem.appIdentifierPrefix(of: "abcde12345.app") == nil)
        #expect(SharedKeychainItem.appIdentifierPrefix(of: "ABCDE1234.app") == nil)
        #expect(SharedKeychainItem.appIdentifierPrefix(of: "ABCDE12345") == nil)
        #expect(SharedKeychainItem.appIdentifierPrefix(of: nil) == nil)
    }

    @Test func aResignedBuildFindsItsPrefixAndNamesTheSharedGroup() throws {
        // A sideloaded build: each target's default group is its own app ID, but the team's
        // groups may be named.
        for findsNothing in [false, true] {
            let app = FakeKeychainBackend(defaultGroup: "\(Self.team).app.flyktype.ios", allowedGroups: [Self.shared],
                                          unallowedReadsFindNothing: findsNothing)
            let item = Self.item(app)
            #expect(try item.mode == .named(Self.shared))
            try item.write(Data("x".utf8))
            #expect(app.contents(of: Self.shared) == Data("x".utf8))
            #expect(app.contents(of: "\(Self.team).app.flyktype.ios") == nil)
            #expect(try item.read() == Data("x".utf8))
            // The throwaway item is gone, and the group is worked out once, even after a reset.
            #expect(app.contents(of: Self.shared, service: SharedKeychainItem.probeService, account: SharedKeychainItem.probeAccount) == nil)
            item.reset()
            _ = try item.read()
            #expect(app.probes == 1)
            #expect(app.probeWrites == 1)
        }
    }

    @Test func withoutTheSharedGroupTheKeychainIsUnavailableBeforeAnyWrite() throws {
        // Re-signed without any Keychain sharing: only the target's own group. On iOS, reading
        // the shared group may just find nothing; that must not look like an empty Keychain.
        for findsNothing in [false, true] {
            let backend = FakeKeychainBackend(defaultGroup: "\(Self.team).app.flyktype.ios", allowedGroups: [],
                                              unallowedReadsFindNothing: findsNothing)
            let item = Self.item(backend)
            #expect(try item.mode == .unavailable)
            #expect(throws: KeychainError(status: KeychainError.missingEntitlementStatus)) { try item.read() }
            #expect(throws: KeychainError(status: KeychainError.missingEntitlementStatus)) { try item.write(Data("x".utf8)) }
            #expect(backend.writes == 0)

            // Through the settings store: shown as kept in the settings file straight away, and
            // quick inserts already there are kept.
            let defaults = QuickInsertStoreTests.freshDefaults()
            defaults.set(try QuickInsertStoreTests.oldBlob([QuickInsertStoreTests.email]), forKey: SettingsStore.settingsKey)
            let store = Self.store(backend, defaults: defaults)
            #expect(store.load().quickInserts == [QuickInsertStoreTests.email])
            #expect(store.quickInsertsInSettingsFile)
            let empty = Self.store(backend, defaults: QuickInsertStoreTests.freshDefaults())
            #expect(empty.load().quickInserts.isEmpty)
            #expect(empty.quickInsertsInSettingsFile)
            #expect(QuickInsertStoreTests.blobText(defaults).contains("someone@example"))
        }
    }

    @Test func anUnsignedSimulatorBuildUsesTheDefaultGroupWhenItIsTheSharedOne() throws {
        let backend = FakeKeychainBackend(defaultGroup: Self.name, allowedGroups: [])
        let item = Self.item(backend)
        #expect(try item.mode == .defaultGroup)
        try item.write(Data("x".utf8))
        #expect(try item.read() == Data("x".utf8))
        try item.delete()
        #expect(try item.read() == nil)
    }

    @Test func aSignedBuildUsesTheGroupItWasGiven() throws {
        let backend = FakeKeychainBackend(defaultGroup: Self.shared, allowedGroups: [])
        let item = Self.item(backend, accessGroup: Self.shared)
        try item.write(Data("x".utf8))
        #expect(backend.probes == 0)
        #expect(backend.probeWrites == 0)
        #expect(try item.mode == .named(Self.shared))
    }

    @Test func comingBackToTheFrontDoesntProbeAgain() throws {
        let backend = FakeKeychainBackend(defaultGroup: "\(Self.team).app.flyktype.ios", allowedGroups: [Self.shared])
        let store = Self.store(backend, defaults: QuickInsertStoreTests.freshDefaults())
        for _ in 0..<5 {
            store.retryKeychain()
            _ = store.load()
        }
        #expect(backend.probes == 1)
        #expect(backend.probeWrites == 1)
        #expect(!store.quickInsertsInSettingsFile)
    }
}
