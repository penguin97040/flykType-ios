import SwiftUI
import Observation
import KeyboardCore

/// Holds the settings the app edits. Every change is saved at once, which also tells the keyboard.
@MainActor @Observable
final class AppModel {
    @ObservationIgnored let store: SettingsStore

    var settings: KeyboardSettings {
        didSet {
            guard settings != oldValue else { return }
            var saved = settings
            // The keyboard saves the language picked on its space bar; don't put back an old one.
            if settings.currentLanguage == oldValue.currentLanguage {
                let stored = store.load().currentLanguage
                if saved.enabledLanguages.contains(stored) { saved.currentLanguage = stored }
            }
            store.save(saved)
        }
    }

    init() {
        let store = SettingsStore(appGroupID: SettingsStore.bundleAppGroupID)
        self.store = store
        var loaded = store.load()
        // `-flykSampleQuickInserts YES` fills in two example items for screenshots.
        if UserDefaults.standard.bool(forKey: "flykSampleQuickInserts") {
            loaded.quickInserts = [
                QuickInsert(label: "Email", text: "someone@example.co.nz"),
                QuickInsert(label: "Mobile", text: "021 000 0000"),
            ]
        }
        self.settings = loaded
    }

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
