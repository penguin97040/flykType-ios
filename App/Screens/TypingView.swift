import SwiftUI
import KeyboardCore

enum TypingRoute: Hashable { case quickInserts }

struct TypingView: View {
    @Environment(AppModel.self) private var model
    /// `-flykQuickInserts YES` opens the quick inserts screen straight away, for screenshots (Debug only).
    @State private var path: [TypingRoute] = LaunchArguments.bool("flykQuickInserts") ? [.quickInserts] : []
    /// Edit mode for reordering languages only. It is off until asked for: a list in edit mode
    /// ignores taps on its navigation rows, which once left Quick inserts impossible to open.
    @State private var editMode: EditMode = .inactive

    private var isReordering: Bool { editMode.isEditing }
    private var canReorder: Bool { model.settings.enabledLanguages.count > 1 }

    var body: some View {
        @Bindable var model = model
        NavigationStack(path: $path) {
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
                    HStack {
                        SectionTitle("Languages")
                        Spacer()
                        if canReorder || isReordering {
                            Button(isReordering ? "Done" : "Reorder") {
                                withAnimation { editMode = isReordering ? .inactive : .active }
                            }
                            .font(.geist(.secondary, weight: .medium))
                            .textCase(nil)
                        }
                    }
                } footer: {
                    Text(canReorder
                        ? "At least one language stays on. Tap Reorder, then drag the handles to set the order a swipe on the space bar cycles through."
                        : "At least one language stays on. Turn on another to switch between them with a quick swipe on the space bar.")
                }

                Section {
                    Toggle("Autocorrect", isOn: $model.settings.autocorrect)
                    Toggle("Auto-capitalise", isOn: $model.settings.autoCapitalise)
                    Toggle("Double-tap space for full stop", isOn: $model.settings.doubleSpaceFullStop)
                    Toggle("Space after full stop", isOn: $model.settings.spaceAfterFullStop)
                    Toggle("Learn new words", isOn: $model.settings.learnNewWords)
                } header: {
                    SectionTitle("Writing")
                } footer: {
                    Text("Space after full stop adds a space as soon as you type a full stop. Backspace removes just the space, so you can keep typing a web address. Turn it off to keep full stops inside words without a space until you finish the word.")
                }

                Section {
                    Toggle("Key pop-ups", isOn: $model.settings.keyPopups)
                    Picker("Haptics", selection: $model.settings.haptics) {
                        ForEach(HapticStrength.allCases, id: \.self) { Text($0.displayName).tag($0) }
                    }
                    Toggle("Key click sound", isOn: $model.settings.keyClickSound)
                } header: {
                    SectionTitle("Feedback")
                } footer: {
                    Text("Off turns every vibration off. Haptics need Full Access: Settings, General, Keyboard, Keyboards, flykType.")
                }

                Section {
                    NavigationLink(value: TypingRoute.quickInserts) {
                        LabeledContent("Quick inserts", value: model.settings.quickInserts.isEmpty ? "None" : "\(model.settings.quickInserts.count)")
                    }
                } footer: {
                    Text("Swipe sideways on the suggestion bar to type these in one tap. \(model.quickInsertsStorageNote)")
                }
            }
            .environment(\.editMode, $editMode)
            // Leaving reordering on would block the rows again once the user comes back.
            .onChange(of: path) { if !path.isEmpty { editMode = .inactive } }
            .onChange(of: canReorder) { if !canReorder { editMode = .inactive } }
            .navigationTitle("Typing")
            .navigationDestination(for: TypingRoute.self) { _ in QuickInsertsView() }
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
