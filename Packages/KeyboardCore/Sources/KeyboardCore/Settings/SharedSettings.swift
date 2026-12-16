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
    /// Stored only on the device, in the App Group.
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
        postChangeNotification()
    }

    /// Tells the keyboard (and the app) that settings, words or recent emojis changed, so they
    /// read them again.
    public func postChangeNotification() {
        #if os(iOS)
        CFNotificationCenterPostNotification(CFNotificationCenterGetDarwinNotifyCenter(), CFNotificationName(Self.changeNotification as CFString), nil, nil, true)
        #endif
    }
}
