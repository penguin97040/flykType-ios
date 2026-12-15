import Foundation

public enum AppearanceMode: String, Codable, CaseIterable, Sendable {
    case system, light, dark
}

/// Every user setting, shared between the app and the keyboard through the App Group.
public struct KeyboardSettings: Codable, Hashable, Sendable {
    /// Languages the space-bar swipe cycles through, in order.
    public var enabledLanguages: [KeyboardLanguage] = [.enNZ, .ruRU]
    /// Language shown when the keyboard opens.
    public var currentLanguage: KeyboardLanguage = .enNZ
    public var showNumberRow = false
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

    public init() {}

    public var theme: KeyboardTheme {
        if themeID == "custom", let customTheme { return customTheme }
        return KeyboardTheme.presets.first { $0.id == themeID } ?? .defaultTheme
    }
}

/// Reads and writes settings in the shared App Group container.
public final class SettingsStore: @unchecked Sendable {
    public static let settingsKey = "keyboardSettings.v1"
    public static let changeNotification = "app.flyktype.settingsChanged"

    public let defaults: UserDefaults
    public let appGroupID: String?

    /// - Parameter appGroupID: read from the `FlykAppGroup` Info.plist key by the app and keyboard.
    public init(appGroupID: String?) {
        self.appGroupID = appGroupID
        self.defaults = appGroupID.flatMap { UserDefaults(suiteName: $0) } ?? .standard
    }

    /// The App Group ID from the main bundle's Info.plist.
    public static var bundleAppGroupID: String? {
        Bundle.main.object(forInfoDictionaryKey: "FlykAppGroup") as? String
    }

    /// The shared container folder, for user dictionaries and recent emojis.
    public var containerURL: URL? {
        guard let appGroupID else { return nil }
        return FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: appGroupID)
    }

    public func load() -> KeyboardSettings {
        guard let data = defaults.data(forKey: Self.settingsKey),
              let settings = try? JSONDecoder().decode(KeyboardSettings.self, from: data)
        else { return KeyboardSettings() }
        return settings
    }

    public func save(_ settings: KeyboardSettings) {
        guard let data = try? JSONEncoder().encode(settings) else { return }
        defaults.set(data, forKey: Self.settingsKey)
        #if os(iOS)
        CFNotificationCenterPostNotification(CFNotificationCenterGetDarwinNotifyCenter(), CFNotificationName(Self.changeNotification as CFString), nil, nil, true)
        #endif
    }
}
