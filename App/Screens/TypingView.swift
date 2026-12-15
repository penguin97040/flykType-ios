import SwiftUI
import KeyboardCore

struct TypingView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        NavigationStack {
            List {
                Section {
                    ForEach(model.settings.enabledLanguages, id: \.self) { language in
                        LanguageRow(language: language, isOn: true, canTurnOff: model.settings.enabledLanguages.count > 1)
                    }
                    .onMove { model.moveLanguages(from: $0, to: $1) }
                    ForEach(model.disabledLanguages, id: \.self) { language in
                        LanguageRow(language: language, isOn: false, canTurnOff: true)
                    }
                    Picker("Default language", selection: $model.settings.currentLanguage) {
                        ForEach(model.settings.enabledLanguages, id: \.self) { Text($0.displayName).tag($0) }
                    }
                } header: {
                    SectionTitle("Languages")
                } footer: {
                    Text("At least one language stays on. Drag the handles to set the order a swipe on the space bar cycles through.")
                }

                Section {
                    Toggle("Autocorrect", isOn: $model.settings.autocorrect)
                    Toggle("Auto-capitalise", isOn: $model.settings.autoCapitalise)
                    Toggle("Double-tap space for full stop", isOn: $model.settings.doubleSpaceFullStop)
                    Toggle("Learn new words", isOn: $model.settings.learnNewWords)
                } header: {
                    SectionTitle("Writing")
                }

                Section {
                    Toggle("Key pop-ups", isOn: $model.settings.keyPopups)
                    Toggle("Haptic feedback", isOn: $model.settings.hapticFeedback)
                    Toggle("Key click sound", isOn: $model.settings.keyClickSound)
                } header: {
                    SectionTitle("Feedback")
                } footer: {
                    Text("Haptic feedback needs Full Access. Turn it on in Settings, General, Keyboard, Keyboards, flykType.")
                }
            }
            .environment(\.editMode, .constant(.active))
            .navigationTitle("Typing")
        }
    }
}

private struct LanguageRow: View {
    @Environment(AppModel.self) private var model
    let language: KeyboardLanguage
    let isOn: Bool
    let canTurnOff: Bool

    var body: some View {
        Toggle(isOn: Binding(get: { isOn }, set: { model.setLanguage(language, enabled: $0) })) {
            HStack(spacing: 8) {
                Text(language.displayName)
                Text(language.shortName)
                    .font(.geist(.caption, weight: .medium))
                    .foregroundStyle(.secondary)
            }
        }
        .disabled(isOn && !canTurnOff)
        .moveDisabled(!isOn)
    }
}
