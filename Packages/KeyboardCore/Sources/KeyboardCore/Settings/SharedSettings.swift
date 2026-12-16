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
    public var appearance: AppearanceMode = .system
    public var themeID: String = KeyboardTheme.defaultTheme.id
    /// A theme the user built themselves. Used when `themeID == "custom"`.
    public var customTheme: KeyboardTheme? = nil
    public var font: KeyboardFont = .geistSans
    public var autocorrect = true
    public var autoCapitalise = true
    /// Double-tap the space bar to type ". ".
    public var doubleSpaceFullStop = true
    public var hapticFeedback = true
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
        case enabledLanguages, currentLanguage, showNumberRow, keyScale, keyStyle, appearance, themeID, customTheme, font
        case autocorrect, autoCapitalise, doubleSpaceFullStop, hapticFeedback, keyClickSound, keyPopups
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
        appearance = value(.appearance, d.appearance)
        themeID = value(.themeID, d.themeID)
        customTheme = value(.customTheme, d.customTheme)
        font = value(.font, d.font)
        autocorrect = value(.autocorrect, d.autocorrect)
        autoCapitalise = value(.autoCapitalise, d.autoCapitalise)
        doubleSpaceFullStop = value(.doubleSpaceFullStop, d.doubleSpaceFullStop)
        hapticFeedback = value(.hapticFeedback, d.hapticFeedback)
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
        try c.encode(appearance, forKey: .appearance)
        try c.encode(themeID, forKey: .themeID)
        try c.encodeIfPresent(customTheme, forKey: .customTheme)
        try c.encode(font, forKey: .font)
        try c.encode(autocorrect, forKey: .autocorrect)
        try c.encode(autoCapitalise, forKey: .autoCapitalise)
        try c.encode(doubleSpaceFullStop, forKey: .doubleSpaceFullStop)
        try c.encode(hapticFeedback, forKey: .hapticFeedback)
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
/// Quick inserts saved by earlier versions in the settings are moved to the Keychain the first
/// time they are loaded (and removed from the settings once the Keychain has them). If the
/// Keychain can't be used (an unsigned build, or the keyboard without Full Access), they stay
/// in the settings, so nothing is lost, and `quickInsertsInSettingsFile` is true.
public final class SettingsStore: @unchecked Sendable {
    public static let settingsKey = "keyboardSettings.v1"
    /// Posted after settings change (including quick inserts).
    public static let changeNotification = "app.flyktype.settingsChanged"
    /// Posted after the app changes, deletes or erases words or recent emojis.
    public static let wordsChangeNotification = "app.flyktype.wordsChanged"

    public let defaults: UserDefaults
    public let appGroupID: String?
    /// Nil keeps quick inserts in the settings, as earlier versions did.
    public let quickInsertStore: QuickInsertStore?

    private let lock = NSLock()
    /// The quick inserts last loaded or saved, to tell whether a save changes them.
    private var lastQuickInserts: [QuickInsert]?
    private var quickInsertsInBlob = false

    /// - Parameters:
    ///   - appGroupID: read from the `FlykAppGroup` Info.plist key by the app and keyboard.
    ///   - quickInsertStore: where quick inserts are kept; nil keeps them in the settings.
    ///   - defaults: overrides the App Group's defaults (for tests).
    public init(appGroupID: String?, quickInsertStore: QuickInsertStore? = nil, defaults: UserDefaults? = nil) {
        self.appGroupID = appGroupID
        self.quickInsertStore = quickInsertStore
        self.defaults = defaults ?? appGroupID.flatMap { UserDefaults(suiteName: $0) } ?? .standard
    }

    /// The store the app and keyboard use: the App Group and Keychain group from the main
    /// bundle's Info.plist.
    public static func forMainBundle() -> SettingsStore {
        let info = Bundle.main.object(forInfoDictionaryKey: "FlykKeychainGroup") as? String
        let keychain = QuickInsertStore.system(accessGroup: keychainAccessGroup(fromInfoValue: info),
                                               sharedGroupName: keychainGroupName(fromInfoValue: info))
        return SettingsStore(appGroupID: bundleAppGroupID, quickInsertStore: keychain)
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

    public func load() -> KeyboardSettings {
        var settings = KeyboardSettings()
        if let data = defaults.data(forKey: Self.settingsKey),
           let decoded = try? JSONDecoder().decode(KeyboardSettings.self, from: data) {
            settings = decoded
        }
        let fromBlob = settings.quickInserts
        var inBlob = true
        if let quickInsertStore {
            if !fromBlob.isEmpty {
                // Left by an earlier version, or kept here while the Keychain couldn't be used.
                if (try? quickInsertStore.save(fromBlob)) != nil {
                    inBlob = false
                    writeBlob(settings, quickInserts: nil)
                }
            } else {
                do {
                    settings.quickInserts = try quickInsertStore.load() ?? []
                    inBlob = false
                } catch {
                    // The Keychain can't be read here: show what the settings hold (nothing).
                }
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
        let (last, wasInBlob) = lock.withLock { (lastQuickInserts, quickInsertsInBlob) }
        var inBlob = wasInBlob
        if let quickInsertStore {
            // Only quick inserts the caller changed are written, so a copy that couldn't read
            // the Keychain never writes its (possibly empty) list over the saved one.
            let changed = last.map { $0 != settings.quickInserts } ?? !settings.quickInserts.isEmpty
            if changed {
                inBlob = (try? quickInsertStore.save(settings.quickInserts)) == nil
            }
        } else {
            inBlob = true
        }
        writeBlob(settings, quickInserts: inBlob ? settings.quickInserts : nil)
        lock.withLock {
            lastQuickInserts = settings.quickInserts
            quickInsertsInBlob = inBlob
        }
        postChangeNotification()
    }

    /// The settings with, when given, quick inserts kept alongside them.
    private struct StoredSettings: Encodable {
        var settings: KeyboardSettings
        var quickInserts: [QuickInsert]?

        private enum CodingKeys: String, CodingKey { case quickInserts }

        func encode(to encoder: any Encoder) throws {
            try settings.encode(to: encoder)
            if let quickInserts, !quickInserts.isEmpty {
                var c = encoder.container(keyedBy: CodingKeys.self)
                try c.encode(quickInserts, forKey: .quickInserts)
            }
        }
    }

    private func writeBlob(_ settings: KeyboardSettings, quickInserts: [QuickInsert]?) {
        guard let data = try? JSONEncoder().encode(StoredSettings(settings: settings, quickInserts: quickInserts)) else { return }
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
