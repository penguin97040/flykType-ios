import Foundation

public enum AppearanceMode: String, Codable, CaseIterable, Sendable {
    case system, light, dark
}

/// How keys are drawn. Touch areas are the same in every style.
public enum KeyStyle: String, Codable, CaseIterable, Sendable {
    /// Rounded key caps with gaps between them.
    case separate
    /// Square keys that touch, divided by hairlines.
    case joined
    /// No key caps at all: letters sit straight on the board.
    case outlineFree

    public var displayName: String {
        switch self {
        case .separate: "Separate"
        case .joined: "Joined"
        case .outlineFree: "No outlines"
        }
    }
}

/// How strong the keyboard's haptic feedback is. Off means none at all.
public enum HapticStrength: String, Codable, CaseIterable, Sendable {
    case off, light, normal

    public var displayName: String {
        switch self {
        case .off: "Off"
        case .light: "Light"
        case .normal: "Normal"
        }
    }
}

/// Named key sizes offered above the key size slider. They are values of `keyScale`, not a
/// setting of their own: a scale between them is simply a custom size.
public enum KeySizePreset: String, CaseIterable, Sendable, Identifiable {
    case compact, standard, large, extraLarge, huge

    public var id: String { rawValue }

    public var scale: Double {
        switch self {
        case .compact: 0.9
        case .standard: 1.0
        case .large: 1.1
        case .extraLarge: 1.25
        case .huge: 1.4
        }
    }

    public var displayName: String {
        switch self {
        case .compact: "Compact"
        case .standard: "Standard"
        case .large: "Large"
        case .extraLarge: "Extra large"
        case .huge: "Huge"
        }
    }

    /// The preset a key scale corresponds to, allowing for rounding (such as a slider's steps),
    /// or nil for a custom size.
    public static func matching(_ scale: Double, tolerance: Double = 0.005) -> KeySizePreset? {
        allCases.first { abs($0.scale - scale) <= tolerance }
    }
}

/// Every user setting, shared between the app and the keyboard through the App Group.
public struct KeyboardSettings: Codable, Hashable, Sendable {
    /// Languages the space-bar swipe cycles through, in order.
    public var enabledLanguages: [KeyboardLanguage] = [.enNZ, .ruRU]
    /// Language shown when the keyboard opens.
    public var currentLanguage: KeyboardLanguage = .enNZ
    public var showNumberRow = false
    /// How big keys are, as a multiple of the base size. Always within `keyScaleRange`.
    public var keyScale: Double = KeyboardSettings.defaultKeyScale {
        didSet { keyScale = Self.clampedKeyScale(keyScale) }
    }
    public var keyStyle: KeyStyle = .separate
    /// Shades every other row of keys (dark, lighter, dark) so the rows stand apart even
    /// without key outlines.
    public var shadeAlternateRows = false
    public var appearance: AppearanceMode = .system
    public var themeID: String = KeyboardTheme.defaultTheme.id
    /// A theme the user built themselves. Used when `themeID == "custom"`.
    public var customTheme: KeyboardTheme? = nil
    public var font: KeyboardFont = .geistSans
    public var autocorrect = true
    public var autoCapitalise = true
    /// Double-tap the space bar to type ". ".
    public var doubleSpaceFullStop = true
    /// A full stop typed after a word adds a space straight away; backspace then removes only
    /// the space, so a web address can still be typed. Off keeps a full stop inside a word
    /// without a space until the token ends (the older behaviour, made for addresses).
    public var spaceAfterFullStop = true
    public var haptics: HapticStrength = .normal
    public var keyClickSound = false
    /// Shows the enlarged letter above the finger on key press.
    public var keyPopups = true
    /// Words the keyboard has learned. Off stops it learning new words.
    public var learnNewWords = true
    /// Saved text (email address, phone number and so on) offered by swiping on the suggestion strip.
    /// Not written with the other settings: `SettingsStore` keeps these in the Keychain (see
    /// `QuickInsertStore`). They are still read from older settings, to move them there.
    public var quickInserts: [QuickInsert] = []

    public init() {}

    /// The Large preset.
    public static let defaultKeyScale = KeySizePreset.large.scale
    public static let keyScaleRange: ClosedRange<Double> = 0.85...1.4

    /// Keeps a key scale within `keyScaleRange`; anything unusable becomes the default.
    public static func clampedKeyScale(_ value: Double) -> Double {
        guard value.isFinite else { return defaultKeyScale }
        return min(max(value, keyScaleRange.lowerBound), keyScaleRange.upperBound)
    }

    private enum CodingKeys: String, CodingKey {
        case enabledLanguages, currentLanguage, showNumberRow, keyScale, keyStyle, shadeAlternateRows, appearance, themeID, customTheme, font
        case autocorrect, autoCapitalise, doubleSpaceFullStop, spaceAfterFullStop, haptics, hapticFeedback, keyClickSound, keyPopups
        case learnNewWords, quickInserts
    }

    /// Missing or unreadable values fall back to their defaults, so settings saved by an
    /// older version keep working after new settings are added.
    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func value<T: Decodable>(_ key: CodingKeys, _ fallback: T) -> T {
            (try? c.decodeIfPresent(T.self, forKey: key)) ?? fallback
        }
        let d = KeyboardSettings()
        let languages = (try? c.decodeIfPresent([String].self, forKey: .enabledLanguages))?
            .compactMap(KeyboardLanguage.init(rawValue:)) ?? d.enabledLanguages
        enabledLanguages = languages.isEmpty ? d.enabledLanguages : languages
        currentLanguage = value(.currentLanguage, d.currentLanguage)
        showNumberRow = value(.showNumberRow, d.showNumberRow)
        keyScale = Self.clampedKeyScale(value(.keyScale, d.keyScale))
        keyStyle = value(.keyStyle, d.keyStyle)
        shadeAlternateRows = value(.shadeAlternateRows, d.shadeAlternateRows)
        appearance = value(.appearance, d.appearance)
        themeID = value(.themeID, d.themeID)
        customTheme = value(.customTheme, d.customTheme)
        font = value(.font, d.font)
        autocorrect = value(.autocorrect, d.autocorrect)
        autoCapitalise = value(.autoCapitalise, d.autoCapitalise)
        doubleSpaceFullStop = value(.doubleSpaceFullStop, d.doubleSpaceFullStop)
        spaceAfterFullStop = value(.spaceAfterFullStop, d.spaceAfterFullStop)
        // Settings from before the strength choice only have an on/off switch.
        let legacyHaptics: Bool? = try? c.decodeIfPresent(Bool.self, forKey: .hapticFeedback)
        haptics = value(.haptics, legacyHaptics.map { $0 ? HapticStrength.normal : .off } ?? d.haptics)
        keyClickSound = value(.keyClickSound, d.keyClickSound)
        keyPopups = value(.keyPopups, d.keyPopups)
        learnNewWords = value(.learnNewWords, d.learnNewWords)
        quickInserts = value(.quickInserts, d.quickInserts)
    }

    /// Writes every setting except `quickInserts`, which are kept in the Keychain.
    public func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(enabledLanguages, forKey: .enabledLanguages)
        try c.encode(currentLanguage, forKey: .currentLanguage)
        try c.encode(showNumberRow, forKey: .showNumberRow)
        try c.encode(keyScale, forKey: .keyScale)
        try c.encode(keyStyle, forKey: .keyStyle)
        try c.encode(shadeAlternateRows, forKey: .shadeAlternateRows)
        try c.encode(appearance, forKey: .appearance)
        try c.encode(themeID, forKey: .themeID)
        try c.encodeIfPresent(customTheme, forKey: .customTheme)
        try c.encode(font, forKey: .font)
        try c.encode(autocorrect, forKey: .autocorrect)
        try c.encode(autoCapitalise, forKey: .autoCapitalise)
        try c.encode(doubleSpaceFullStop, forKey: .doubleSpaceFullStop)
        try c.encode(spaceAfterFullStop, forKey: .spaceAfterFullStop)
        try c.encode(haptics, forKey: .haptics)
        // Still written for older builds, which read only this.
        try c.encode(haptics != .off, forKey: .hapticFeedback)
        try c.encode(keyClickSound, forKey: .keyClickSound)
        try c.encode(keyPopups, forKey: .keyPopups)
        try c.encode(learnNewWords, forKey: .learnNewWords)
    }

    public var theme: KeyboardTheme {
        if themeID == "custom", let customTheme { return customTheme }
        return KeyboardTheme.presets.first { $0.id == themeID } ?? .defaultTheme
    }
}

/// A piece of saved text the keyboard can type in one tap.
public struct QuickInsert: Codable, Hashable, Sendable, Identifiable {
    public var id: UUID
    /// Short name shown in the suggestion strip, such as "Email" or "Mobile".
    public var label: String
    /// The text typed, exactly as saved.
    public var text: String

    public init(id: UUID = UUID(), label: String, text: String) {
        self.id = id
        self.label = label
        self.text = text
    }
}

/// Reads and writes settings in the shared App Group container, and the quick inserts in the
/// Keychain.
///
/// Quick inserts found in the settings (saved by an earlier version, or kept there while the
/// Keychain couldn't be used) are merged into the Keychain item when it can be read and written,
/// then removed from the settings. If the Keychain can't be used (an unsigned build, or the
/// keyboard without Full Access), they stay in the settings, so nothing is lost, and
/// `quickInsertsInSettingsFile` is true. A Keychain failure is remembered, and the Keychain left
/// alone, until `retryKeychain()` (called when the app or keyboard comes back to the front).
///
/// Keychain items outlive the app, so on the first run after a fresh install (no settings and
/// no install marker in the App Group) the quick inserts item is deleted, like everything else
/// the app had.
public final class SettingsStore: @unchecked Sendable {
    public static let settingsKey = "keyboardSettings.v1"
    /// Set in the App Group defaults once the fresh-install check has been done.
    public static let installMarkerKey = "installChecked.v1"
    /// Set in the App Group defaults when a fresh install was found but the old quick inserts
    /// couldn't be deleted yet. Cleared once they are.
    public static let wipePendingKey = "quickInsertWipePending.v1"
    /// Posted after settings change (including quick inserts).
    public static let changeNotification = "app.flyktype.settingsChanged"
    /// Posted after the app changes, deletes or erases words or recent emojis.
    public static let wordsChangeNotification = "app.flyktype.wordsChanged"

    public let defaults: UserDefaults
    public let appGroupID: String?
    /// Nil keeps quick inserts in the settings, as earlier versions did.
    public let quickInsertStore: QuickInsertStore?
    /// Whether this copy may decide the app was freshly installed. Only true where the App Group
    /// defaults are really shared, so a copy that can't see them never mistakes that for a
    /// fresh install.
    public let checksForFreshInstall: Bool

    private let lock = NSLock()
    /// The quick inserts last loaded or saved, to tell whether a save changes them.
    private var lastQuickInserts: [QuickInsert]?
    private var quickInsertsInBlob = false
    /// The Keychain failed since the last `retryKeychain()`; it is left alone until then.
    private var keychainFailed = false
    private var installChecked = false

    /// - Parameters:
    ///   - appGroupID: read from the `FlykAppGroup` Info.plist key by the app and keyboard.
    ///   - quickInsertStore: where quick inserts are kept; nil keeps them in the settings.
    ///   - defaults: overrides the App Group's defaults (for tests).
    ///   - checksForFreshInstall: see `checksForFreshInstall`.
    public init(appGroupID: String?, quickInsertStore: QuickInsertStore? = nil, defaults: UserDefaults? = nil,
                checksForFreshInstall: Bool = false) {
        self.appGroupID = appGroupID
        self.quickInsertStore = quickInsertStore
        self.defaults = defaults ?? appGroupID.flatMap { UserDefaults(suiteName: $0) } ?? .standard
        self.checksForFreshInstall = checksForFreshInstall
    }

    /// The store the app and keyboard use: the App Group and Keychain group from the main
    /// bundle's Info.plist. `canSeeSharedSettings` is false for the keyboard without Full Access.
    public static func forMainBundle(canSeeSharedSettings: Bool = true) -> SettingsStore {
        let info = Bundle.main.object(forInfoDictionaryKey: "FlykKeychainGroup") as? String
        let keychain = QuickInsertStore.system(accessGroup: keychainAccessGroup(fromInfoValue: info),
                                               sharedGroupName: keychainGroupName(fromInfoValue: info))
        let appGroupID = bundleAppGroupID
        let hasContainer = appGroupID.flatMap {
            FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: $0)
        } != nil
        return SettingsStore(appGroupID: appGroupID, quickInsertStore: keychain,
                             checksForFreshInstall: canSeeSharedSettings && hasContainer)
    }

    /// The App Group ID from the main bundle's Info.plist.
    public static var bundleAppGroupID: String? {
        Bundle.main.object(forInfoDictionaryKey: "FlykAppGroup") as? String
    }

    /// The Keychain access group to name in queries, from the `FlykKeychainGroup` Info.plist
    /// value: the app identifier prefix followed by the group name. The prefix is only filled
    /// in when the build is signed with a team, so without it (and always on the simulator) this
    /// is nil and the Keychain's default group is used.
    public static func keychainAccessGroup(fromInfoValue value: String?) -> String? {
        #if targetEnvironment(simulator)
        return nil
        #else
        return prefixedKeychainGroup(value)
        #endif
    }

    /// The group name without the app identifier prefix, to check that the default group is
    /// the shared one.
    public static func keychainGroupName(fromInfoValue value: String?) -> String? {
        guard let value, !value.isEmpty else { return nil }
        if prefixedKeychainGroup(value) != nil, let dot = value.firstIndex(of: ".") {
            return String(value[value.index(after: dot)...])
        }
        return value.hasPrefix(".") ? String(value.dropFirst()) : value
    }

    /// `value` if it starts with an app identifier prefix (ten capital letters or digits and a
    /// full stop), otherwise nil.
    public static func prefixedKeychainGroup(_ value: String?) -> String? {
        guard let value, let dot = value.firstIndex(of: "."), value.index(after: dot) < value.endIndex else { return nil }
        let prefix = value[..<dot]
        guard prefix.count == 10, prefix.allSatisfy({ $0.isASCII && ($0.isUppercase || $0.isNumber) }) else { return nil }
        return value
    }

    /// The shared container folder, for user dictionaries and recent emojis.
    public var containerURL: URL? {
        guard let appGroupID else { return nil }
        return FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: appGroupID)
    }

    /// True when the last load or save had to keep quick inserts in the settings because the
    /// Keychain couldn't be used.
    public var quickInsertsInSettingsFile: Bool {
        lock.withLock { quickInsertStore != nil && quickInsertsInBlob }
    }

    /// Lets the next load or save try the Keychain again after a failure. Call when the app or
    /// keyboard comes back to the front.
    public func retryKeychain() {
        let hadFailure: Bool = lock.withLock {
            let failed = keychainFailed
            keychainFailed = false
            if !defaults.bool(forKey: Self.installMarkerKey) { installChecked = false }
            return failed
        }
        // A Keychain group that was found is kept; only after a failure is it looked for again.
        if hadFailure { quickInsertStore?.reset() }
    }

    /// Quick inserts from the Keychain and from the settings together: the Keychain's order,
    /// then any only in the settings. Where both have the same `id`, the settings' copy wins (it
    /// was saved while the Keychain couldn't be used, so it is the newer, edits included).
    /// Keychain items whose `id` is in `deleted` (deleted while the Keychain couldn't be used)
    /// are left out, unless the settings have them again.
    public static func mergeQuickInserts(keychain: [QuickInsert], settings: [QuickInsert], deleted: Set<UUID> = []) -> [QuickInsert] {
        let fromSettings = Dictionary(settings.map { ($0.id, $0) }, uniquingKeysWith: { _, last in last })
        var merged = keychain.compactMap { item in
            fromSettings[item.id] ?? (deleted.contains(item.id) ? nil : item)
        }
        let inKeychain = Set(keychain.map(\.id))
        merged += settings.filter { !inKeychain.contains($0.id) }
        return merged
    }

    /// On the first run after a fresh install, deletes the quick inserts a previous install left
    /// in the Keychain. Not fresh if there are settings already (an upgrade) or the marker is set.
    /// A fresh install is noted (`wipePendingKey`) before the delete is tried, so if the delete
    /// fails, settings saved meanwhile can't make a later check mistake it for an upgrade.
    private func checkForFreshInstall() {
        guard checksForFreshInstall, let quickInsertStore else { return }
        let needed: Bool = lock.withLock {
            guard !installChecked else { return false }
            installChecked = true
            return !keychainFailed
        }
        guard needed, !defaults.bool(forKey: Self.installMarkerKey) else { return }
        if !defaults.bool(forKey: Self.wipePendingKey) {
            if defaults.data(forKey: Self.settingsKey) != nil {
                // An upgrade: keep what the Keychain has.
                defaults.set(true, forKey: Self.installMarkerKey)
                return
            }
            defaults.set(true, forKey: Self.wipePendingKey)
        }
        do {
            try quickInsertStore.delete()
        } catch {
            // Tried again after `retryKeychain()`; until then the Keychain is left alone.
            lock.withLock { keychainFailed = true }
            return
        }
        defaults.set(true, forKey: Self.installMarkerKey)
        defaults.removeObject(forKey: Self.wipePendingKey)
    }

    public func load() -> KeyboardSettings {
        checkForFreshInstall()
        // Read once: everything below works from this copy.
        let data = defaults.data(forKey: Self.settingsKey)
        var settings = KeyboardSettings()
        if let data, let decoded = try? JSONDecoder().decode(KeyboardSettings.self, from: data) {
            settings = decoded
        }
        let fromBlob = settings.quickInserts
        let deleted = Self.deletedQuickInsertIDs(in: data)
        var inBlob = true
        // While an old install's quick inserts wait to be deleted, the Keychain item is neither
        // read nor merged into.
        let wipePending = defaults.bool(forKey: Self.wipePendingKey)
        if let quickInsertStore, !wipePending, !lock.withLock({ keychainFailed }) {
            do {
                let stored = try quickInsertStore.load() ?? []
                if fromBlob.isEmpty && deleted.isEmpty {
                    settings.quickInserts = stored
                    inBlob = false
                } else {
                    // Left by an earlier version, or kept (and deleted from) here while the
                    // Keychain couldn't be used: merge rather than replace what it has.
                    let merged = Self.mergeQuickInserts(keychain: stored, settings: fromBlob, deleted: deleted)
                    settings.quickInserts = merged
                    if merged != stored { try quickInsertStore.save(merged) }
                    removeQuickInsertsFromBlob(ifStill: fromBlob, deleted: deleted)
                    inBlob = false
                }
            } catch {
                lock.withLock { keychainFailed = true }
            }
        }
        lock.withLock {
            lastQuickInserts = settings.quickInserts
            quickInsertsInBlob = inBlob
        }
        return settings
    }

    public func save(_ settings: KeyboardSettings) {
        // Know what is saved now before deciding what changed.
        if lock.withLock({ lastQuickInserts == nil }) { _ = load() }
        let (last, wasInBlob, failed) = lock.withLock { (lastQuickInserts, quickInsertsInBlob, keychainFailed) }
        var inBlob = wasInBlob
        if let quickInsertStore {
            if failed || wasInBlob || defaults.bool(forKey: Self.wipePendingKey) {
                // The list may have been built without the Keychain's copy: keep it in the
                // settings, to be merged in once the Keychain can be used.
                inBlob = true
            } else if last != settings.quickInserts {
                // Only quick inserts the caller changed are written.
                do {
                    try quickInsertStore.save(settings.quickInserts)
                } catch {
                    lock.withLock { keychainFailed = true }
                    inBlob = true
                }
            }
        } else {
            inBlob = true
        }
        var deleted: Set<UUID> = []
        if inBlob, quickInsertStore != nil {
            // Remember quick inserts deleted here, so the merge doesn't bring back the
            // Keychain's copy of them.
            let kept = Set(settings.quickInserts.map(\.id))
            deleted = Self.deletedQuickInsertIDs(in: defaults.data(forKey: Self.settingsKey))
                .union((last ?? []).map(\.id)).subtracting(kept)
        }
        writeBlob(settings, quickInserts: inBlob ? settings.quickInserts : nil, deleted: deleted)
        lock.withLock {
            lastQuickInserts = settings.quickInserts
            quickInsertsInBlob = inBlob
        }
        postChangeNotification()
    }

    /// Settings key for the ids of quick inserts deleted while they were kept in the settings.
    /// Older versions ignore it.
    static let deletedQuickInsertIDsKey = "deletedQuickInsertIDs"

    /// The ids recorded as deleted in settings data. Anything unreadable is ignored.
    private static func deletedQuickInsertIDs(in data: Data?) -> Set<UUID> {
        guard let data,
              let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let ids = object[deletedQuickInsertIDsKey] as? [Any]
        else { return [] }
        return Set(ids.compactMap { ($0 as? String).flatMap(UUID.init(uuidString:)) })
    }

    /// Removes the quick inserts and the deletion record from the latest settings in the App
    /// Group, leaving every other setting as it is now (another process may have changed one
    /// since this one read them). Only if both are still what was merged: if the other process
    /// changed them meanwhile, they are left for the next load to merge.
    private func removeQuickInsertsFromBlob(ifStill merged: [QuickInsert], deleted: Set<UUID>) {
        guard let data = defaults.data(forKey: Self.settingsKey),
              var object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        else { return }
        let latestInserts = (try? JSONDecoder().decode(KeyboardSettings.self, from: data))?.quickInserts ?? []
        guard latestInserts == merged, Self.deletedQuickInsertIDs(in: data) == deleted else { return }
        let removedInserts = object.removeValue(forKey: "quickInserts") != nil
        let removedRecord = object.removeValue(forKey: Self.deletedQuickInsertIDsKey) != nil
        guard removedInserts || removedRecord,
              let cleaned = try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])
        else { return }
        defaults.set(cleaned, forKey: Self.settingsKey)
    }

    /// The settings with, when given, quick inserts and deleted quick insert ids kept alongside.
    private struct StoredSettings: Encodable {
        var settings: KeyboardSettings
        var quickInserts: [QuickInsert]?
        var deleted: Set<UUID>

        private enum CodingKeys: String, CodingKey {
            case quickInserts
            case deleted = "deletedQuickInsertIDs"
        }

        func encode(to encoder: any Encoder) throws {
            try settings.encode(to: encoder)
            var c = encoder.container(keyedBy: CodingKeys.self)
            if let quickInserts, !quickInserts.isEmpty {
                try c.encode(quickInserts, forKey: .quickInserts)
            }
            if !deleted.isEmpty {
                try c.encode(deleted.map(\.uuidString).sorted(), forKey: .deleted)
            }
        }
    }

    private func writeBlob(_ settings: KeyboardSettings, quickInserts: [QuickInsert]?, deleted: Set<UUID> = []) {
        guard let data = try? JSONEncoder().encode(StoredSettings(settings: settings, quickInserts: quickInserts, deleted: deleted)) else { return }
        defaults.set(data, forKey: Self.settingsKey)
    }

    /// Tells the keyboard (and the app) that settings changed, so they read them again.
    public func postChangeNotification() {
        Self.post(Self.changeNotification)
    }

    /// Tells the keyboard (and the app) that words or recent emojis changed, so they read
    /// them again.
    public func postWordsChangeNotification() {
        Self.post(Self.wordsChangeNotification)
    }

    private static func post(_ name: String) {
        #if os(iOS)
        CFNotificationCenterPostNotification(CFNotificationCenterGetDarwinNotifyCenter(), CFNotificationName(name as CFString), nil, nil, true)
        #endif
    }
}
