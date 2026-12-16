import SwiftUI
import Observation
import KeyboardCore

/// Holds the settings the app edits. Every change is saved at once, which also tells the keyboard.
@MainActor @Observable
final class AppModel {
    @ObservationIgnored let store: SettingsStore

    var settings: KeyboardSettings {
        didSet {
            guard settings != oldValue, !isReloading else { return }
            var toSave = settings
            // Launch-argument overrides are for screenshots only: save what was stored before.
            if Self.showsSampleQuickInserts {
                toSave.quickInserts = store.load().quickInserts
            }
            if PlaygroundView.hasAppearanceOverrides {
                let stored = store.load()
                toSave.keyScale = stored.keyScale
                toSave.keyStyle = stored.keyStyle
                toSave.currentLanguage = stored.currentLanguage
                toSave.enabledLanguages = stored.enabledLanguages
                toSave.themeID = stored.themeID
            }
            store.save(toSave)
            quickInsertsInSettingsFile = store.quickInsertsInSettingsFile
        }
    }

    /// True when quick inserts are kept in the settings file because the Keychain isn't available.
    private(set) var quickInsertsInSettingsFile = false

    /// Where quick inserts are kept, for the footers on the Typing and Quick inserts screens.
    var quickInsertsStorageNote: String {
        quickInsertsInSettingsFile
            ? "Quick inserts are saved in the settings file because the Keychain isn't available."
            : store.checksForFreshInstall
                ? "They're kept in this iPhone's Keychain and removed if you delete flykType."
                : "They're kept in this iPhone's Keychain."
    }

    @ObservationIgnored private var isReloading = false

    /// Picks up changes the keyboard saved (such as the language chosen on the space bar).
    /// Called whenever the app comes to the front, so the app never writes back stale values.
    func reloadFromStore() {
        // A Keychain failure is only retried when the app comes back to the front.
        store.retryKeychain()
        let stored = store.load()
        quickInsertsInSettingsFile = store.quickInsertsInSettingsFile
        guard stored != settings else { return }
        isReloading = true
        var merged = stored
        // Keep the screenshot sample items, which are never saved.
        if Self.showsSampleQuickInserts { merged.quickInserts = settings.quickInserts }
        PlaygroundView.applyAppearanceOverrides(to: &merged)
        settings = merged
        isReloading = false
    }

    init() {
        let store = SettingsStore.forMainBundle()
        self.store = store
        var loaded = store.load()
        self.quickInsertsInSettingsFile = store.quickInsertsInSettingsFile
        // `-flykSampleQuickInserts YES` fills in two example items for screenshots.
        if Self.showsSampleQuickInserts {
            loaded.quickInserts = [
                QuickInsert(label: "Email", text: "someone@example.co.nz"),
                QuickInsert(label: "Mobile", text: "021 000 0000"),
            ]
        }
        // `-flykKeyScale` and `-flykKeyStyle` change the key look without saving it.
        PlaygroundView.applyAppearanceOverrides(to: &loaded)
        self.settings = loaded
    }

    /// `-flykSampleQuickInserts YES` (Debug only): made-up quick inserts are shown, and never saved.
    static var showsSampleQuickInserts: Bool { LaunchArguments.bool(PlaygroundView.sampleQuickInsertsKey) }

    /// True when the App Group container is available, so the app and the keyboard share words.
    var hasSharedContainer: Bool { store.containerURL != nil }

    /// The folder for user dictionaries. Falls back to the app's own folder when the App Group
    /// container is not available (for example in an unsigned simulator build).
    var dictionaryFolder: URL {
        if let url = store.containerURL { return url }
        let base = (try? FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true))
            ?? FileManager.default.temporaryDirectory
        return base
    }

    // MARK: Colours

    func accent(for scheme: ColorScheme) -> Color {
        Color(settings.theme.palette(dark: scheme == .dark).accent)
    }

    func selectPreset(_ theme: KeyboardTheme) {
        settings.themeID = theme.id
    }

    /// Starts a custom theme from whatever theme is showing now.
    func selectCustom() {
        if settings.customTheme == nil {
            var copy = settings.theme
            copy.id = "custom"
            copy.name = "Custom"
            settings.customTheme = copy
        }
        settings.themeID = "custom"
    }

    func customColour(_ path: WritableKeyPath<KeyboardPalette, HexColour>, dark: Bool) -> Binding<Color> {
        Binding {
            let theme = self.settings.customTheme ?? self.settings.theme
            return Color(theme.palette(dark: dark)[keyPath: path])
        } set: { newValue in
            guard var theme = self.settings.customTheme else { return }
            if dark { theme.dark[keyPath: path] = HexColour(newValue) } else { theme.light[keyPath: path] = HexColour(newValue) }
            self.settings.customTheme = theme
        }
    }

    // MARK: Languages

    /// Languages that are switched off, in the order they are listed.
    var disabledLanguages: [KeyboardLanguage] {
        KeyboardLanguage.allCases.filter { !settings.enabledLanguages.contains($0) }
    }

    func setLanguage(_ language: KeyboardLanguage, enabled: Bool) {
        var list = settings.enabledLanguages
        if enabled {
            if !list.contains(language) { list.append(language) }
        } else {
            guard list.count > 1 else { return }
            list.removeAll { $0 == language }
        }
        settings.enabledLanguages = list
        if !list.contains(settings.currentLanguage) { settings.currentLanguage = list[0] }
    }

    func moveLanguages(from: IndexSet, to: Int) {
        settings.enabledLanguages.move(fromOffsets: from, toOffset: to)
    }
}
